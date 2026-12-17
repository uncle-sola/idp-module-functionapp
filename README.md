# idp-module-functionapp

A reusable Terraform module that creates an Azure function app on Linux, on an App Service plan you
already have, with secure defaults. It is part of the IDP self-service platform, and works on its own
too.

It creates the function app, its own storage account for the Functions host and, if you ask for them,
VNet integration, private endpoints for the app and its storage, deploy roles and monitoring. It
doesn't deploy code: teams deploy their own, signed in with Entra ID.

## Defaults

| Setting | Default | Can you change it? |
|---|---|---|
| Plan | An existing Linux App Service plan, which can be in another resource group and shared with other apps | Yes, with `service_plan_id` |
| Runtime | Functions 4 with Python, Node.js, .NET isolated or Java | Yes, with `runtime` |
| Identity | A user-assigned managed identity you give it, for host storage, telemetry and Key Vault references | Yes, with `identity` |
| Host storage | Its own account. Entra sign-in only: no account keys, no anonymous access | No |
| Deploys | Entra sign-in only. FTP and password deploys are off, and the deployed package runs read-only | No |
| HTTPS | Only, with TLS 1.2 or later on the app and its deploy site | No |
| Always on | On, so timers and queues keep firing | No |
| Public access | On, unless there are private endpoints. Then only the deploy site is public | Yes, with `private_endpoints` |

## Usage

```hcl
module "functionapp" {
  source = "git::https://github.com/uncle-sola/idp-module-functionapp.git?ref=v1.0.0"

  name                 = "dev-idp-uks-func-payments"
  resource_group_name  = "dev-idp-uks-rg-payments"
  location             = "uksouth"
  service_plan_id      = var.shared_plan_id
  storage_account_name = "devidpuksfnpayments"

  identity = {
    id           = var.payments_identity.id
    client_id    = var.payments_identity.client_id
    principal_id = var.payments_identity.principal_id
  }

  runtime = { stack = "python", version = "3.12" }

  virtual_network_integration = { subnet_id = var.app_subnet_id }

  private_endpoints = {
    subnet_id = var.private_endpoint_subnet_id
    sites     = { name = "dev-idp-uks-pep-payments-func", private_dns_zone_ids = [var.sites_zone_id] }
    blob      = { name = "dev-idp-uks-pep-payments-fnblob", private_dns_zone_ids = [var.blob_zone_id] }
    queue     = { name = "dev-idp-uks-pep-payments-fnqueue", private_dns_zone_ids = [var.queue_zone_id] }
  }

  role_assignments = {
    pipeline = {
      role           = "Website Contributor"
      principal_id   = var.pipeline_principal_id
      principal_type = "ServicePrincipal"
    }
  }

  monitoring = {
    log_analytics_workspace_id = var.workspace_id
    application_insights_name  = "dev-idp-uks-appi-payments"
  }
}
```

Pin `ref` to a release. See [examples/default](examples/default) for the smallest configuration and
[examples/complete](examples/complete) for every feature.

### Good to know

- **The identity comes first.** The module gives it Storage Blob Data Owner and Storage Queue Data
  Contributor on the host storage, and Monitoring Metrics Publisher on Application Insights. Until
  those roles have spread through Azure, a few minutes, the host logs storage errors and then
  recovers by itself.
- **Private endpoints need VNet integration.** With `private_endpoints`, the host storage refuses the
  internet, so the app has to reach it through `virtual_network_integration`, with the
  `privatelink.blob.core.windows.net` and `privatelink.queue.core.windows.net` zones linked to that
  network. Apps on one plan all use the same integration subnet.
- **The deploy site stays public.** Pipelines on the internet deploy through
  `<name>.scm.azurewebsites.net`, signed in with Entra ID and a role such as Website Contributor on
  the app. Calling the app itself only works through its private endpoint.
- **Deploying code:** for example `az functionapp deployment source config-zip --resource-group <rg>
  --name <name> --src app.zip`, or the `Azure/functions-action` GitHub Action after `azure/login`.
- **Python and Node.js are built when deployed.** The module turns on the deploy site's remote build
  (`SCM_DO_BUILD_DURING_DEPLOYMENT`), which installs `requirements.txt` or `package.json`. Terraform
  leaves `WEBSITE_RUN_FROM_PACKAGE` to the deploy: a remote build removes it. .NET and Java code is
  deployed already built.
