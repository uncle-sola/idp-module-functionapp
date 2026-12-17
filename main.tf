locals {
  private = var.private_endpoints != null

  application_stack = {
    python_version              = var.runtime.stack == "python" ? var.runtime.version : null
    node_version                = var.runtime.stack == "node" ? var.runtime.version : null
    dotnet_version              = var.runtime.stack == "dotnet-isolated" ? var.runtime.version : null
    use_dotnet_isolated_runtime = var.runtime.stack == "dotnet-isolated" ? true : null
    java_version                = var.runtime.stack == "java" ? var.runtime.version : null
  }

  # The Functions host reaches its storage as the app's identity. azurerm sets
  # AzureWebJobsStorage__accountName from storage_account_name; these say which identity to use
  host_settings = {
    AzureWebJobsStorage__credential = "managedidentity"
    AzureWebJobsStorage__clientId   = var.identity.client_id
  }

  # Python and Node.js packages are installed on the deploy site when code is deployed (remote build).
  # Deploy tools set these too, so setting them here stops Terraform removing them afterwards. .NET
  # and Java code is deployed already built
  build_settings = {
    SCM_DO_BUILD_DURING_DEPLOYMENT = contains(["python", "node"], var.runtime.stack) ? "true" : "false"
    ENABLE_ORYX_BUILD              = contains(["python", "node"], var.runtime.stack) ? "true" : "false"
  }

  # Sends telemetry as the identity, because the Application Insights resource refuses its key
  monitoring_settings = var.monitoring == null ? {} : {
    APPLICATIONINSIGHTS_AUTHENTICATION_STRING = "ClientId=${var.identity.client_id};Authorization=AAD"
  }

  # Roles the identity needs for the host: blob leases and keys, queues for some triggers, and
  # telemetry
  host_roles = merge(
    {
      blob  = { scope = azurerm_storage_account.this.id, role = "Storage Blob Data Owner" }
      queue = { scope = azurerm_storage_account.this.id, role = "Storage Queue Data Contributor" }
    },
    var.monitoring == null ? {} : {
      telemetry = { scope = azurerm_application_insights.this[0].id, role = "Monitoring Metrics Publisher" }
    }
  )

  private_endpoints = local.private ? {
    sites = merge(var.private_endpoints.sites, { target = azurerm_linux_function_app.this.id })
    blob  = merge(var.private_endpoints.blob, { target = azurerm_storage_account.this.id })
    queue = merge(var.private_endpoints.queue, { target = azurerm_storage_account.this.id })
  } : {}
}

# ---------- Host storage ----------

resource "azurerm_storage_account" "this" {
  #checkov:skip=CKV_AZURE_33:Queue logging adds cost for a store only the Functions host uses
  #checkov:skip=CKV_AZURE_59:Public access is off whenever there are private endpoints
  #checkov:skip=CKV_AZURE_206:The host's leases and keys can be rebuilt, so locally redundant storage is enough
  #checkov:skip=CKV2_AZURE_1:Microsoft's keys encrypt the data. A customer-managed key needs a vault that outlives the account
  #checkov:skip=CKV2_AZURE_33:The private endpoints are optional, because some callers have no virtual network
  #checkov:skip=CKV2_AZURE_38:Soft delete isn't needed for the host's own leases and keys
  name                = var.storage_account_name
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = "LRS"

  # Entra roles are the only way in: no account keys, no SAS tokens made from them, no local users and
  # no anonymous access
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true
  local_user_enabled              = false
  allow_nested_items_to_be_public = false

  min_tls_version                  = "TLS1_2"
  https_traffic_only_enabled       = true
  cross_tenant_replication_enabled = false

  public_network_access = local.private ? "Disabled" : "Enabled"

  # Without private endpoints the host has no other way in. Keys are off, so it still needs an Entra role
  network_rules {
    default_action = local.private ? "Deny" : "Allow" #tfsec:ignore:azure-storage-default-action-deny
    bypass         = ["AzureServices"]
  }
}

# ---------- Monitoring ----------

resource "azurerm_application_insights" "this" {
  count = var.monitoring == null ? 0 : 1

  name                         = var.monitoring.application_insights_name
  location                     = var.location
  resource_group_name          = var.resource_group_name
  workspace_id                 = var.monitoring.log_analytics_workspace_id
  application_type             = "web"
  local_authentication_enabled = false # Only Entra sign-ins can send telemetry
  tags                         = var.tags
}

# ---------- Function app ----------

