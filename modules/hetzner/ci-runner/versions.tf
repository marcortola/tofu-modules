terraform {
  # Every module here targets OpenTofu v1.10.0 or later, the release that added the native
  # S3 lockfile (use_lockfile) the roots' state backends rely on (docs/state-backend.md).
  required_version = ">= 1.10.0"

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.45"
    }
    # The cloud-init render (data "cloudinit_config") runs on this provider.
    cloudinit = {
      source  = "hashicorp/cloudinit"
      version = "~> 2.3"
    }
  }
}
