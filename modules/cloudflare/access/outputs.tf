output "applications" {
  description = "Each application's hostname and Access audience (AUD) tag, by key. An origin without a tunnel validates the Cf-Access-Jwt-Assertion header against its AUD."
  value = {
    for key, app in cloudflare_zero_trust_access_application.application : key => {
      hostname = var.applications[key].hostname
      aud      = app.aud
    }
  }
}

output "team_domain" {
  description = "Zero Trust team domain, <team_name>.cloudflareaccess.com; its /cdn-cgi/access/certs holds the keys that sign the Access tokens"
  value       = "${var.team_name}.cloudflareaccess.com"
}

output "identity_provider_id" {
  description = "Id of the one-time PIN identity provider the applications log in with, to pass to another call of this module in the same account"
  value       = local.identity_provider_id
}

output "tunnel_id" {
  description = "Id of the tunnel, or null without an application with a service"
  value       = one(cloudflare_zero_trust_tunnel_cloudflared.tunnel[*].id)
}

# cloudflared's tunnel token, built as cloudflared encodes it (connection.TunnelToken): base64 of
# the JSON {"a": account id, "t": tunnel id, "s": the secret in base64}, the same token the tunnel
# token endpoint returns, without the Cloudflare Tunnel Write permission that endpoint needs.
output "tunnel_token" {
  description = "Token cloudflared runs the tunnel with (TUNNEL_TOKEN), or null without an application with a service"
  value = local.create_tunnel ? base64encode(jsonencode({
    a = var.account_id
    t = cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id
    s = random_bytes.tunnel_secret[0].base64
  })) : null
  sensitive = true
}
