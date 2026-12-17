# Plan tests: what the module would create, and which inputs it refuses. The provider is mocked, so
# they need no Azure access and create nothing.

mock_provider "azurerm" {
  # Role scopes and private endpoint targets are built from these IDs, which a plan doesn't know
  # otherwise
  override_resource {
    target          = azurerm_storage_account.this
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-plan-test/providers/Microsoft.Storage/storageAccounts/stplantest"
    }
  }
  override_resource {
    target          = azurerm_linux_function_app.this
    override_during = plan
    values = {
      id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-plan-test/providers/Microsoft.Web/sites/func-plan-test"
    }
  }
  override_resource {
    target          = azurerm_application_insights.this
    override_during = plan
    values = {
      id                = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-plan-test/providers/Microsoft.Insights/components/appi-plan-test"
      connection_string = "InstrumentationKey=00000000-0000-0000-0000-000000000000"
    }
  }
}

variables {
  name                 = "func-plan-test"
  resource_group_name  = "rg-plan-test"
  location             = "uksouth"
  service_plan_id      = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-shared/providers/Microsoft.Web/serverFarms/asp-shared"
  storage_account_name = "stplantest"

  identity = {
    id           = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-plan-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-plan-test"
    client_id    = "22222222-2222-2222-2222-222222222222"
    principal_id = "33333333-3333-3333-3333-333333333333"
  }

  runtime = {
    stack   = "python"
    version = "3.12"
  }

}

# ---------- Defaults ----------

run "defaults_are_secure" {
  command = plan

  assert {
    condition = (
      !azurerm_storage_account.this.shared_access_key_enabled && !azurerm_storage_account.this.allow_nested_items_to_be_public &&
      !azurerm_storage_account.this.local_user_enabled && azurerm_storage_account.this.min_tls_version == "TLS1_2"
    )
    error_message = "The host storage must have no keys, no anonymous access, no local users and TLS 1.2."
  }
  assert {
    condition = (
      azurerm_linux_function_app.this.https_only &&
      !azurerm_linux_function_app.this.ftp_publish_basic_authentication_enabled &&
      !azurerm_linux_function_app.this.webdeploy_publish_basic_authentication_enabled
    )
    error_message = "The app must be HTTPS only, and password deploys must be off."
  }
  assert {
    condition = (
      azurerm_linux_function_app.this.site_config[0].minimum_tls_version == "1.2" &&
      azurerm_linux_function_app.this.site_config[0].scm_minimum_tls_version == "1.2" &&
      azurerm_linux_function_app.this.site_config[0].ftps_state == "Disabled"
    )
    error_message = "Both sites must need TLS 1.2, and FTP must be off."
  }
}

run "defaults_run_as_the_identity" {
  command = plan

  assert {
    condition = (
      azurerm_linux_function_app.this.identity[0].type == "UserAssigned" &&
      azurerm_linux_function_app.this.identity[0].identity_ids == toset([var.identity.id]) &&
      azurerm_linux_function_app.this.key_vault_reference_identity_id == var.identity.id
    )
    error_message = "The app must run as the given identity, for Key Vault references too."
  }
  assert {
    condition = (
      azurerm_linux_function_app.this.storage_uses_managed_identity &&
      azurerm_linux_function_app.this.storage_account_name == "stplantest" &&
      azurerm_linux_function_app.this.app_settings["AzureWebJobsStorage__credential"] == "managedidentity" &&
      azurerm_linux_function_app.this.app_settings["AzureWebJobsStorage__clientId"] == var.identity.client_id
    )
    error_message = "The host must reach its storage as the identity."
  }
  assert {
    condition = (
      azurerm_role_assignment.host["blob"].role_definition_name == "Storage Blob Data Owner" &&
      azurerm_role_assignment.host["queue"].role_definition_name == "Storage Queue Data Contributor" &&
      alltrue([for assignment in values(azurerm_role_assignment.host) : assignment.principal_id == var.identity.principal_id && assignment.principal_type == "ServicePrincipal"])
    )
    error_message = "The identity must get the blob and queue roles the host needs."
  }
}

