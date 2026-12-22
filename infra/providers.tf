terraform {
  required_version = ">= 1.10"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }

  backend "azurerm" {
    resource_group_name  = "rg-crc-tfstate"
    storage_account_name = "stcrctfyzpicq"
    container_name       = "tfstate"
    key                  = "infra.terraform.tfstate"
    use_azuread_auth     = true
  }

}

provider "azurerm" {
  features {}
  storage_use_azuread = true
}

# Token from CLOUDFLARE_API_TOKEN.
provider "cloudflare" {}
