# ---------- Required ----------

variable "name" {
  description = "Name of the function app. It is also its address, <name>.azurewebsites.net, so it is unique across the whole of Azure."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,58}[a-z0-9]$", var.name))
    error_message = "name must be 2-60 characters: lower-case letters, digits and hyphens, starting and ending with a letter or digit."
  }
}

variable "resource_group_name" {
  description = "Name of the existing resource group to create the function app and its host storage in. It can be a different resource group from the App Service plan's."
  type        = string
  nullable    = false
}

variable "location" {
  description = "Azure region, e.g. uksouth. It must be the App Service plan's region."
  type        = string
  nullable    = false
}

variable "service_plan_id" {
  description = "Resource ID of the existing Linux App Service plan to run on (Basic or above, for VNet integration and private endpoints). Other apps can share it."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Web/serverFarms/[^/]+$", var.service_plan_id))
    error_message = "service_plan_id must be an App Service plan's resource ID."
  }
}

variable "storage_account_name" {
  description = "Name of the storage account the module creates for the Functions host (its leases, keys and queues). Names are unique across Azure. Keep your own data elsewhere."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.storage_account_name))
    error_message = "storage_account_name must be 3-24 lower-case letters and digits."
  }
}

variable "identity" {
  description = <<-EOT
    The existing user-assigned managed identity the app runs as. The app reaches its host storage,
    Application Insights and anything else you grant the identity with it, never with keys. The module
    gives it the roles the host storage and Application Insights need.

    - `id` - its resource ID.
    - `client_id` - its client ID.
    - `principal_id` - its object ID, which roles are assigned to.
  EOT
  type = object({
    id           = string
    client_id    = string
    principal_id = string
  })
  nullable = false
}

variable "runtime" {
  description = "Language and version the functions are written in: python (3.11 or 3.12), node (20 or 22), dotnet-isolated (8.0) or java (17 or 21)."
  type = object({
    stack   = string
    version = string
  })
  nullable = false

  validation {
    condition = contains(lookup({
      python            = ["3.11", "3.12"]
      node              = ["20", "22"]
      "dotnet-isolated" = ["8.0"]
      java              = ["17", "21"]
    }, var.runtime.stack, []), var.runtime.version)
    error_message = "runtime must be python 3.11 or 3.12, node 20 or 22, dotnet-isolated 8.0, or java 17 or 21."
  }
}

# ---------- App settings ----------

variable "app_settings" {
  description = "Your own app settings, as environment variables. Don't put secrets here: use a Key Vault reference, @Microsoft.KeyVault(SecretUri=...), which the app reads as its identity. Names the module or Azure set (AzureWebJobs*, FUNCTIONS_*, WEBSITE_*, APPLICATIONINSIGHTS_*, SCM_*, ENABLE_ORYX_BUILD) are refused."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for name in keys(var.app_settings) : can(regex("^[A-Za-z_][A-Za-z0-9_]{0,63}$", name))])
    error_message = "App setting names must be 1-64 characters: letters, digits and underscores, not starting with a digit."
  }

  validation {
    condition     = alltrue([for name in keys(var.app_settings) : !can(regex("(?i)^(AzureWebJobs|FUNCTIONS_|WEBSITE_|WEBSITES_|APPLICATIONINSIGHTS_|SCM_|APPINSIGHTS_|ENABLE_ORYX_BUILD$)", name))])
    error_message = "App setting names starting AzureWebJobs, FUNCTIONS_, WEBSITE_, WEBSITES_, APPLICATIONINSIGHTS_, APPINSIGHTS_ or SCM_, and ENABLE_ORYX_BUILD, are set by the module or by Azure."
  }
}

variable "tags" {
  description = "Tags for every resource the module creates."
  type        = map(string)
  default     = {}
}

# ---------- Network ----------

variable "virtual_network_integration" {
  description = <<-EOT
    The app's outbound traffic (VNet integration), or null for none. All its outbound traffic then goes
    through the network, which is how it reaches its private host storage.

    - `subnet_id` - subnet delegated to Microsoft.Web/serverFarms. Apps on the same plan must use the
      same subnet.
  EOT
  type = object({
    subnet_id = string
  })
  default = null
}

