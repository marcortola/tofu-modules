# Tests both modes: applications a tunnel serves, whose every ingress requires the Access token
# of its own application, behind a catch-all and, unless dns_record is false, a proxied CNAME,
# with a sensitive token built from a local secret; and applications without a service, which
# create the Access application and policy only, with their public paths. The tunnel runs use
# command = apply against the mock, since an application's AUD and the tunnel's id are unknown at
# plan time; random_bytes runs on the real random provider, which needs no credentials. Needs
# OpenTofu 1.8+ for mock_provider.

mock_provider "cloudflare" {}

variables {
  name           = "test"
  account_id     = "0123456789abcdef0123456789abcdef"
  zone_id        = "fedcba9876543210fedcba9876543210"
  team_name      = "example-team"
  allowed_emails = ["ops@example.com", "dev@example.com"]
}

run "tunnel_ingress_requires_each_applications_access_token" {
  command = apply

  variables {
    tunnel_name = "test-monitoring"
    applications = {
      grafana  = { hostname = "grafana.example.com", service = "http://grafana:3000", session_duration = "12h" }
      rabbitmq = { hostname = "rabbitmq.example.com", service = "http://10.0.0.3:55672" }
    }
  }

  assert {
    condition     = cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].config_src == "cloudflare" && cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].name == "test-monitoring"
    error_message = "The tunnel must be remotely managed and carry tunnel_name."
  }

  assert {
    condition = (
      random_bytes.tunnel_secret[0].length == 32 &&
      nonsensitive(cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].tunnel_secret) == nonsensitive(random_bytes.tunnel_secret[0].base64)
    )
    error_message = "The tunnel's secret must be the module's 32 random bytes in base64, so the module can build the token without reading it back."
  }

  # The mock gives every application the same AUD, so this compares each ingress with the
  # application of its hostname rather than with distinct literals.
  assert {
    condition = [
      for rule in slice(cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress, 0, 2) :
      [rule.hostname, rule.service, rule.origin_request.access.required, rule.origin_request.access.team_name]
      ] == [
      ["grafana.example.com", "http://grafana:3000", true, "example-team"],
      ["rabbitmq.example.com", "http://10.0.0.3:55672", true, "example-team"],
    ]
    error_message = "Each application with a service needs an ingress that requires the Access token, on the team."
  }

  assert {
    condition = alltrue([
      for rule in slice(cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress, 0, 2) :
      rule.origin_request.access.aud_tag == tolist([
        one([for app in values(cloudflare_zero_trust_access_application.application) : app.aud if app.domain == rule.hostname])
      ])
    ])
    error_message = "Each ingress must accept only the AUD of its hostname's Access application."
  }

  assert {
    condition = (
      length(cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress) == 3 &&
      cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress[2].hostname == null &&
      cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress[2].service == "http_status:404"
    )
    error_message = "The last ingress rule must be the catch-all http_status:404, with no hostname."
  }

  assert {
    condition = alltrue([
      for record in values(cloudflare_dns_record.tunnel) :
      record.proxied && record.type == "CNAME" && record.zone_id == "fedcba9876543210fedcba9876543210" &&
      record.content == "${cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id}.cfargotunnel.com"
    ]) && sort([for record in values(cloudflare_dns_record.tunnel) : record.name]) == tolist(["grafana.example.com", "rabbitmq.example.com"])
    error_message = "Each tunnel application needs a proxied CNAME to the tunnel, and no record may be unproxied."
  }

  assert {
    condition = alltrue([
      for app in values(cloudflare_zero_trust_access_application.application) :
      app.type == "self_hosted" && app.auto_redirect_to_identity &&
      app.allowed_idps == toset([cloudflare_zero_trust_access_identity_provider.one_time_pin[0].id]) &&
      app.policies[0].id == cloudflare_zero_trust_access_policy.allowed_emails.id
    ])
    error_message = "Each application must be self-hosted, log in with the one-time PIN only and carry the allow policy."
  }

  assert {
    condition = (
      cloudflare_zero_trust_access_application.application["grafana"].session_duration == "12h" &&
      cloudflare_zero_trust_access_application.application["rabbitmq"].session_duration == "24h"
    )
    error_message = "session_duration must reach each application, 24h by default."
  }

  assert {
    condition     = cloudflare_zero_trust_access_identity_provider.one_time_pin[0].type == "onetimepin"
    error_message = "The module must create the one-time PIN identity provider when none is passed."
  }

  assert {
    condition = (
      cloudflare_zero_trust_access_policy.allowed_emails.decision == "allow" &&
      nonsensitive(toset([for rule in cloudflare_zero_trust_access_policy.allowed_emails.include : rule.email.email])) == toset(["ops@example.com", "dev@example.com"])
    )
    error_message = "The policy must allow the listed emails and nobody else."
  }

  assert {
    condition     = issensitive(cloudflare_zero_trust_access_policy.allowed_emails.include)
    error_message = "The policy's emails must stay sensitive in the plan and the state."
  }

  # cloudflared decodes the token as base64 JSON with the account tag a, the tunnel id t and the
  # secret s, itself base64 (connection.TunnelToken).
  assert {
    condition = issensitive(output.tunnel_token) && jsondecode(base64decode(nonsensitive(output.tunnel_token))) == {
      a = "0123456789abcdef0123456789abcdef"
      t = cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id
      s = nonsensitive(random_bytes.tunnel_secret[0].base64)
    }
    error_message = "The tunnel token output must be cloudflared's token for this account, tunnel and secret, marked sensitive."
  }

  assert {
    condition = alltrue([
      for app in values(cloudflare_zero_trust_access_application.application) :
      length(app.destinations) == 1 && app.destinations[0].type == "public" && app.destinations[0].uri == app.domain && app.destinations[0].overrides == null
    ])
    error_message = "Each application must protect its hostname as its one public destination, with no public path by default."
  }

  assert {
    condition     = output.tunnel_id == cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id && output.team_domain == "example-team.cloudflareaccess.com"
    error_message = "The outputs must expose the tunnel id and the team domain."
  }

  assert {
    condition     = output.applications["grafana"].hostname == "grafana.example.com" && output.applications["grafana"].aud == cloudflare_zero_trust_access_application.application["grafana"].aud
    error_message = "The applications output must expose each application's hostname and AUD."
  }

  assert {
    condition     = length(cloudflare_notification_policy.tunnel_health) == 0
    error_message = "The tunnel health notification must be off by default."
  }
}

