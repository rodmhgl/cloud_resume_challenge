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
