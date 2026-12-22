# Tests both modes: applications a tunnel serves, whose every ingress requires the Access token
# of its own application, behind a catch-all and a proxied CNAME, with a sensitive token; and
# applications without a service, which create the Access application and policy only. The
# tunnel runs use command = apply against the mock, since an application's AUD and the tunnel's
# id are unknown at plan time. Needs OpenTofu 1.8+ for mock_provider.

mock_provider "cloudflare" {
  mock_data "cloudflare_zero_trust_tunnel_cloudflared_token" {
    defaults = {
      token = "mock-tunnel-token"
    }
  }
}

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
    condition     = issensitive(output.tunnel_token) && nonsensitive(output.tunnel_token) == "mock-tunnel-token"
    error_message = "The tunnel token output must be the token data source's, marked sensitive."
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
      length(data.cloudflare_zero_trust_tunnel_cloudflared_token.tunnel) == 0 &&
      length(cloudflare_dns_record.tunnel) == 0 &&
      length(cloudflare_notification_policy.tunnel_health) == 0
    )
    error_message = "Without a service the module must create no tunnel, configuration, token, record or notification."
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

run "the_email_inputs_are_sensitive" {
  command = plan

  variables {
    tunnel_name                = "test-sensitive"
    tunnel_health_notification = true
    notification_emails        = ["ops@example.com"]
    applications = {
      grafana = { hostname = "grafana.example.com", service = "http://grafana:3000" }
    }
  }

  assert {
    condition     = issensitive(var.allowed_emails) && issensitive(var.notification_emails)
    error_message = "allowed_emails and notification_emails must be marked sensitive."
  }
}
