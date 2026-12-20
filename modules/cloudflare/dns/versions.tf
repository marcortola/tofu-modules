terraform {
  # Every module here targets OpenTofu v1.10.0 or later, the release that added the native
  # S3 lockfile (use_lockfile) the roots' state backends rely on (docs/state-backend.md).
  required_version = ">= 1.10.0"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
  }
}
