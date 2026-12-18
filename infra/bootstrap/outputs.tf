output "tenant_id" {
  value = data.azurerm_client_config.current.tenant_id
}

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}

output "infra_client_id" {
  value = azuread_application.infra.client_id
}

output "site_client_id" {
  value = azuread_application.site.client_id
}

output "site_deployer_principal_id" {
  description = "Feeds the main config's site_deployer_principal_id variable."
  value       = azuread_service_principal.site.object_id
}

output "app_resource_group_name" {
  value = azurerm_resource_group.app.name
}

output "tfstate_resource_group_name" {
  value = azurerm_resource_group.tfstate.name
}

output "tfstate_storage_account_name" {
  value = azurerm_storage_account.tfstate.name
}

output "github_setup_commands" {
  description = "Run these to configure the repository. None of the values are secrets."
  value       = <<-EOT
    gh variable set AZURE_TENANT_ID              --body ${data.azurerm_client_config.current.tenant_id}
    gh variable set AZURE_SUBSCRIPTION_ID        --body ${data.azurerm_client_config.current.subscription_id}
    gh variable set AZURE_INFRA_CLIENT_ID        --body ${azuread_application.infra.client_id}
    gh variable set AZURE_SITE_CLIENT_ID         --body ${azuread_application.site.client_id}
    gh variable set APP_RESOURCE_GROUP           --body ${azurerm_resource_group.app.name}
    gh variable set AZURE_LOCATION               --body ${var.location}
    gh variable set TFSTATE_RESOURCE_GROUP       --body ${azurerm_resource_group.tfstate.name}
    gh variable set TFSTATE_STORAGE_ACCOUNT      --body ${azurerm_storage_account.tfstate.name}
    gh variable set SITE_DEPLOYER_PRINCIPAL_ID   --body ${azuread_service_principal.site.object_id}
  EOT
}