- **Application Insights adds an alert rule.** A few minutes after it is created, Azure adds a
  "Failure Anomalies" smart detector rule next to it, which Terraform doesn't manage. Deleting the
  rule only makes Azure add it again. It stops Terraform destroying the resource group unless the
  provider has `features { resource_group { prevent_deletion_if_contains_resources = false } }`, as
  the examples do. Whoever destroys it needs
  `Microsoft.AlertsManagement/smartDetectorAlertRules/delete`. azurerm's `disable_generated_rule`
  only turns the rule off, and waits up to ten minutes for it to appear first.
- **Terraform reads the publishing profile.** The azurerm provider calls
  `Microsoft.Web/sites/publishxml/action` and lists the app settings
  (`Microsoft.Web/sites/config/list/action`) every time it reads the app, so whoever runs a plan
  needs both as well as Reader. Password deploys are off, so the profile's passwords don't work.
- **Changing the runtime's stack** (for example Python to Node.js) changes the app in place, but the
  code you deployed stops working until you deploy code for the new stack.
- **Names are global:** a plan can't tell that someone else is using the app's or the storage
  account's name. The apply fails if so.

## Running it locally

`scripts/tf.sh` runs the examples and tests with your own `az login`:

```bash
./scripts/tf.sh validate                  # formatting, the module and both examples
./scripts/tf.sh test                      # plan tests, no Azure needed
EXAMPLE=complete ./scripts/tf.sh plan     # plan an example
EXAMPLE=complete ./scripts/tf.sh apply    # shows the saved plan and asks first
EXAMPLE=complete ./scripts/tf.sh destroy-non-protected   # keep the app and its host storage, destroy the rest
EXAMPLE=complete ./scripts/tf.sh destroy                 # destroy everything
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to change the module and how releases work.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.9.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.12.0, < 6.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | >= 5.12.0, < 6.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [azurerm_app_service_virtual_network_swift_connection.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/app_service_virtual_network_swift_connection) | resource |
| [azurerm_application_insights.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/application_insights) | resource |
| [azurerm_linux_function_app.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/linux_function_app) | resource |
| [azurerm_monitor_diagnostic_setting.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/monitor_diagnostic_setting) | resource |
| [azurerm_private_endpoint.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/private_endpoint) | resource |
| [azurerm_role_assignment.host](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_storage_account.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/storage_account) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_identity"></a> [identity](#input\_identity) | The existing user-assigned managed identity the app runs as. The app reaches its host storage,<br/>Application Insights and anything else you grant the identity with it, never with keys. The module<br/>gives it the roles the host storage and Application Insights need.<br/><br/>- `id` - its resource ID.<br/>- `client_id` - its client ID.<br/>- `principal_id` - its object ID, which roles are assigned to. | <pre>object({<br/>    id           = string<br/>    client_id    = string<br/>    principal_id = string<br/>  })</pre> | n/a | yes |
| <a name="input_location"></a> [location](#input\_location) | Azure region, e.g. uksouth. It must be the App Service plan's region. | `string` | n/a | yes |
| <a name="input_name"></a> [name](#input\_name) | Name of the function app. It is also its address, <name>.azurewebsites.net, so it is unique across the whole of Azure. | `string` | n/a | yes |
| <a name="input_resource_group_name"></a> [resource\_group\_name](#input\_resource\_group\_name) | Name of the existing resource group to create the function app and its host storage in. It can be a different resource group from the App Service plan's. | `string` | n/a | yes |
| <a name="input_runtime"></a> [runtime](#input\_runtime) | Language and version the functions are written in: python (3.11 or 3.12), node (20 or 22), dotnet-isolated (8.0) or java (17 or 21). | <pre>object({<br/>    stack   = string<br/>    version = string<br/>  })</pre> | n/a | yes |
| <a name="input_service_plan_id"></a> [service\_plan\_id](#input\_service\_plan\_id) | Resource ID of the existing Linux App Service plan to run on (Basic or above, for VNet integration and private endpoints). Other apps can share it. | `string` | n/a | yes |
| <a name="input_storage_account_name"></a> [storage\_account\_name](#input\_storage\_account\_name) | Name of the storage account the module creates for the Functions host (its leases, keys and queues). Names are unique across Azure. Keep your own data elsewhere. | `string` | n/a | yes |
| <a name="input_app_settings"></a> [app\_settings](#input\_app\_settings) | Your own app settings, as environment variables. Don't put secrets here: use a Key Vault reference, @Microsoft.KeyVault(SecretUri=...), which the app reads as its identity. Names the module or Azure set (AzureWebJobs*, FUNCTIONS\_*, WEBSITE\_*, APPLICATIONINSIGHTS\_*, SCM\_*, ENABLE\_ORYX\_BUILD) are refused. | `map(string)` | `{}` | no |
| <a name="input_monitoring"></a> [monitoring](#input\_monitoring) | Where the app's telemetry and logs go, or null for nowhere. The module creates an Application<br/>Insights resource, which the app sends to as its identity (local authentication is off), and a<br/>diagnostic setting that sends FunctionAppLogs.<br/><br/>- `log_analytics_workspace_id` - workspace that stores both.<br/>- `application_insights_name` - name for the Application Insights resource.<br/>- `diagnostic_setting_name` - name of the diagnostic setting. | <pre>object({<br/>    log_analytics_workspace_id = string<br/>    application_insights_name  = string<br/>    diagnostic_setting_name    = optional(string, "to-log-analytics")<br/>  })</pre> | `null` | no |
| <a name="input_private_endpoints"></a> [private\_endpoints](#input\_private\_endpoints) | Private endpoints for the app and its host storage, or null for none. With them, the app can only<br/>be called through its private endpoint, and its host storage can't be reached from the internet,<br/>so set virtual\_network\_integration too. The deploy site (<name>.scm.azurewebsites.net) stays public:<br/>deploying still needs an Entra sign-in with a role such as Website Contributor, because password<br/>deploys are off. Without them, anyone can call the app and the host storage is public, though its<br/>keys are still off.<br/><br/>- `subnet_id` - subnet to create all three in.<br/>- `sites`, `blob` and `queue` - one each for the app, the host storage's blobs and its queues:<br/>  - `name` - name of the private endpoint.<br/>  - `private_dns_zone_ids` - privatelink.azurewebsites.net, privatelink.blob.core.windows.net and<br/>    privatelink.queue.core.windows.net zones to register the address in.<br/>  - `private_ip_address` - fixed address in the subnet, or null to let Azure choose. Changing it<br/>    recreates the private endpoint only. | <pre>object({<br/>    subnet_id = string<br/>    sites = object({<br/>      name                 = string<br/>      private_dns_zone_ids = optional(list(string), [])<br/>      private_ip_address   = optional(string)<br/>    })<br/>    blob = object({<br/>      name                 = string<br/>      private_dns_zone_ids = optional(list(string), [])<br/>      private_ip_address   = optional(string)<br/>    })<br/>    queue = object({<br/>      name                 = string<br/>      private_dns_zone_ids = optional(list(string), [])<br/>      private_ip_address   = optional(string)<br/>    })<br/>  })</pre> | `null` | no |
| <a name="input_role_assignments"></a> [role\_assignments](#input\_role\_assignments) | Who can manage or deploy to the app. The map key is a name you choose and must not change later,<br/>because it identifies the assignment.<br/><br/>- `role` - Website Contributor (deploy code and change settings) or Reader (see it).<br/>- `principal_id` - object ID of the user, group or service principal in Entra ID.<br/>- `principal_type` - User, Group or ServicePrincipal (managed identities are service principals). | <pre>map(object({<br/>    role           = string<br/>    principal_id   = string<br/>    principal_type = string<br/>  }))</pre> | `{}` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags for every resource the module creates. | `map(string)` | `{}` | no |
| <a name="input_virtual_network_integration"></a> [virtual\_network\_integration](#input\_virtual\_network\_integration) | The app's outbound traffic (VNet integration), or null for none. All its outbound traffic then goes<br/>through the network, which is how it reaches its private host storage.<br/><br/>- `subnet_id` - subnet delegated to Microsoft.Web/serverFarms. Apps on the same plan must use the<br/>  same subnet. | <pre>object({<br/>    subnet_id = string<br/>  })</pre> | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_application_insights_id"></a> [application\_insights\_id](#output\_application\_insights\_id) | Resource ID of the Application Insights resource, or null without monitoring. |
| <a name="output_default_hostname"></a> [default\_hostname](#output\_default\_hostname) | The app's address, e.g. example.azurewebsites.net. With private endpoints it only answers through them. |
| <a name="output_id"></a> [id](#output\_id) | Resource ID of the function app. |
| <a name="output_name"></a> [name](#output\_name) | Name of the function app. |
| <a name="output_private_ip_addresses"></a> [private\_ip\_addresses](#output\_private\_ip\_addresses) | Private endpoints' addresses by host name, e.g. { "example.azurewebsites.net" = "10.0.1.4", "example.scm.azurewebsites.net" = "10.0.1.4", "stexample.blob.core.windows.net" = "10.0.1.5", ... }. Empty without private endpoints. |
| <a name="output_storage_account_id"></a> [storage\_account\_id](#output\_storage\_account\_id) | Resource ID of the host storage account. |
| <a name="output_storage_account_name"></a> [storage\_account\_name](#output\_storage\_account\_name) | Name of the host storage account. |
<!-- END_TF_DOCS -->
