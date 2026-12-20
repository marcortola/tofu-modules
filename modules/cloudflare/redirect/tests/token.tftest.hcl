# Tests that the API token is optional, that the rules keep v2.0.0's order, refs and
# expressions, and that placeholder records keep the fully qualified names v4 state holds.
# Needs OpenTofu 1.8+ for mock_provider.

mock_provider "cloudflare" {
  mock_data "cloudflare_zone" {
    defaults = {
      # The ruleset validates zone_id as a 32-character hexadecimal string.
      id   = "0123456789abcdef0123456789abcdef"
      name = "example.com"
    }
  }
}

variables {
  name = "test"
  zone = "example.com"
  rules = {
    www = { source_host = "www", target_url = "https://example.org" }
  }
}

run "token_omitted_reads_the_environment" {
  command = plan

  assert {
    condition     = var.token == null
    error_message = "token must default to null so the provider reads CLOUDFLARE_API_TOKEN."
  }

  assert {
    condition     = cloudflare_ruleset.redirects.zone_id == "0123456789abcdef0123456789abcdef"
    error_message = "The ruleset must still be planned on the looked-up zone."
  }
}

run "token_passed_still_plans" {
  command = plan

  variables {
    token = "test-token"
  }

  assert {
    condition     = cloudflare_ruleset.redirects.name == "test-redirects"
    error_message = "A root that passes token must keep planning as before."
  }
}

run "rules_keep_their_order_refs_and_expressions" {
  command = plan

  variables {
    rules = {
      www  = { source_host = "www", target_url = "https://example.org" }
      apex = { source_host = "@", target_url = "https://example.org", preserve_path = false, status_code = 302 }
      api  = { source_host = "api", target_url = "https://api.example.org", placeholder_dns = true }
    }
  }

  assert {
    condition = [for rule in cloudflare_ruleset.redirects.rules : [rule.ref, rule.expression, rule.action_parameters.from_value.target_url.expression]] == [
      ["apex", "(http.host eq \"example.com\")", "\"https://example.org\""],
      ["api", "(http.host eq \"api.example.com\")", "concat(\"https://api.example.org\", http.request.uri.path)"],
      ["www", "(http.host eq \"www.example.com\")", "concat(\"https://example.org\", http.request.uri.path)"],
    ]
    error_message = "Rules must keep v2.0.0's order (lexical by key), refs and expressions, or v5 rewrites the ruleset."
  }

  assert {
    condition     = keys(cloudflare_dns_record.redirect_placeholders) == ["api"] && cloudflare_dns_record.redirect_placeholders["api"].name == "api.example.com"
    error_message = "A placeholder record must be planned only where asked, under the fully qualified name v4 state holds."
  }
}
