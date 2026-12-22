variable "token" {
  description = "Cloudflare API token. Leave null to have the provider read CLOUDFLARE_API_TOKEN from the environment."
  type        = string
  default     = null
  sensitive   = true
}

variable "name" {
  description = "Name to be used on all the resources as identifier"
  type        = string
}

variable "account_id" {
  description = "Id of the Cloudflare account that holds the Zero Trust organisation, the Access applications and the tunnel"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.account_id))
    error_message = "account_id must be a 32-character hexadecimal account id."
  }
}

variable "zone_id" {
  description = "Id of the zone that holds the applications' hostnames. Required while an application has a service and dns_record on, since the module then creates its proxied CNAME there; null (the default) otherwise."
  type        = string
  default     = null

  validation {
    condition     = var.zone_id == null ? true : can(regex("^[0-9a-f]{32}$", var.zone_id))
    error_message = "zone_id must be a 32-character hexadecimal zone id."
  }

  validation {
    condition     = var.zone_id != null || alltrue([for app in values(var.applications) : app.service == null || !app.dns_record])
    error_message = "zone_id is required while an application has a service and dns_record on: the module creates its proxied CNAME in that zone."
  }
}

variable "team_name" {
  description = "Zero Trust team name, the first label of the team domain <team_name>.cloudflareaccess.com. cloudflared checks each tunnel request's Access token against it."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.team_name))
    error_message = "team_name must be lower-case letters, digits and hyphens, the label before .cloudflareaccess.com."
  }
}

variable "applications" {
  description = "Access applications by key. hostname is the name Access protects; session_duration how long a login lasts (Go duration such as 24h); service, when set, the origin a tunnel serves the hostname from (scheme, host and optional port, no path, e.g. http://grafana:3000), and the module then creates the tunnel's ingress, which requires the Access token, and, while dns_record is true (the default), the hostname's proxied CNAME; dns_record false creates the ingress only, while the hostname's old record still serves. Without a service the module creates only the Access application, and the hostname's DNS record stays with the caller; public_paths, allowed only without a service, lists path patterns Access lets through without a login, such as /.well-known/acme-challenge/*."
  type = map(object({
    hostname         = string
    session_duration = optional(string, "24h")
    service          = optional(string)
    dns_record       = optional(bool, true)
    public_paths     = optional(list(string), [])
  }))

  validation {
    condition     = length(var.applications) > 0
    error_message = "applications must hold at least one application."
  }

  validation {
    condition     = alltrue([for app in values(var.applications) : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", app.hostname))])
    error_message = "Each application's hostname must be a lower-case host name such as grafana.example.com."
  }

  validation {
    condition     = length(distinct([for app in values(var.applications) : app.hostname])) == length(var.applications)
    error_message = "Each application needs its own hostname."
  }

  validation {
    condition     = alltrue([for app in values(var.applications) : can(regex("^([0-9]+(\\.[0-9]+)?(ns|us|µs|ms|s|m|h))+$", app.session_duration))])
    error_message = "Each application's session_duration must be a Go duration such as 30m, 24h or 2h45m."
  }

  # Access validates the token on HTTP requests only (cloudflared's origin_request.access), so a
  # tunnel service is an HTTP or HTTPS origin, and cloudflared refuses a service with a path, a
  # trailing slash included.
  validation {
    condition     = alltrue([for app in values(var.applications) : app.service == null ? true : can(regex("^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?$", app.service))])
    error_message = "Each application's service must be an http:// or https:// origin with a host and an optional port and no path, such as http://grafana:3000, since cloudflared checks the Access token on HTTP requests only and refuses a path."
  }

  validation {
    condition     = alltrue(flatten([for app in values(var.applications) : [for path in app.public_paths : can(regex("^/[^\\s]*$", path))]]))
    error_message = "Each public path must be a path pattern starting with /, such as /.well-known/acme-challenge/*."
  }

  # A public path skips Access at Cloudflare's edge only: cloudflared's access.required still
  # refuses the request without an Access token, so a tunnel application cannot have one.
  validation {
    condition     = alltrue([for app in values(var.applications) : app.service == null || length(app.public_paths) == 0])
    error_message = "public_paths is for applications without a service: cloudflared requires the Access token on every request a tunnel serves."
  }
}

variable "allowed_emails" {
  description = "Email addresses allowed through Access; each logs in with a one-time PIN sent to that address. Sensitive: pass them from a secret store, never a committed file."
  type        = list(string)
  sensitive   = true

  validation {
    condition     = length(var.allowed_emails) > 0
    error_message = "allowed_emails must hold at least one email address."
  }

  validation {
    condition     = alltrue([for email in var.allowed_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", email))])
    error_message = "Each allowed email must be an email address such as ops@example.com."
  }
}

variable "identity_provider_id" {
  description = "Id of the account's one-time PIN identity provider when another call of this module, a resource in the root, or the dashboard already created it. Null (the default) creates one, owned by this call: destroying the call deletes it for every call that passed its id."
  type        = string
  default     = null

  validation {
    condition     = var.identity_provider_id == null ? true : can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.identity_provider_id))
    error_message = "identity_provider_id must be the identity provider's UUID."
  }
}

variable "tunnel_name" {
  description = "Name of the remotely managed tunnel that serves the applications with a service. Required while an application has a service; unused otherwise."
  type        = string
  default     = null

  validation {
    condition     = var.tunnel_name == null ? true : length(trimspace(var.tunnel_name)) > 0
    error_message = "tunnel_name must not be empty."
  }

  validation {
    condition     = var.tunnel_name != null || alltrue([for app in values(var.applications) : app.service == null])
    error_message = "tunnel_name is required while an application has a service."
  }
}

variable "tunnel_health_notification" {
  description = "Create a Cloudflare notification policy that emails notification_emails when the tunnel's health status changes. Needs an application with a service."
  type        = bool
  default     = false

  validation {
    condition     = !var.tunnel_health_notification || anytrue([for app in values(var.applications) : app.service != null])
    error_message = "tunnel_health_notification needs a tunnel, so an application with a service."
  }
}

variable "notification_emails" {
  description = "Email addresses the tunnel health notification goes to. Required while tunnel_health_notification is on. Sensitive: pass them from a secret store, never a committed file."
  type        = list(string)
  default     = []
  sensitive   = true

  validation {
    condition     = !var.tunnel_health_notification || length(var.notification_emails) > 0
    error_message = "notification_emails must hold at least one email address while tunnel_health_notification is on."
  }

  validation {
    condition     = alltrue([for email in var.notification_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", email))])
    error_message = "Each notification email must be an email address such as ops@example.com."
  }
}
