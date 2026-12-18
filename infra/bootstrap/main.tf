terraform {
  required_version = "~> 1.17.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }

  # Local state on the first run. After the first apply, migrate this state into
  # the bucket it just created; see README "Bootstrap".
}

provider "azurerm" {
  features {}

  # Shared keys are off on the state account, so data-plane calls must use Entra ID.
  storage_use_azuread = true
}

data "azurerm_client_config" "current" {}

locals {
  tags = merge({
    project    = "cloud-resume-challenge"
    managed-by = "terraform"
    stack      = "bootstrap"
  }, var.tags)

  github_issuer   = "https://token.actions.githubusercontent.com"
  github_audience = "api://AzureADTokenExchange"

  # Data-plane roles the infra identity may hand out, and nothing else. Used in
  # the ABAC condition on its Role Based Access Control Administrator assignment.
  assignable_role_ids = [
    "ba92f5b4-2d11-453d-a403-e96b0029c9fe", # Storage Blob Data Contributor
    "b7e6dc6d-f1e8-4753-8033-0f276bb0955b", # Storage Blob Data Owner
    "0a9a7e1f-b9d0-4cc4-a60d-0319b160aaa3", # Storage Table Data Contributor
  ]
  assignable_role_list = join(", ", local.assignable_role_ids)
}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

resource "azurerm_resource_group" "tfstate" {
  name     = "rg-${var.prefix}-tfstate"
  location = var.location
  tags     = local.tags
}

resource "azurerm_storage_account" "tfstate" {
  name                            = "st${var.prefix}tf${random_string.suffix.result}"
  resource_group_name             = azurerm_resource_group.tfstate.name
  location                        = azurerm_resource_group.tfstate.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  https_traffic_only_enabled      = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 14
    }
    container_delete_retention_policy {
      days = 14
    }
  }

  tags = local.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_storage_container" "tfstate" {
  name                  = "tfstate"
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"
}

resource "azurerm_role_assignment" "tfstate_operator" {
  scope                = azurerm_storage_container.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

resource "azurerm_resource_group" "app" {
  name     = "rg-${var.prefix}-prod"
  location = var.location
  tags     = local.tags
}

# --- CI identity: infrastructure + API deploy -------------------------------
resource "azuread_application" "infra" {
  display_name = "gha-${var.prefix}-infra"
  owners       = [data.azurerm_client_config.current.object_id]
}

resource "azuread_service_principal" "infra" {
  client_id = azuread_application.infra.client_id
  owners    = [data.azurerm_client_config.current.object_id]
}

# Plans on PRs, plans on main, and gated applies each present a different
# token subject; trust only those three.
resource "azuread_application_federated_identity_credential" "infra" {
  for_each = {
    pull-request = "repo:${var.github_repository}:pull_request"
    main         = "repo:${var.github_repository}:ref:refs/heads/main"
    environment  = "repo:${var.github_repository}:environment:${var.infra_environment}"
  }

  application_id = azuread_application.infra.id
  display_name   = "github-${each.key}"
  audiences      = [local.github_audience]
  issuer         = local.github_issuer
  subject        = each.value
}

resource "azurerm_role_assignment" "infra_contributor" {
  scope                = azurerm_resource_group.app.id
  role_definition_name = "Contributor"
  principal_id         = azuread_service_principal.infra.object_id
}

# Contributor can't create role assignments, and the main config needs to grant
# the Function's identity data-plane roles. This allows only that: only the
# roles in local.assignable_role_ids, only inside the app resource group.
resource "azurerm_role_assignment" "infra_rbac_admin" {
  scope                = azurerm_resource_group.app.id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azuread_service_principal.infra.object_id
  condition_version    = "2.0"
  condition            = <<-EOT
    (
      (
        !(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})
      )
      OR
      (
        @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.assignable_role_list}}
      )
    )
    AND
    (
      (
        !(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})
      )
      OR
      (
        @Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.assignable_role_list}}
      )
    )
  EOT
}

resource "azurerm_role_assignment" "infra_tfstate" {
  scope                = azurerm_storage_container.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azuread_service_principal.infra.object_id
}

# --- CI identity: front-end deploy ---
resource "azuread_application" "site" {
  display_name = "gha-${var.prefix}-site"
  owners       = [data.azurerm_client_config.current.object_id]
}

resource "azuread_service_principal" "site" {
  client_id = azuread_application.site.client_id
  owners    = [data.azurerm_client_config.current.object_id]
}

resource "azuread_application_federated_identity_credential" "site" {
  application_id = azuread_application.site.id
  display_name   = "github-environment"
  audiences      = [local.github_audience]
  issuer         = local.github_issuer
  subject        = "repo:${var.github_repository}:environment:${var.site_environment}"
}
