variable "name" {
  description = "Name to be used on all the resources as identifier"
  type        = string
}

variable "ssh_key_resource" {
  description = "Hetzner Cloud SSH key resource, authorized for the `kamal` user by cloud-init. Applies only on newly created servers (user_data and ssh_keys are in ignore_changes): a new key does not reach an existing one."
  type        = any
  sensitive   = true
}

variable "ssh_source_ips" {
  type        = list(string)
  nullable    = false
  description = "Source CIDR blocks allowed to reach port 937 (SSH), the only port the firewall opens. At least one; there is no default, so opening SSH to all addresses is a choice the caller states."

  validation {
    condition     = length(var.ssh_source_ips) > 0
    error_message = "ssh_source_ips needs at least one CIDR block."
  }

  validation {
    # cidrhost(ip, 0) prints the network address in canonical form, as in modules/hetzner/firewall.
    condition     = alltrue([for ip in var.ssh_source_ips : try(cidrhost(ip, 0) == split("/", ip)[0], false)])
    error_message = "Each ssh_source_ips entry must be a network CIDR block in canonical form, such as \"203.0.113.10/32\" or \"2001:db8::/32\"."
  }
}

variable "type" {
  type        = string
  description = "Server type (x86) of created server, use 'hcloud server-type list' to get a list of valid choices. Its disk holds the 40 GB system partition plus the jobs' storage pool."
}

variable "zone" {
  type        = string
  description = "Server location, use 'hcloud location list' to get a list of valid choices"
  default     = "nbg1"
}
