# Tests that the inputs reject what the module cannot serve safely: no allowed email or a
# malformed one, an application with a service but no tunnel name or zone, a service that is not
# an HTTP origin or has a path, a public path that is not a path or sits on a tunnel application,
# a malformed hostname, duplicate hostnames, a malformed session duration, team
# name or account id, and a tunnel health notification without a tunnel or recipients. Needs
# OpenTofu 1.8+ for mock_provider.

mock_provider "cloudflare" {}

variables {
  name           = "test"
  account_id     = "0123456789abcdef0123456789abcdef"
  zone_id        = "fedcba9876543210fedcba9876543210"
  team_name      = "example-team"
  allowed_emails = ["ops@example.com"]
  tunnel_name    = "test"
  applications = {
    grafana = { hostname = "grafana.example.com", service = "http://grafana:3000" }
  }
}

run "valid_inputs_plan" {
  command = plan

  assert {
    condition     = length(cloudflare_zero_trust_tunnel_cloudflared.tunnel) == 1
    error_message = "The shared inputs must plan, so each rejection below is the input it changes."
  }
}

run "no_allowed_email_is_rejected" {
  command = plan

  variables {
    allowed_emails = []
  }

  expect_failures = [var.allowed_emails]
}

run "a_malformed_allowed_email_is_rejected" {
  command = plan

  variables {
    allowed_emails = ["ops.example.com"]
  }

  expect_failures = [var.allowed_emails]
}

run "a_service_without_a_tunnel_name_is_rejected" {
  command = plan

  variables {
    tunnel_name = null
  }

  expect_failures = [var.tunnel_name]
}

run "a_service_without_a_zone_is_rejected" {
  command = plan

  variables {
    zone_id = null
  }

  expect_failures = [var.zone_id]
}

run "applications_without_a_service_need_no_tunnel_name_or_zone" {
  command = plan

  variables {
    tunnel_name = null
    zone_id     = null
    applications = {
      backoffice = { hostname = "backoffice.example.com" }
    }
  }

  assert {
    condition     = length(cloudflare_zero_trust_access_application.application) == 1
    error_message = "A call without a service must plan without tunnel_name and zone_id."
  }
}

run "a_tcp_service_is_rejected" {
  command = plan

  variables {
    applications = {
      ssh = { hostname = "ssh.example.com", service = "ssh://localhost:22" }
    }
  }

  expect_failures = [var.applications]
}

run "a_service_with_a_path_is_rejected" {
  command = plan

  variables {
    applications = {
      grafana = { hostname = "grafana.example.com", service = "http://grafana:3000/" }
    }
  }

  expect_failures = [var.applications]
}

run "a_public_path_without_a_leading_slash_is_rejected" {
  command = plan

  variables {
    applications = {
      backoffice = { hostname = "backoffice.example.com", public_paths = [".well-known/acme-challenge/*"] }
    }
  }

  expect_failures = [var.applications]
}

run "a_public_path_on_a_tunnel_application_is_rejected" {
  command = plan

  variables {
    applications = {
      grafana = { hostname = "grafana.example.com", service = "http://grafana:3000", public_paths = ["/.well-known/acme-challenge/*"] }
    }
  }

  expect_failures = [var.applications]
}

run "an_upper_case_hostname_is_rejected" {
  command = plan

  variables {
    applications = {
      grafana = { hostname = "Grafana.example.com", service = "http://grafana:3000" }
    }
  }

  expect_failures = [var.applications]
}

run "a_duplicate_hostname_is_rejected" {
  command = plan

  variables {
    applications = {
      grafana = { hostname = "grafana.example.com", service = "http://grafana:3000" }
      again   = { hostname = "grafana.example.com" }
    }
  }

  expect_failures = [var.applications]
}

run "a_malformed_session_duration_is_rejected" {
  command = plan

  variables {
    applications = {
      grafana = { hostname = "grafana.example.com", service = "http://grafana:3000", session_duration = "1 day" }
    }
  }

  expect_failures = [var.applications]
}

run "no_application_is_rejected" {
  command = plan

  variables {
    applications = {}
  }

  expect_failures = [var.applications]
}

run "a_team_domain_as_team_name_is_rejected" {
  command = plan

  variables {
    team_name = "example-team.cloudflareaccess.com"
  }

  expect_failures = [var.team_name]
}

run "a_malformed_account_id_is_rejected" {
  command = plan

  variables {
    account_id = "example"
  }

  expect_failures = [var.account_id]
}

run "a_notification_without_a_tunnel_is_rejected" {
  command = plan

  variables {
    tunnel_health_notification = true
    notification_emails        = ["ops@example.com"]
    applications = {
      backoffice = { hostname = "backoffice.example.com" }
    }
  }

  expect_failures = [var.tunnel_health_notification]
}

run "a_notification_without_recipients_is_rejected" {
  command = plan

  variables {
    tunnel_health_notification = true
  }

  expect_failures = [var.notification_emails]
}
