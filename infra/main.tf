data "azurerm_resource_group" "app" {
  name = var.resource_group_name
}

resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  name   = "${var.prefix}-${var.environment}"
  suffix = random_string.suffix.result

  tags = merge({
    project     = "cloud-resume-challenge"
    environment = var.environment
    managed-by  = "terraform"
    repo        = "rodmhgl/cloudresumechallenge"
  }, var.tags)
}
