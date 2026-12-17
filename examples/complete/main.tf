# Every feature: VNet integration, private endpoints for the app and its host storage with DNS, a
# deploy role for the person running it, an app setting, and Application Insights with logs. The plan
# is in its own resource group, as a shared plan would be. The Basic plan and the three private
# endpoints are charged while they exist.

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

data "azurerm_client_config" "current" {}

# App and storage names are unique across Azure
resource "random_string" "suffix" {
  length  = 6
  special = false
  upper   = false
}

# ---------- Shared: the plan, as another team would own it ----------

resource "azurerm_resource_group" "plan" {
  name     = "rg-functionapp-complete-plan-${random_string.suffix.result}"
  location = "uksouth"
}

resource "azurerm_service_plan" "example" {
  name                = "asp-functionapp-complete"
  location            = azurerm_resource_group.plan.location
  resource_group_name = azurerm_resource_group.plan.name
  os_type             = "Linux"
  sku_name            = "B1"
}

# ---------- The app's own resource group ----------

resource "azurerm_resource_group" "example" {
  name     = "rg-functionapp-complete-${random_string.suffix.result}"
  location = "uksouth"
}

resource "azurerm_virtual_network" "example" {
  name                = "vnet-functionapp-complete"
  location            = azurerm_resource_group.example.location
  resource_group_name = azurerm_resource_group.example.name
  address_space       = ["192.168.202.0/24"]
}

resource "azurerm_subnet" "app" {
  name                 = "snet-app"
  resource_group_name  = azurerm_resource_group.example.name
  virtual_network_name = azurerm_virtual_network.example.name
  address_prefixes     = ["192.168.202.0/27"]

  delegation {
    name = "app-service"

    service_delegation {
      name    = "Microsoft.Web/serverFarms"
      actions = ["Microsoft.Network/virtualNetworks/subnets/action"]
    }
  }
}

resource "azurerm_subnet" "private_endpoints" {
  name                 = "snet-private-endpoints"
  resource_group_name  = azurerm_resource_group.example.name
  virtual_network_name = azurerm_virtual_network.example.name
  address_prefixes     = ["192.168.202.32/27"]
}

resource "azurerm_private_dns_zone" "example" {
  for_each = {
    sites = "privatelink.azurewebsites.net"
    blob  = "privatelink.blob.core.windows.net"
    queue = "privatelink.queue.core.windows.net"
  }

  name                = each.value
  resource_group_name = azurerm_resource_group.example.name
}

# The app finds its private host storage through these zones
resource "azurerm_private_dns_zone_virtual_network_link" "example" {
  for_each = azurerm_private_dns_zone.example

  name                = "vnet-functionapp-complete"
  private_dns_zone_id = each.value.id
  virtual_network_id  = azurerm_virtual_network.example.id
}

resource "azurerm_log_analytics_workspace" "example" {
  name                = "law-functionapp-complete"
  location            = azurerm_resource_group.example.location
  resource_group_name = azurerm_resource_group.example.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
}

resource "azurerm_user_assigned_identity" "example" {
  name                = "id-functionapp-complete"
  location            = azurerm_resource_group.example.location
  resource_group_name = azurerm_resource_group.example.name
}

module "functionapp" {
  source = "../../"

  name                 = "func-complete-${random_string.suffix.result}"
  resource_group_name  = azurerm_resource_group.example.name
  location             = azurerm_resource_group.example.location
  service_plan_id      = azurerm_service_plan.example.id
  storage_account_name = "stfunccomplete${random_string.suffix.result}"

  identity = {
    id           = azurerm_user_assigned_identity.example.id
    client_id    = azurerm_user_assigned_identity.example.client_id
    principal_id = azurerm_user_assigned_identity.example.principal_id
  }

  runtime = {
    stack   = "python"
    version = "3.12"
  }

  app_settings = {
    GREETING = "Hello from the complete example"
  }

  virtual_network_integration = { subnet_id = azurerm_subnet.app.id }

  private_endpoints = {
    subnet_id = azurerm_subnet.private_endpoints.id
    sites = {
      name                 = "pep-functionapp-complete-sites"
      private_dns_zone_ids = [azurerm_private_dns_zone.example["sites"].id]
      private_ip_address   = "192.168.202.36" # Leave the addresses out to let Azure choose
    }
    blob = {
      name                 = "pep-functionapp-complete-blob"
      private_dns_zone_ids = [azurerm_private_dns_zone.example["blob"].id]
      private_ip_address   = "192.168.202.37"
    }
    queue = {
      name                 = "pep-functionapp-complete-queue"
      private_dns_zone_ids = [azurerm_private_dns_zone.example["queue"].id]
      private_ip_address   = "192.168.202.38"
    }
  }

  role_assignments = {
    me = {
      role           = "Website Contributor"
      principal_id   = data.azurerm_client_config.current.object_id
      principal_type = "User"
    }
  }

  monitoring = {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.example.id
    application_insights_name  = "appi-functionapp-complete"
  }

  tags = {
    example = "complete"
  }

  # The zones must be linked before the app starts, or it can't find its storage
  depends_on = [azurerm_private_dns_zone_virtual_network_link.example]
}

output "default_hostname" {
  description = "Address of the example app. It only answers through its private endpoint."
  value       = module.functionapp.default_hostname
}

output "private_ip_addresses" {
  description = "Private endpoints' addresses by host name."
  value       = module.functionapp.private_ip_addresses
}
