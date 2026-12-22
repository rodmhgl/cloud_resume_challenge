resource "azurerm_storage_account" "site" {
  name                            = "st${var.prefix}web${local.suffix}"
  resource_group_name             = data.azurerm_resource_group.app.name
  location                        = var.location
  account_kind                    = "StorageV2"
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false

  # Left on: the static website setting is a data-plane call and the provider
  # authenticates it with the account key. Nothing else uses the key, and the
  # front-end deploy authenticates with Entra ID.
  shared_access_key_enabled = false

  tags = local.tags
}

resource "azurerm_storage_account_static_website" "site" {
  storage_account_id = azurerm_storage_account.site.id
  index_document     = "index.html"
  error_404_document = "404.html"
}

resource "azurerm_role_assignment" "site_deployer" {
  scope                = azurerm_storage_account.site.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = var.site_deployer_principal_id
  principal_type       = "ServicePrincipal"
}

# # --- Function runtime + deployment package ----------------------------------
# resource "azurerm_storage_account" "func" {
#   name                            = "st${var.prefix}fn${local.suffix}"
#   resource_group_name             = data.azurerm_resource_group.app.name
#   location                        = var.location
#   account_tier                    = "Standard"
#   account_replication_type        = "LRS"
#   min_tls_version                 = "TLS1_2"
#   shared_access_key_enabled       = false # Function uses its managed identity
#   allow_nested_items_to_be_public = false
#   tags                            = local.tags
# }

# resource "azurerm_storage_container" "deployments" {
#   name                  = "deployments"
#   storage_account_id    = azurerm_storage_account.func.id
#   container_access_type = "private"
# }

# # --- Visitor counter data ----------------------------------------------------
# # Kept apart from the runtime account so the Function's data access can be
# # scoped to exactly one table's account.

# resource "azurerm_storage_account" "data" {
#   name                            = "st${var.prefix}db${local.suffix}"
#   resource_group_name             = data.azurerm_resource_group.app.name
#   location                        = var.location
#   account_tier                    = "Standard"
#   account_replication_type        = "LRS"
#   min_tls_version                 = "TLS1_2"
#   shared_access_key_enabled       = false
#   allow_nested_items_to_be_public = false
#   tags                            = local.tags
# }

# resource "azurerm_storage_table" "visitors" {
#   name               = "visitors"
#   storage_account_id = azurerm_storage_account.data.id
# }
