# The smallest configuration: a Python app on a new Basic plan, with no network. Anyone can call it,
# and its host storage is public, though only Entra sign-ins can use it (keys are off). The Basic
# plan is charged while it exists.

terraform {
  required_version = ">= 1.9.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.12.0, < 6.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  features {
    resource_group {
      # Application Insights makes a "Failure Anomalies" alert rule a few minutes after it is
      # created, which Terraform doesn't manage. Without this, it stops the resource group being
      # destroyed
      prevent_deletion_if_contains_resources = false
    }
  }
  storage_use_azuread = true # The host storage has no keys
}

# App and storage names are unique across Azure
resource "random_string" "suffix" {
  length  = 6
  special = false
  upper   = false
}

resource "azurerm_resource_group" "example" {
  name     = "rg-functionapp-default-${random_string.suffix.result}"
  location = "uksouth"
}

resource "azurerm_service_plan" "example" {
  name                = "asp-functionapp-default"
  location            = azurerm_resource_group.example.location
  resource_group_name = azurerm_resource_group.example.name
  os_type             = "Linux"
  sku_name            = "B1"
}

resource "azurerm_user_assigned_identity" "example" {
  name                = "id-functionapp-default"
  location            = azurerm_resource_group.example.location
  resource_group_name = azurerm_resource_group.example.name
}

module "functionapp" {
  source = "../../"

  name                 = "func-default-${random_string.suffix.result}"
  resource_group_name  = azurerm_resource_group.example.name
  location             = azurerm_resource_group.example.location
  service_plan_id      = azurerm_service_plan.example.id
  storage_account_name = "stfuncdefault${random_string.suffix.result}"

  identity = {
    id           = azurerm_user_assigned_identity.example.id
    client_id    = azurerm_user_assigned_identity.example.client_id
    principal_id = azurerm_user_assigned_identity.example.principal_id
  }

  runtime = {
    stack   = "python"
    version = "3.12"
  }
}

output "default_hostname" {
  description = "Address of the example app."
  value       = module.functionapp.default_hostname
}