run "defaults_create_a_public_app_with_no_extras" {
  command = plan

  assert {
    condition = (
      length(azurerm_private_endpoint.this) == 0 && length(azurerm_application_insights.this) == 0 &&
      length(azurerm_monitor_diagnostic_setting.this) == 0 && length(azurerm_role_assignment.this) == 0 &&
      length(azurerm_role_assignment.host) == 2
    )
    error_message = "Private endpoints, monitoring and team roles must be optional."
  }
  assert {
    condition = (
      azurerm_storage_account.this.public_network_access == "Enabled" &&
      azurerm_linux_function_app.this.site_config[0].ip_restriction_default_action == "Allow" &&
      !azurerm_linux_function_app.this.site_config[0].vnet_route_all_enabled &&
      length(azurerm_app_service_virtual_network_swift_connection.this) == 0
    )
    error_message = "Without private endpoints, the app and its storage must be reachable, or nothing could use them."
  }
  assert {
    condition = (
      azurerm_linux_function_app.this.site_config[0].always_on &&
      azurerm_linux_function_app.this.functions_extension_version == "~4" &&
      !azurerm_linux_function_app.this.builtin_logging_enabled &&
      azurerm_linux_function_app.this.service_plan_id == var.service_plan_id
    )
    error_message = "The app must be always on, Functions 4, without legacy dashboard logging and on the given plan."
  }
}

# ---------- Runtimes ----------

run "python_runtime" {
  command = plan

  assert {
    condition     = azurerm_linux_function_app.this.site_config[0].application_stack[0].python_version == "3.12" && azurerm_linux_function_app.this.site_config[0].application_stack[0].node_version == null
    error_message = "python must set only python_version."
  }
  assert {
    condition     = azurerm_linux_function_app.this.app_settings["SCM_DO_BUILD_DURING_DEPLOYMENT"] == "true" && azurerm_linux_function_app.this.app_settings["ENABLE_ORYX_BUILD"] == "true"
    error_message = "Python packages must be installed by a remote build when code is deployed."
  }
}

run "node_runtime" {
  command = plan

  variables {
    runtime = { stack = "node", version = "22" }
  }

  assert {
    condition     = azurerm_linux_function_app.this.site_config[0].application_stack[0].node_version == "22" && azurerm_linux_function_app.this.site_config[0].application_stack[0].python_version == null
    error_message = "node must set only node_version."
  }
}

run "dotnet_isolated_runtime" {
  command = plan

  variables {
    runtime = { stack = "dotnet-isolated", version = "8.0" }
  }

  assert {
    condition     = azurerm_linux_function_app.this.site_config[0].application_stack[0].dotnet_version == "8.0" && azurerm_linux_function_app.this.site_config[0].application_stack[0].use_dotnet_isolated_runtime
    error_message = "dotnet-isolated must set dotnet_version and the isolated worker."
  }
  assert {
    condition     = azurerm_linux_function_app.this.app_settings["SCM_DO_BUILD_DURING_DEPLOYMENT"] == "false" && azurerm_linux_function_app.this.app_settings["ENABLE_ORYX_BUILD"] == "false"
    error_message = ".NET code is deployed already built, so there must be no remote build."
  }
}

run "java_runtime" {
  command = plan

  variables {
    runtime = { stack = "java", version = "21" }
  }

  assert {
    condition     = azurerm_linux_function_app.this.site_config[0].application_stack[0].java_version == "21"
    error_message = "java must set java_version."
  }
}

# ---------- Overrides ----------

run "app_settings_are_added_to_the_modules_own" {
  command = plan

  variables {
    app_settings = { GREETING = "hello", Feature_Flag = "on" }
  }

  assert {
    condition = (
      azurerm_linux_function_app.this.app_settings["GREETING"] == "hello" &&
      azurerm_linux_function_app.this.app_settings["Feature_Flag"] == "on" &&
      azurerm_linux_function_app.this.app_settings["AzureWebJobsStorage__credential"] == "managedidentity"
    )
    error_message = "App settings must be added alongside the module's own."
  }
}

