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

output "tunnel_token" {
  description = "Token cloudflared runs the tunnel with (TUNNEL_TOKEN), or null without an application with a service"
  value       = one(data.cloudflare_zero_trust_tunnel_cloudflared_token.tunnel[*].token)
  sensitive   = true
}
