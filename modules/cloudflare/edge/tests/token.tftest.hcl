# Tests that the API token is optional, as in the other Cloudflare modules. Needs OpenTofu 1.8+
# for mock_provider.

mock_provider "cloudflare" {
  mock_data "cloudflare_zone" {
    defaults = {
      id   = "0123456789abcdef0123456789abcdef"
      name = "example.com"
    }
  }
}

variables {
  name = "test"
  zone = "example.com"
}

run "token_omitted_reads_the_environment" {
  command = plan

  assert {
    condition     = var.token == null
    error_message = "token must default to null so the provider reads CLOUDFLARE_API_TOKEN."
  }

  assert {
    condition     = cloudflare_ruleset.managed.zone_id == "0123456789abcdef0123456789abcdef"
    error_message = "The rulesets must still be planned on the looked-up zone."
  }
}

run "token_passed_still_plans" {
  command = plan

  variables {
    token = "test-token"
  }

  assert {
    condition     = cloudflare_ruleset.managed.name == "test firewall managed"
    error_message = "A root that passes token must keep planning as before."
  }
}