run "tunnel_health_notification_watches_the_tunnel" {
  command = apply

  variables {
    tunnel_name                = "test-staging"
    tunnel_health_notification = true
    notification_emails        = ["ops@example.com"]
    applications = {
      rabbitmq = { hostname = "rabbitmq-staging.example.com", service = "http://10.1.0.2:55672" }
    }
  }

  assert {
    condition = (
      cloudflare_notification_policy.tunnel_health[0].alert_type == "tunnel_health_event" &&
      cloudflare_notification_policy.tunnel_health[0].filters.tunnel_id == tolist([cloudflare_zero_trust_tunnel_cloudflared.tunnel[0].id]) &&
      nonsensitive([for mechanism in cloudflare_notification_policy.tunnel_health[0].mechanisms.email : mechanism.id]) == ["ops@example.com"]
    )
    error_message = "The notification must email notification_emails on this tunnel's health events."
  }

  assert {
    condition     = issensitive(cloudflare_notification_policy.tunnel_health[0].mechanisms.email)
    error_message = "The notification's emails must stay sensitive in the plan and the state."
  }
}

run "applications_without_a_service_create_no_tunnel" {
  command = plan

  variables {
    zone_id = null
    applications = {
      backoffice = { hostname = "backoffice.example.com" }
    }
  }

  assert {
    condition = (
      length(cloudflare_zero_trust_tunnel_cloudflared.tunnel) == 0 &&
      length(cloudflare_zero_trust_tunnel_cloudflared_config.tunnel) == 0 &&
      length(random_bytes.tunnel_secret) == 0 &&
      length(cloudflare_dns_record.tunnel) == 0 &&
      length(cloudflare_notification_policy.tunnel_health) == 0
    )
    error_message = "Without a service the module must create no tunnel, secret, configuration, record or notification."
  }

  assert {
    condition     = cloudflare_zero_trust_access_application.application["backoffice"].domain == "backoffice.example.com" && cloudflare_zero_trust_access_policy.allowed_emails.decision == "allow"
    error_message = "Without a service the module must still create the Access application and its policy."
  }

  assert {
    condition     = output.tunnel_id == null && output.tunnel_token == null && output.team_domain == "example-team.cloudflareaccess.com"
    error_message = "Without a tunnel its outputs must be null, and the team domain still set."
  }
}

