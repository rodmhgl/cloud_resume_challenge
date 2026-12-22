variable "tags" {
  type        = map(string)
  description = "Base tags to apply to all resources"
  default     = {}
}

variable "location" {
  description = "Azure region for the state and app resource groups."
  type        = string
  default     = "eastus2"
}

variable "prefix" {
  description = "Short lowercase name used in resource names."
  type        = string
  default     = "crc"

  validation {
    condition     = can(regex("^[a-z0-9]{2,8}$", var.prefix))
    error_message = "prefix must be 2-8 lowercase letters or digits."
  }
}

variable "github_repository" {
  description = "GitHub repository in owner/name form; part of the OIDC subject."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.github_repository))
    error_message = "github_repository must look like owner/name."
  }
}

variable "github_owner_id" {
  description = "Numeric GitHub owner ID, part of the immutable OIDC subject."
  type        = number
}

variable "github_repository_id" {
  description = "Numeric GitHub repository ID, part of the immutable OIDC subject."
  type        = number
}

variable "infra_environment" {
  description = "GitHub Environment that gates terraform apply and the API deploy."
  type        = string
  default     = "infra-prod"
}

variable "site_environment" {
  description = "GitHub Environment that gates the front-end deploy."
  type        = string
  default     = "site-prod"
}
