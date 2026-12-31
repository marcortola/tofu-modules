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
  description = "An array of subdomains to protect. Each route is keyed by its entry's key, which defaults to the entry's list index; set key to an entry's previous index to keep its route when an entry before it leaves the list."
  type = list(object({
    name    = string
    auth    = optional(bool, true)
    noindex = optional(bool, true)
    key     = optional(string)
  }))

  validation {
    condition     = alltrue([for subdomain in var.protected_subdomains : subdomain.key == null ? true : length(trimspace(subdomain.key)) > 0])
    error_message = "A protected subdomain's key must not be empty."
  }

  validation {
    condition = length(distinct([
      for index, subdomain in var.protected_subdomains : coalesce(subdomain.key, tostring(index))
    ])) == length(var.protected_subdomains)
    error_message = "Each protected subdomain needs its own route key: an entry without key takes its list index, so a key may not repeat another entry's key or index."
  }
}