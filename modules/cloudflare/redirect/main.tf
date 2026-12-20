provider "cloudflare" {
  api_token = var.token
}

data "cloudflare_zone" "zone" {
  filter = {
    name = var.zone
  }
}

locals {
  # The fully qualified host each rule matches, which is also the name Cloudflare stores for
  # its placeholder record.
  hosts = { for key, rule in var.rules : key => rule.source_host == "@" ? var.zone : "${rule.source_host}.${var.zone}" }
}

# Provider v5 upgrades the v4 ruleset state in place. The rules keep v2.0.0's order (by map
# key), refs and expressions.
resource "cloudflare_ruleset" "redirects" {
  zone_id     = data.cloudflare_zone.zone.id
  name        = "${var.name}-redirects"
  description = "Single Redirects for ${var.zone}"
  kind        = "zone"
  phase       = "http_request_dynamic_redirect"

  rules = [
    for key, rule in var.rules : {
      ref         = key
      action      = "redirect"
      description = "Redirect ${local.hosts[key]} -> ${rule.target_url}"
      expression  = format("(http.host eq %q)", local.hosts[key])

      action_parameters = {
        from_value = {
          status_code           = rule.status_code
          preserve_query_string = rule.preserve_query

          target_url = {
            expression = rule.preserve_path ? format("concat(%q, http.request.uri.path)", rule.target_url) : format("%q", rule.target_url)
          }
        }
      }
    }
  ]
}

# Proxied placeholder origins for redirect-only hosts. A Dynamic Redirect rule only
# fires for traffic Cloudflare actually proxies, so a host with no real backend still
# needs a proxied DNS record. For each rule with placeholder_dns = true we create a
# proxied A record at 192.0.2.1 (RFC 5737 TEST-NET): unroutable, never contacted, but
# enough to route the request through the edge where the redirect short-circuits it.
# Leave placeholder_dns = false (default) for hosts that already resolve to a real origin.
# The name is the fully qualified host v4 state holds, so provider v5 renames nothing.
resource "cloudflare_dns_record" "redirect_placeholders" {
  for_each = { for k, v in var.rules : k => v if v.placeholder_dns }

  zone_id = data.cloudflare_zone.zone.id
  name    = local.hosts[each.key]
  type    = "A"
  content = "192.0.2.1"
  proxied = true
  ttl     = 1
  comment = "Placeholder origin for redirect rule '${each.key}' (no real backend)"
}

# Provider v5 renamed cloudflare_record and moves its state; kept for every v2.0.0 user.
moved {
  from = cloudflare_record.redirect_placeholders
  to   = cloudflare_dns_record.redirect_placeholders
}