run "private_endpoints_make_the_app_and_storage_private" {
  command = plan

  variables {
    virtual_network_integration = { subnet_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet/subnets/app" }
    private_endpoints = {
      subnet_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pe"
      sites     = { name = "pep-sites", private_dns_zone_ids = ["/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.azurewebsites.net"], private_ip_address = "10.0.1.4" }
      blob      = { name = "pep-blob", private_dns_zone_ids = ["/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"], private_ip_address = "10.0.1.5" }
      queue     = { name = "pep-queue", private_dns_zone_ids = ["/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.queue.core.windows.net"], private_ip_address = "10.0.1.6" }
    }
  }

  assert {
    condition = (
      azurerm_storage_account.this.public_network_access == "Disabled" &&
      azurerm_storage_account.this.network_rules[0].default_action == "Deny"
    )
    error_message = "With private endpoints, the host storage must not be public."
  }
  assert {
    condition = (
      azurerm_linux_function_app.this.site_config[0].ip_restriction_default_action == "Deny" &&
      length(azurerm_linux_function_app.this.site_config[0].ip_restriction) == 0 &&
      azurerm_linux_function_app.this.site_config[0].scm_ip_restriction_default_action == "Allow" &&
      !azurerm_linux_function_app.this.site_config[0].scm_use_main_ip_restriction &&
      azurerm_linux_function_app.this.public_network_access_enabled
    )
    error_message = "The app must refuse public traffic, while its deploy site stays reachable."
  }
  assert {
    condition = (
      azurerm_app_service_virtual_network_swift_connection.this[0].subnet_id == var.virtual_network_integration.subnet_id &&
      azurerm_app_service_virtual_network_swift_connection.this[0].app_service_id == azurerm_linux_function_app.this.id &&
      azurerm_linux_function_app.this.site_config[0].vnet_route_all_enabled
    )
    error_message = "All outbound traffic must go through the subnet."
  }
  assert {
    condition = alltrue([
      for key, address in { sites = "10.0.1.4", blob = "10.0.1.5", queue = "10.0.1.6" } :
      azurerm_private_endpoint.this[key].private_service_connection[0].subresource_names == tolist([key]) &&
      azurerm_private_endpoint.this[key].ip_configuration[0].private_ip_address == address &&
      azurerm_private_endpoint.this[key].ip_configuration[0].member_name == key &&
      azurerm_private_endpoint.this[key].private_dns_zone_group[0].private_dns_zone_ids == var.private_endpoints[key].private_dns_zone_ids
    ])
    error_message = "Each private endpoint must connect its own subresource at its own address, with its DNS zone."
  }
  assert {
    condition = (
      azurerm_private_endpoint.this["sites"].private_service_connection[0].private_connection_resource_id == azurerm_linux_function_app.this.id &&
      azurerm_private_endpoint.this["blob"].private_service_connection[0].private_connection_resource_id == azurerm_storage_account.this.id &&
      azurerm_private_endpoint.this["queue"].private_service_connection[0].private_connection_resource_id == azurerm_storage_account.this.id
    )
    error_message = "sites must connect to the app, and blob and queue to the host storage."
  }
}

run "private_endpoints_can_have_addresses_chosen_by_azure" {
  command = plan

  variables {
    private_endpoints = {
      subnet_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pe"
      sites     = { name = "pep-sites" }
      blob      = { name = "pep-blob" }
      queue     = { name = "pep-queue" }
    }
  }

  assert {
    condition     = alltrue([for endpoint in values(azurerm_private_endpoint.this) : length(endpoint.ip_configuration) == 0 && length(endpoint.private_dns_zone_group) == 0])
    error_message = "Without addresses or zones, Azure must choose the addresses and no DNS must be registered."
  }
}

run "monitoring_sends_telemetry_and_logs_as_the_identity" {
  command = plan

  variables {
    monitoring = {
      log_analytics_workspace_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-logs/providers/Microsoft.OperationalInsights/workspaces/law"
      application_insights_name  = "appi-plan-test"
    }
  }

  assert {
    condition = (
      !azurerm_application_insights.this[0].local_authentication_enabled &&
      azurerm_application_insights.this[0].workspace_id == var.monitoring.log_analytics_workspace_id
    )
    error_message = "Application Insights must refuse its key and store data in the workspace."
  }
  assert {
    condition = (
      azurerm_linux_function_app.this.app_settings["APPLICATIONINSIGHTS_AUTHENTICATION_STRING"] == "ClientId=${var.identity.client_id};Authorization=AAD" &&
      azurerm_role_assignment.host["telemetry"].role_definition_name == "Monitoring Metrics Publisher" &&
      azurerm_role_assignment.host["telemetry"].scope == azurerm_application_insights.this[0].id
    )
    error_message = "The app must send telemetry as its identity, which needs Monitoring Metrics Publisher."
  }
  assert {
    condition = (
      azurerm_monitor_diagnostic_setting.this[0].name == "to-log-analytics" &&
      [for log in azurerm_monitor_diagnostic_setting.this[0].enabled_log : log.category] == ["FunctionAppLogs"]
    )
    error_message = "FunctionAppLogs must go to the workspace."
  }
}

run "role_assignments_are_on_the_app" {
  command = plan

  variables {
    role_assignments = {
      deployer = { role = "Website Contributor", principal_id = "44444444-4444-4444-4444-444444444444", principal_type = "ServicePrincipal" }
      viewer   = { role = "Reader", principal_id = "55555555-5555-5555-5555-555555555555", principal_type = "Group" }
    }
  }

  assert {
    condition = (
      azurerm_role_assignment.this["deployer"].role_definition_name == "Website Contributor" &&
      azurerm_role_assignment.this["deployer"].scope == azurerm_linux_function_app.this.id &&
      azurerm_role_assignment.this["viewer"].principal_type == "Group"
    )
    error_message = "Team roles must be assigned on the app."
  }
}

# ---------- Refused inputs ----------

run "bad_name_is_refused" {
  command = plan

  variables {
    name = "Func_Bad"
  }

  expect_failures = [var.name]
}

run "bad_service_plan_id_is_refused" {
  command = plan

  variables {
    service_plan_id = "asp-shared"
  }

  expect_failures = [var.service_plan_id]
}

run "bad_storage_account_name_is_refused" {
  command = plan

  variables {
    storage_account_name = "st-plan-test"
  }

  expect_failures = [var.storage_account_name]
}

run "unknown_runtime_is_refused" {
  command = plan

  variables {
    runtime = { stack = "powershell", version = "7.4" }
  }

  expect_failures = [var.runtime]
}

run "unsupported_runtime_version_is_refused" {
  command = plan

  variables {
    runtime = { stack = "python", version = "3.9" }
  }

  expect_failures = [var.runtime]
}

run "reserved_app_setting_is_refused" {
  command = plan

  variables {
    app_settings = { AzureWebJobsStorage = "UseDevelopmentStorage=true" }
  }

  expect_failures = [var.app_settings]
}

run "build_setting_is_refused" {
  command = plan

  variables {
    app_settings = { ENABLE_ORYX_BUILD = "false" }
  }

  expect_failures = [var.app_settings]
}

run "bad_app_setting_name_is_refused" {
  command = plan

  variables {
    app_settings = { "1st-setting" = "x" }
  }

  expect_failures = [var.app_settings]
}

run "bad_private_ip_is_refused" {
  command = plan

  variables {
    private_endpoints = {
      subnet_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pe"
      sites     = { name = "pep-sites", private_ip_address = "10.0.1" }
      blob      = { name = "pep-blob" }
      queue     = { name = "pep-queue" }
    }
  }

  expect_failures = [var.private_endpoints]
}

run "repeated_private_ip_is_refused" {
  command = plan

  variables {
    private_endpoints = {
      subnet_id = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet/subnets/pe"
      sites     = { name = "pep-sites", private_ip_address = "10.0.1.4" }
      blob      = { name = "pep-blob", private_ip_address = "10.0.1.4" }
      queue     = { name = "pep-queue" }
    }
  }

  expect_failures = [var.private_endpoints]
}

run "unknown_role_is_refused" {
  command = plan

  variables {
    role_assignments = {
      owner = { role = "Owner", principal_id = "44444444-4444-4444-4444-444444444444", principal_type = "User" }
    }
  }

  expect_failures = [var.role_assignments]
}

run "bad_principal_id_is_refused" {
  command = plan

  variables {
    role_assignments = {
      me = { role = "Reader", principal_id = "me@example.com", principal_type = "User" }
    }
  }

  expect_failures = [var.role_assignments]
}

run "bad_principal_type_is_refused" {
  command = plan

  variables {
    role_assignments = {
      me = { role = "Reader", principal_id = "44444444-4444-4444-4444-444444444444", principal_type = "ManagedIdentity" }
    }
  }

  expect_failures = [var.role_assignments]
}