resource "azurerm_linux_function_app" "this" {
  #checkov:skip=CKV_AZURE_56:Callers bring their own authentication. With private endpoints, only the network can call it
  #checkov:skip=CKV_AZURE_221:The deploy site has to be public for pipelines to deploy. The app itself only takes private endpoint traffic when there are private endpoints
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  service_plan_id     = var.service_plan_id
  tags                = var.tags

  functions_extension_version = "~4"
  https_only                  = true

  storage_account_name          = azurerm_storage_account.this.name
  storage_uses_managed_identity = true

  identity {
    type         = "UserAssigned"
    identity_ids = [var.identity.id]
  }
  key_vault_reference_identity_id = var.identity.id

  # Code is only deployed with an Entra sign-in, never with a password
  ftp_publish_basic_authentication_enabled       = false
  webdeploy_publish_basic_authentication_enabled = false

  # On, so that the deploy site stays reachable. The app itself refuses public traffic below
  public_network_access_enabled = true

  site_config {
    always_on               = true # Needed on an App Service plan, or timers and queues stop firing
    ftps_state              = "Disabled"
    http2_enabled           = true
    minimum_tls_version     = "1.2"
    scm_minimum_tls_version = "1.2"
    vnet_route_all_enabled  = var.virtual_network_integration != null

    # With private endpoints, nothing reaches the app from the internet: private endpoint traffic
    # isn't subject to these rules. The deploy site has its own rules, which let pipelines in
    ip_restriction_default_action     = local.private ? "Deny" : "Allow"
    scm_ip_restriction_default_action = "Allow"
    scm_use_main_ip_restriction       = false

    application_insights_connection_string = var.monitoring == null ? null : azurerm_application_insights.this[0].connection_string

    application_stack {
      python_version              = local.application_stack.python_version
      node_version                = local.application_stack.node_version
      dotnet_version              = local.application_stack.dotnet_version
      use_dotnet_isolated_runtime = local.application_stack.use_dotnet_isolated_runtime
      java_version                = local.application_stack.java_version
    }
  }

  app_settings = merge(var.app_settings, local.host_settings, local.build_settings, local.monitoring_settings)

  # The legacy dashboard logging, which needs AzureWebJobsDashboard. Application Insights replaces it
  builtin_logging_enabled = false

  lifecycle {
    # Deploys decide this: a remote build removes it and runs the built code from wwwroot, while a
    # deploy of already built code may set it to run the package read-only. Terraform leaves it alone
    #
    # The VNet integration is its own resource, below, which sets this
    ignore_changes = [app_settings["WEBSITE_RUN_FROM_PACKAGE"], virtual_network_subnet_id]
  }
}

# ---------- VNet integration ----------

# Outbound traffic, including to the private host storage. A separate resource rather than the app's
# virtual_network_subnet_id, so that Terraform disconnects the network before deleting the app. Deleting
# a connected app takes Azure over a minute, and azurerm then reported it as failed although it was gone
resource "azurerm_app_service_virtual_network_swift_connection" "this" {
  count = var.virtual_network_integration == null ? 0 : 1

  app_service_id = azurerm_linux_function_app.this.id
  subnet_id      = var.virtual_network_integration.subnet_id
}

# ---------- Access ----------

resource "azurerm_role_assignment" "host" {
  for_each = local.host_roles

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = var.identity.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "this" {
  for_each = var.role_assignments

  scope                = azurerm_linux_function_app.this.id
  role_definition_name = each.value.role
  principal_id         = each.value.principal_id
  principal_type       = each.value.principal_type
}

# ---------- Private endpoints ----------

resource "azurerm_private_endpoint" "this" {
  for_each = local.private_endpoints

  name                = each.value.name
  location            = var.location
  resource_group_name = var.resource_group_name
  subnet_id           = var.private_endpoints.subnet_id
  tags                = var.tags

  private_service_connection {
    name                           = each.value.name
    private_connection_resource_id = each.value.target
    subresource_names              = [each.key]
    is_manual_connection           = false
  }

  dynamic "ip_configuration" {
    for_each = each.value.private_ip_address == null ? [] : [each.value.private_ip_address]

    content {
      name               = each.key
      private_ip_address = ip_configuration.value
      subresource_name   = each.key
      member_name        = each.key
    }
  }

  dynamic "private_dns_zone_group" {
    for_each = length(each.value.private_dns_zone_ids) > 0 ? [1] : []

    content {
      name                 = "default"
      private_dns_zone_ids = each.value.private_dns_zone_ids
    }
  }
}

# ---------- Logging ----------

resource "azurerm_monitor_diagnostic_setting" "this" {
  count = var.monitoring == null ? 0 : 1

  name                       = var.monitoring.diagnostic_setting_name
  target_resource_id         = azurerm_linux_function_app.this.id
  log_analytics_workspace_id = var.monitoring.log_analytics_workspace_id

  enabled_log {
    category = "FunctionAppLogs"
  }
}
