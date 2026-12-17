output "id" {
  description = "Resource ID of the function app."
  value       = azurerm_linux_function_app.this.id
}

output "name" {
  description = "Name of the function app."
  value       = azurerm_linux_function_app.this.name
}

output "default_hostname" {
  description = "The app's address, e.g. example.azurewebsites.net. With private endpoints it only answers through them."
  value       = azurerm_linux_function_app.this.default_hostname
}

output "storage_account_id" {
  description = "Resource ID of the host storage account."
  value       = azurerm_storage_account.this.id
}

output "storage_account_name" {
  description = "Name of the host storage account."
  value       = azurerm_storage_account.this.name
}

output "application_insights_id" {
  description = "Resource ID of the Application Insights resource, or null without monitoring."
  value       = var.monitoring == null ? null : azurerm_application_insights.this[0].id
}

output "private_ip_addresses" {
  description = "Private endpoints' addresses by host name, e.g. { \"example.azurewebsites.net\" = \"10.0.1.4\", \"example.scm.azurewebsites.net\" = \"10.0.1.4\", \"stexample.blob.core.windows.net\" = \"10.0.1.5\", ... }. Empty without private endpoints."
  value = merge([
    for endpoint in values(azurerm_private_endpoint.this) : merge(
      { for config in endpoint.custom_dns_configs : config.fqdn => config.ip_addresses[0] },
      merge(flatten([
        for zone in endpoint.private_dns_zone_configs : [
          for record in zone.record_sets : { (replace(trimsuffix(record.fqdn, "."), ".privatelink.", ".")) = record.ip_addresses[0] }
        ]
      ])...)
    )
  ]...)
}