run "applications_with_and_without_a_service_share_one_tunnel" {
  command = apply

  variables {
    tunnel_name = "test-mixed"
    applications = {
      backoffice = { hostname = "backoffice.example.com" }
      grafana    = { hostname = "grafana.example.com", service = "http://grafana:3000" }
    }
  }

  assert {
    condition = (
      length(cloudflare_dns_record.tunnel) == 1 && contains(keys(cloudflare_dns_record.tunnel), "grafana") &&
      length(cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress) == 2 &&
      cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress[0].hostname == "grafana.example.com" &&
      length(cloudflare_zero_trust_access_application.application) == 2
    )
    error_message = "Only the application with a service may get an ingress and a record; both get an Access application."
  }
}

run "an_existing_identity_provider_is_reused" {
  command = plan

  variables {
    identity_provider_id = "01234567-89ab-cdef-0123-456789abcdef"
    applications = {
      backoffice = { hostname = "backoffice.example.com" }
    }
  }

  assert {
    condition = (
      length(cloudflare_zero_trust_access_identity_provider.one_time_pin) == 0 &&
      cloudflare_zero_trust_access_application.application["backoffice"].allowed_idps == toset(["01234567-89ab-cdef-0123-456789abcdef"]) &&
      output.identity_provider_id == "01234567-89ab-cdef-0123-456789abcdef"
    )
    error_message = "A passed identity_provider_id must be the applications' only identity provider, and the module must create none."
  }
}

run "dns_record_false_creates_the_ingress_without_the_record" {
  command = apply

  variables {
    zone_id     = null
    tunnel_name = "test-staged"
    applications = {
      grafana  = { hostname = "grafana.example.com", service = "http://grafana:3000", dns_record = false }
      rabbitmq = { hostname = "rabbitmq.example.com", service = "http://10.0.0.3:55672", dns_record = false }
    }
  }

  assert {
    condition = (
      length(cloudflare_dns_record.tunnel) == 0 &&
      [for rule in cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress : rule.service] == ["http://grafana:3000", "http://10.0.0.3:55672", "http_status:404"]
    )
    error_message = "dns_record false must create each ingress and the token but no record, so the old records keep serving while cloudflared starts."
  }

  assert {
    condition     = nonsensitive(output.tunnel_token) != null
    error_message = "dns_record false must still output the token, so cloudflared starts before the cutover."
  }
}

run "dns_record_true_points_each_hostname_at_the_tunnel" {
  command = apply

  variables {
    tunnel_name = "test-staged"
    applications = {
      grafana  = { hostname = "grafana.example.com", service = "http://grafana:3000", dns_record = true }
      rabbitmq = { hostname = "rabbitmq.example.com", service = "http://10.0.0.3:55672", dns_record = false }
    }
  }

  assert {
    condition = (
      keys(cloudflare_dns_record.tunnel) == ["grafana"] &&
      cloudflare_dns_record.tunnel["grafana"].name == "grafana.example.com" && cloudflare_dns_record.tunnel["grafana"].proxied &&
      length(cloudflare_zero_trust_tunnel_cloudflared_config.tunnel[0].config.ingress) == 3
    )
    error_message = "Only the applications with dns_record true may get a record, keyed by application key; every tunnel application keeps its ingress."
  }
}

run "public_paths_skip_access_on_an_application_without_a_service" {
  command = plan

  variables {
    zone_id = null
    applications = {
      backoffice = { hostname = "backoffice.example.com", public_paths = ["/.well-known/acme-challenge/*"] }
      admin      = { hostname = "admin.example.com" }
    }
  }

  assert {
    condition = (
      cloudflare_zero_trust_access_application.application["backoffice"].destinations[0].uri == "backoffice.example.com" &&
      [for override in cloudflare_zero_trust_access_application.application["backoffice"].destinations[0].overrides : [override.behavior, override.path_pattern]] == [["public", "/.well-known/acme-challenge/*"]] &&
      cloudflare_zero_trust_access_application.application["admin"].destinations[0].overrides == null
    )
    error_message = "Each public path must become a public override on its own application's destination, and an application without one must have none."
  }
}
