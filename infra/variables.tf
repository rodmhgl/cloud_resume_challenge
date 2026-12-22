variable "resource_group_name" {
  description = "Resource group created by infra/bootstrap terraform."
  type        = string
}

variable "location" {
  description = "Azure region. Must offer the Flex Consumption plan."
  type        = string
  default     = "eastus2"

  validation {
    condition     = contains(local.flex_consumption_locations, var.location)
    error_message = "The location must be an Azure region that offers the Flex Consumption plan. Run `az functionapp list-flexconsumption-locations` for the current list."
  }
}

variable "prefix" {
  description = "Short lowercase name used in resource names. Match infra/bootstrap."
  type        = string
  default     = "crc"

  validation {
    condition     = can(regex("^[a-z0-9]{2,8}$", var.prefix))
    error_message = "prefix must be 2-8 lowercase letters or digits (it ends up in storage account names)."
  }
}

variable "environment" {
  description = "Environment name used in resource names and tags."
  type        = string
  default     = "prod"
}

variable "tags" {
  description = "Extra tags merged onto every resource."
  type        = map(string)
  default     = {}
}

variable "cloudflare_zone_id" {
  description = "Cloudflare zone ID for domain_name (Cloudflare dashboard, domain overview page)."
  type        = string
}

variable "domain_name" {
  description = "Apex domain the resume is served on, e.g. example.com. www redirects to it."
  type        = string
}

variable "site_deployer_principal_id" {
  description = "Object ID of the front-end CI service principal (infra/bootstrap output)."
  type        = string
}
