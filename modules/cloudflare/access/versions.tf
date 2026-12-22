terraform {
  # Every module here targets OpenTofu v1.10.0 or later, the release that added the native
  # S3 lockfile (use_lockfile) the roots' state backends rely on (docs/state-backend.md).
  # The inputs' validation also refers to other variables, which OpenTofu allows from v1.9.0.
  required_version = ">= 1.10.0"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
    # random_bytes, which generates the tunnel secret, arrived in v3.6.0.
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
