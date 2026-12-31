provider "cloudflare" {
  api_token = var.token
}

data "cloudflare_accounts" "accounts" {
}

data "cloudflare_zone" "zone" {
  filter = {
    name   = var.zone
    status = "active"
    account = {
      id = local.account_id
    }
  }
}

locals {
  account_id = data.cloudflare_accounts.accounts.result[0].id

  # Both secret bindings every basic-auth Worker reads, sorted by name: the order v4 state holds them in, so
  # upgrading a v2.0.0 Worker plans no bindings change.
  auth_bindings = [
    {
      name = "shared_auth_password"
      type = "secret_text"
      text = var.shared_auth_password
    },
    {
      name = "shared_auth_user"
      type = "secret_text"
      text = var.shared_auth_user
    },
  ]
}

# Provider v5 upgrades each script's v4 state in place. script_name forces a replacement, so
# it keeps the name v2.0.0 derived from the zone.
resource "cloudflare_workers_script" "auth_noindex_worker_script" {
  account_id  = local.account_id
  script_name = replace(replace(replace("${var.zone}_basic-auth-noindex", "/[^a-zA-Z_]/", "_"), "/_+/", "_"), "/^_+|_+$/", "")
  content     = file("${path.module}/cf-workers/auth-noindex-worker.js")
  bindings    = local.auth_bindings
}

resource "cloudflare_workers_script" "auth_only_worker_script" {
  account_id  = local.account_id
  script_name = replace(replace(replace("${var.zone}_basic-auth-only", "/[^a-zA-Z_]/", "_"), "/_+/", "_"), "/^_+|_+$/", "")
  content     = file("${path.module}/cf-workers/auth-only-worker.js")
  bindings    = local.auth_bindings
}

resource "cloudflare_workers_script" "noindex_only_worker_script" {
  account_id  = local.account_id
  script_name = replace(replace(replace("${var.zone}_noindex-only", "/[^a-zA-Z_]/", "_"), "/_+/", "_"), "/^_+|_+$/", "")
  content     = file("${path.module}/cf-workers/noindex-only-worker.js")
}

# Routes stay keyed by list index, as in v2.0.0, so their state upgrades in place. An entry's key
# replaces its index, so a caller removing an earlier entry keeps each later route's key, and the
# plan destroys only the removed entry's route instead of rewriting every route after it.
resource "cloudflare_workers_route" "http_basic_auth_catch_all_route" {
  zone_id = data.cloudflare_zone.zone.id

  for_each = {
    for index, subdomain_definition in var.protected_subdomains : coalesce(subdomain_definition.key, tostring(index)) => subdomain_definition
  }

  pattern = "${each.value.name}.${var.zone}/*"

  script = lookup({
    "true:true"  = cloudflare_workers_script.auth_noindex_worker_script.script_name
    "true:false" = cloudflare_workers_script.auth_only_worker_script.script_name
    "false:true" = cloudflare_workers_script.noindex_only_worker_script.script_name
  }, "${each.value.auth}:${each.value.noindex}")
}
