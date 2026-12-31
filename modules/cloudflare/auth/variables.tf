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

variable "zone" {
  description = "domain.com"
  type        = string
}

variable "shared_auth_user" {
  description = "Basic HTTP Username"
  type        = string
  sensitive   = true
}

variable "shared_auth_password" {
  description = "Basic HTTP Username"
  type        = string
  sensitive   = true
}

variable "protected_subdomains" {
  description = "An array of subdomains to protect. Each route is keyed by its entry's key, which defaults to the entry's list index; when an entry leaves the list, set key on each later entry to its current route key (its key, or its index when it sets none) to keep its route."
  type = list(object({
    name    = string
    auth    = optional(bool, true)
    noindex = optional(bool, true)
    key     = optional(string)
  }))

  validation {
    condition     = alltrue([for subdomain in var.protected_subdomains : subdomain.key == null ? true : can(regex("^\\S+$", subdomain.key))])
    error_message = "A protected subdomain's key must not be empty or contain whitespace: it is the route's address in the state."
  }

  validation {
    condition = length(distinct([
      for index, subdomain in var.protected_subdomains : coalesce(subdomain.key, tostring(index))
    ])) == length(var.protected_subdomains)
    error_message = "Each protected subdomain needs its own route key: an entry without key takes its list index, so no two entries may share a route key, an entry's key or, when it sets none, its index."
  }
}