# Tests that the API token is optional, as in the other Cloudflare modules. Needs OpenTofu 1.8+
# for mock_provider.

mock_provider "cloudflare" {}

variables {
  name           = "test"
  account_id     = "0123456789abcdef0123456789abcdef"
  team_name      = "example-team"
  allowed_emails = ["ops@example.com"]
  applications = {
    admin = { hostname = "admin.example.com" }
  }
}

run "token_omitted_reads_the_environment" {
  command = plan

  assert {
    condition     = var.token == null
    error_message = "token must default to null so the provider reads CLOUDFLARE_API_TOKEN."
  }

  assert {
    condition     = cloudflare_zero_trust_access_application.application["admin"].account_id == "0123456789abcdef0123456789abcdef"
    error_message = "The application must still be planned in the given account."
  }
}

run "token_passed_still_plans" {
  command = plan

  variables {
    token = "test-token"
  }

  assert {
    condition     = cloudflare_zero_trust_access_application.application["admin"].domain == "admin.example.com"
    error_message = "A root that passes token must keep planning as before."
  }
}
