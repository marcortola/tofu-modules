# Tests that the inputs reject what the zone cannot run: more custom rules than the Free plan's
# 5, a country that is not a two-letter upper-case code, and a request rule's hostname outside
# the module's hostnames. Needs OpenTofu 1.8+ for mock_provider.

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

run "five_custom_rules_are_accepted" {
  command = plan

  variables {
    allowed_countries = ["ES"]
    request_rules = {
      one   = { blocked_paths = ["/one"] }
      two   = { blocked_paths = ["/two"] }
      three = { blocked_paths = ["/three"] }
    }
  }

  assert {
    condition     = length(cloudflare_ruleset.custom[0].rules) == 5
    error_message = "Five custom rules, the Free plan's limit, must be accepted."
  }
}

run "a_sixth_custom_rule_is_rejected" {
  command = plan

  variables {
    allowed_countries = ["ES"]
    request_rules = {
      one   = { blocked_paths = ["/one"] }
      two   = { blocked_paths = ["/two"] }
      three = { blocked_paths = ["/three"] }
      four  = { blocked_paths = ["/four"] }
    }
  }

  expect_failures = [var.request_rules]
}

run "a_lower_case_country_is_rejected" {
  command = plan

  variables {
    allowed_countries = ["es"]
  }

  expect_failures = [var.allowed_countries]
}

run "a_three_letter_country_is_rejected" {
  command = plan

  variables {
    allowed_countries = ["ESP"]
  }

  expect_failures = [var.allowed_countries]
}

run "a_request_rule_hostname_outside_the_scope_is_rejected" {
  command = plan

  variables {
    hostnames = ["app.example.com"]
    request_rules = {
      api = { allowed_methods = ["GET"], hostnames = ["api.example.com"] }
    }
  }

  expect_failures = [var.request_rules]
}
