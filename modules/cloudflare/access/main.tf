provider "cloudflare" {
  api_token = var.token
}

locals {
  # The applications a tunnel serves; any of them makes the module create the tunnel.
  tunnel_applications = { for key, app in var.applications : key => app if app.service != null }
  create_tunnel       = length(local.tunnel_applications) > 0

  # The tunnel applications whose hostname the module points at the tunnel; dns_record false
  # keeps the hostname's old record serving while cloudflared starts.
  tunnel_records = { for key, app in local.tunnel_applications : key => app if app.dns_record }

  identity_provider_id = coalesce(
    var.identity_provider_id, one(cloudflare_zero_trust_access_identity_provider.one_time_pin[*].id)
  )
}

# One-time PIN: Access emails a code to the address the user types, and the policy lets the
# allowed addresses in. New Zero Trust organisations no longer get it by default, so the module
# creates it unless the caller passes the account's existing one.
resource "cloudflare_zero_trust_access_identity_provider" "one_time_pin" {
  count = var.identity_provider_id == null ? 1 : 0

  account_id = var.account_id
  name       = "One-time PIN"
  type       = "onetimepin"
  config     = {}
}

# One reusable allow policy for every application: the listed emails, nobody else.
resource "cloudflare_zero_trust_access_policy" "allowed_emails" {
  account_id = var.account_id
  name       = "${var.name} allowed emails"
  decision   = "allow"
  include    = [for email in var.allowed_emails : { email = { email = email } }]
}

# A self-hosted application per hostname, which only the one-time PIN can log in to, so users
# land on its email prompt without choosing an identity provider. destinations is set even
# without public paths: it is computed when omitted, so dropping the last public path would
# otherwise keep its override.
resource "cloudflare_zero_trust_access_application" "application" {
  for_each = var.applications

  account_id = var.account_id
  name       = "${var.name} ${each.key}"
  type       = "self_hosted"
  domain     = each.value.hostname
  destinations = [
    {
      type = "public"
      uri  = each.value.hostname
      # Each public path skips Access, so an origin without a tunnel can answer it unauthenticated
      # (an ACME HTTP-01 challenge).
      overrides = length(each.value.public_paths) == 0 ? null : [
        for path in each.value.public_paths : { behavior = "public", path_pattern = path }
      ]
    },
  ]
  session_duration          = each.value.session_duration
  allowed_idps              = [local.identity_provider_id]
  auto_redirect_to_identity = true

  policies = [
    {
      id         = cloudflare_zero_trust_access_policy.allowed_emails.id
      precedence = 1
    },
  ]
}

# The tunnel's secret, generated here rather than by Cloudflare: reading a Cloudflare-generated
# secret back (the tunnel token endpoint) needs Cloudflare Tunnel Write, which a read-only plan
# token lacks, so the module builds the token from this secret instead (output tunnel_token).
resource "random_bytes" "tunnel_secret" {
  count = local.create_tunnel ? 1 : 0

  length = 32 # the minimum the tunnel API accepts
}

# A remotely managed tunnel: its configuration lives at Cloudflare, and cloudflared runs with the
# token alone.
resource "cloudflare_zero_trust_tunnel_cloudflared" "tunnel" {
  count = local.create_tunnel ? 1 : 0

  account_id    = var.account_id
  name          = var.tunnel_name
  config_src    = "cloudflare"
  tunnel_secret = random_bytes.tunnel_secret[0].base64
}

# One ingress rule per tunnel application. origin_request.access is Protect with Access:
# cloudflared refuses every request whose Cf-Access-Jwt-Assertion is not a valid token for that
# application's audience, so the origin is reached through Access only, whatever DNS says. The
# last rule, without a hostname, is the catch-all cloudflared requires.
resource "cloudflare_zero_trust_tunnel_cloudflared_config" "tunnel" {
  count = local.create_tunnel ? 1 : 0

  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id

  config = {
    ingress = concat(
      [
        for key, app in local.tunnel_applications : {
          hostname = app.hostname
          service  = app.service
          origin_request = {
            access = {
              required  = true
              team_name = var.team_name
              aud_tag   = [cloudflare_zero_trust_access_application.application[key].aud]
            }
          }
        }
      ],
      [{ service = "http_status:404" }],
    )
  }
}

# Each tunnel application's hostname, proxied: Access sits on Cloudflare's proxy, and the
# tunnel's address answers only through it. Keyed by application key, so a root moves its old
# record here with a moved block (README, cloudflare/access).
resource "cloudflare_dns_record" "tunnel" {
  for_each = local.tunnel_records

  zone_id = var.zone_id
  name    = each.value.hostname
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id}.cfargotunnel.com"
  ttl     = 1 # automatic, the TTL every proxied record has
  proxied = true
}

# Emails notification_emails on each health status change of this tunnel (healthy, degraded,
# down, inactive).
resource "cloudflare_notification_policy" "tunnel_health" {
  count = local.create_tunnel && var.tunnel_health_notification ? 1 : 0

  account_id  = var.account_id
  name        = "${var.name} tunnel health"
  description = "Health status changes of the ${var.tunnel_name} tunnel"
  alert_type  = "tunnel_health_event"

  filters = {
    tunnel_id = [cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id]
  }

  mechanisms = {
    email = [for email in var.notification_emails : { id = email }]
  }
}
