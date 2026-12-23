# Tests that the inputs reject what the zone cannot run: more caller custom rules than the 4 that,
# with the ACME skip rule, fill the Free plan's 5, the block rule counted, a country that is not a
# two-letter upper-case code, a country both allowed and blocked, a request rule's or a country
# rule's hostname outside the module's hostnames, an empty country rule scope or one without its
# country list, a malformed country-exempt path or one without a country rule, a malformed request
# rule (path, key, condition or method), a malformed managed ruleset id, AI bots setting or module
# hostname. Needs OpenTofu 1.8+ for mock_provider.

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

run "four_caller_custom_rules_are_accepted" {
  command = plan

  variables {
    allowed_countries   = ["ES"]
    block_verified_bots = true
    request_rules = {
      one = { blocked_paths = ["/one"] }
      two = { blocked_paths = ["/two"] }
    }
  }

  assert {
    condition     = length(cloudflare_ruleset.custom.rules) == 5
    error_message = "Four caller custom rules, which with the ACME skip rule fill the Free plan's 5, must be accepted."
  }
}

run "a_fifth_caller_custom_rule_is_rejected" {
  command = plan

  variables {
    allowed_countries   = ["ES"]
    block_verified_bots = true
    request_rules = {
      one   = { blocked_paths = ["/one"] }
      two   = { blocked_paths = ["/two"] }
      three = { blocked_paths = ["/three"] }
    }
  }

  expect_failures = [var.request_rules]
}

run "four_caller_custom_rules_with_both_country_rules_are_accepted" {
  command = plan

  variables {
    allowed_countries   = ["ES"]
    blocked_countries   = ["CN"]
    block_verified_bots = true
    request_rules = {
      one = { blocked_paths = ["/one"] }
    }
  }

  assert {
    condition     = length(cloudflare_ruleset.custom.rules) == 5
    error_message = "The allow rule, the block rule, the bot rule and one request rule, which with the ACME skip rule fill the Free plan's 5, must be accepted."
  }
}

run "a_block_rule_as_the_fifth_caller_custom_rule_is_rejected" {
  command = plan

  variables {
    allowed_countries   = ["ES"]
    blocked_countries   = ["CN"]
    block_verified_bots = true
    request_rules = {
      one = { blocked_paths = ["/one"] }
      two = { blocked_paths = ["/two"] }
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

run "a_lower_case_blocked_country_is_rejected" {
  command = plan

  variables {
    blocked_countries = ["cn"]
  }

  expect_failures = [var.blocked_countries]
}

run "a_country_both_allowed_and_blocked_is_rejected" {
  command = plan

  variables {
    allowed_countries = ["ES", "DE"]
    blocked_countries = ["CN", "DE"]
  }

  expect_failures = [var.blocked_countries]
}

run "an_allowed_countries_hostname_outside_the_scope_is_rejected" {
  command = plan

  variables {
    hostnames                   = ["app.example.com"]
    allowed_countries           = ["ES"]
    allowed_countries_hostnames = ["admin.example.com"]
  }

  expect_failures = [var.allowed_countries_hostnames]
}

run "a_blocked_countries_hostname_outside_the_scope_is_rejected" {
  command = plan

  variables {
    hostnames                   = ["app.example.com"]
    blocked_countries           = ["CN"]
    blocked_countries_hostnames = ["manager.example.com"]
  }

  expect_failures = [var.blocked_countries_hostnames]
}

run "an_empty_blocked_countries_scope_is_rejected" {
  command = plan

  variables {
    blocked_countries           = ["CN"]
    blocked_countries_hostnames = []
  }

  expect_failures = [var.blocked_countries_hostnames]
}

run "an_empty_allowed_countries_scope_is_rejected" {
  command = plan

  variables {
    allowed_countries           = ["ES"]
    allowed_countries_hostnames = []
  }

  expect_failures = [var.allowed_countries_hostnames]
}

run "an_allowed_countries_scope_without_its_countries_is_rejected" {
  command = plan

  variables {
    blocked_countries           = ["CN"]
    allowed_countries_hostnames = ["app.example.com"]
  }

  expect_failures = [var.allowed_countries_hostnames]
}

run "a_blocked_countries_scope_without_its_countries_is_rejected" {
  command = plan

  variables {
    allowed_countries           = ["ES"]
    blocked_countries_hostnames = ["app.example.com"]
  }

  expect_failures = [var.blocked_countries_hostnames]
}

run "a_country_exempt_path_without_a_leading_slash_is_rejected" {
  command = plan

  variables {
    allowed_countries    = ["ES"]
    country_exempt_paths = ["health"]
  }

  expect_failures = [var.country_exempt_paths]
}

run "the_root_as_a_country_exempt_path_is_rejected" {
  command = plan

  variables {
    allowed_countries    = ["ES"]
    country_exempt_paths = ["/"]
  }

  expect_failures = [var.country_exempt_paths]
}

run "a_country_exempt_path_with_a_character_the_rule_string_escapes_is_rejected" {
  command = plan

  variables {
    allowed_countries    = ["ES"]
    country_exempt_paths = ["/health?a&b"]
  }

  expect_failures = [var.country_exempt_paths]
}

run "a_country_exempt_path_without_a_country_rule_is_rejected" {
  command = plan

  variables {
    country_exempt_paths = ["/health"]
  }

  expect_failures = [var.country_exempt_paths]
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

run "a_path_not_lower_case_is_rejected" {
  command = plan

  variables {
    request_rules = {
      admin = { blocked_path_prefixes = ["/Admin/"] }
    }
  }

  expect_failures = [var.request_rules]
}

run "a_path_without_a_leading_slash_is_rejected" {
  command = plan

  variables {
    request_rules = {
      metrics = { blocked_paths = ["metrics"] }
    }
  }

  expect_failures = [var.request_rules]
}

run "a_path_with_a_character_the_rule_string_escapes_is_rejected" {
  command = plan

  variables {
    request_rules = {
      search = { blocked_paths = ["/search&q"] }
    }
  }

  expect_failures = [var.request_rules]
}

run "a_request_rule_key_that_is_not_a_ref_is_rejected" {
  command = plan

  variables {
    request_rules = {
      "Admin-Paths" = { blocked_path_prefixes = ["/admin/"] }
    }
  }

  expect_failures = [var.request_rules]
}

run "a_request_rule_without_a_condition_is_rejected" {
  command = plan

  variables {
    request_rules = {
      empty = {}
    }
  }

  expect_failures = [var.request_rules]
}

run "a_lower_case_method_is_rejected" {
  command = plan

  variables {
    request_rules = {
      api = { allowed_methods = ["get"] }
    }
  }

  expect_failures = [var.request_rules]
}

run "a_malformed_managed_ruleset_id_is_rejected" {
  command = plan

  variables {
    managed_ruleset_id = "free-managed-ruleset"
  }

  expect_failures = [var.managed_ruleset_id]
}

run "an_unknown_ai_bots_protection_is_rejected" {
  command = plan

  variables {
    ai_bots_protection = "allow"
  }

  expect_failures = [var.ai_bots_protection]
}

run "an_upper_case_module_hostname_is_rejected" {
  command = plan

  variables {
    hostnames = ["App.example.com"]
  }

  expect_failures = [var.hostnames]
}