variable "private_endpoints" {
  description = <<-EOT
    Private endpoints for the app and its host storage, or null for none. With them, the app can only
    be called through its private endpoint, and its host storage can't be reached from the internet,
    so set virtual_network_integration too. The deploy site (<name>.scm.azurewebsites.net) stays public:
    deploying still needs an Entra sign-in with a role such as Website Contributor, because password
    deploys are off. Without them, anyone can call the app and the host storage is public, though its
    keys are still off.

    - `subnet_id` - subnet to create all three in.
    - `sites`, `blob` and `queue` - one each for the app, the host storage's blobs and its queues:
      - `name` - name of the private endpoint.
      - `private_dns_zone_ids` - privatelink.azurewebsites.net, privatelink.blob.core.windows.net and
        privatelink.queue.core.windows.net zones to register the address in.
      - `private_ip_address` - fixed address in the subnet, or null to let Azure choose. Changing it
        recreates the private endpoint only.
  EOT
  type = object({
    subnet_id = string
    sites = object({
      name                 = string
      private_dns_zone_ids = optional(list(string), [])
      private_ip_address   = optional(string)
    })
    blob = object({
      name                 = string
      private_dns_zone_ids = optional(list(string), [])
      private_ip_address   = optional(string)
    })
    queue = object({
      name                 = string
      private_dns_zone_ids = optional(list(string), [])
      private_ip_address   = optional(string)
    })
  })
  default = null

  validation {
    condition = var.private_endpoints == null ? true : alltrue([
      for endpoint in [var.private_endpoints.sites, var.private_endpoints.blob, var.private_endpoints.queue] :
      endpoint.private_ip_address == null || can(cidrnetmask("${endpoint.private_ip_address}/32"))
    ])
    error_message = "private_ip_address must be an IPv4 address, e.g. 10.0.1.4."
  }

  validation {
    condition = var.private_endpoints == null ? true : length(compact([
      var.private_endpoints.sites.private_ip_address, var.private_endpoints.blob.private_ip_address, var.private_endpoints.queue.private_ip_address
      ])) == length(distinct(compact([
        var.private_endpoints.sites.private_ip_address, var.private_endpoints.blob.private_ip_address, var.private_endpoints.queue.private_ip_address
    ])))
    error_message = "The private endpoints' addresses must all be different."
  }
}

# ---------- Access ----------

variable "role_assignments" {
  description = <<-EOT
    Who can manage or deploy to the app. The map key is a name you choose and must not change later,
    because it identifies the assignment.

    - `role` - Website Contributor (deploy code and change settings) or Reader (see it).
    - `principal_id` - object ID of the user, group or service principal in Entra ID.
    - `principal_type` - User, Group or ServicePrincipal (managed identities are service principals).
  EOT
  type = map(object({
    role           = string
    principal_id   = string
    principal_type = string
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for assignment in values(var.role_assignments) : contains(["Website Contributor", "Reader"], assignment.role)])
    error_message = "role must be Website Contributor or Reader."
  }

  validation {
    condition = alltrue([
      for assignment in values(var.role_assignments) :
      can(regex("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$", assignment.principal_id))
    ])
    error_message = "principal_id must be an Entra object ID (a GUID)."
  }

  validation {
    condition     = alltrue([for assignment in values(var.role_assignments) : contains(["User", "Group", "ServicePrincipal"], assignment.principal_type)])
    error_message = "principal_type must be User, Group or ServicePrincipal."
  }
}

# ---------- Monitoring ----------

variable "monitoring" {
  description = <<-EOT
    Where the app's telemetry and logs go, or null for nowhere. The module creates an Application
    Insights resource, which the app sends to as its identity (local authentication is off), and a
    diagnostic setting that sends FunctionAppLogs.

    - `log_analytics_workspace_id` - workspace that stores both.
    - `application_insights_name` - name for the Application Insights resource.
    - `diagnostic_setting_name` - name of the diagnostic setting.
  EOT
  type = object({
    log_analytics_workspace_id = string
    application_insights_name  = string
    diagnostic_setting_name    = optional(string, "to-log-analytics")
  })
  default = null
}
