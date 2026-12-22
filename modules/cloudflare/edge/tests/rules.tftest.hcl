# Tests the custom rules' exact expressions, with and without a hostname scope and with the
# ACME HTTP-01 exception on every rule, that the defaults plan no verified-bot rule and no custom
# entrypoint, and the managed ruleset's execute rule. Needs OpenTofu 1.8+ for mock_provider.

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
}

run "rules_cover_every_hostname_without_a_scope" {
  command = plan

  variables {
    allowed_countries   = ["ES", "PT"]
    block_verified_bots = true
    request_rules = {
      surface = {
        allowed_methods       = ["GET", "HEAD", "POST"]
        blocked_paths         = ["/metrics", "/metrics/"]
        blocked_path_prefixes = ["/admin/", "/internal/"]
      }
    }
  }

  assert {
    condition = [for rule in cloudflare_ruleset.custom[0].rules : [rule.ref, rule.action, rule.expression]] == [
      ["allowed_countries", "block", "not ip.src.country in {\"ES\" \"PT\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["verified_bots", "block", "cf.client.bot and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["request_surface", "block", "(not http.request.method in {\"GET\" \"HEAD\" \"POST\"} or lower(http.request.uri.path) in {\"/metrics\" \"/metrics/\"} or starts_with(lower(http.request.uri.path), \"/admin/\") or starts_with(lower(http.request.uri.path), \"/internal/\")) and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and not starts_with(http.request.uri.path, \"/cdn-cgi/challenge-platform/\")"],
    ]
    error_message = "Without hostnames, each rule must match every hostname and spare the ACME challenge, and each request rule the challenge platform."
  }

  assert {
    condition     = cloudflare_ruleset.custom[0].phase == "http_request_firewall_custom" && cloudflare_ruleset.custom[0].name == "test firewall custom"
    error_message = "The custom rules must live in the zone's http_request_firewall_custom entrypoint."
  }
}

run "rules_are_limited_to_the_hostnames_scope" {
  command = plan

  variables {
    hostnames           = ["app.example.com", "api.example.com"]
    allowed_countries   = ["ES"]
    block_verified_bots = true
    request_rules = {
      api = {
        allowed_methods = ["GET", "POST"]
        hostnames       = ["api.example.com"]
      }
      app = {
        blocked_path_prefixes = ["/admin/"]
      }
    }
  }

  assert {
    condition = [for rule in cloudflare_ruleset.custom[0].rules : [rule.ref, rule.expression]] == [
      ["allowed_countries", "http.host in {\"app.example.com\" \"api.example.com\"} and not ip.src.country in {\"ES\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["verified_bots", "http.host in {\"app.example.com\" \"api.example.com\"} and cf.client.bot and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["request_api", "http.host in {\"api.example.com\"} and (not http.request.method in {\"GET\" \"POST\"}) and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and not starts_with(http.request.uri.path, \"/cdn-cgi/challenge-platform/\")"],
      ["request_app", "http.host in {\"app.example.com\" \"api.example.com\"} and (starts_with(lower(http.request.uri.path), \"/admin/\")) and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and not starts_with(http.request.uri.path, \"/cdn-cgi/challenge-platform/\")"],
    ]
    error_message = "With hostnames, every rule must be limited to them, and a request rule's own hostnames must narrow it further."
  }
}

run "no_countries_adds_no_country_rule" {
  command = plan

  variables {
    block_verified_bots = true
  }

  assert {
    condition     = [for rule in cloudflare_ruleset.custom[0].rules : rule.ref] == ["verified_bots"]
    error_message = "An empty allowed_countries must add no country rule."
  }
}

run "defaults_plan_no_verified_bot_rule_and_no_custom_entrypoint" {
  command = plan

  assert {
    condition     = length(cloudflare_ruleset.custom) == 0 && output.custom_entrypoint_id == null
    error_message = "The defaults must plan no verified-bot rule and, with no custom rule to render, no custom entrypoint."
  }
}

run "managed_ruleset_executes_the_free_managed_ruleset" {
  command = plan

  assert {
    condition = [for rule in cloudflare_ruleset.managed.rules : [rule.ref, rule.action, rule.expression, rule.action_parameters.id]] == [
      ["managed_ruleset", "execute", "true", "77454fe2d30c4220b5701f6fdfb893ba"],
    ]
    error_message = "The managed entrypoint must execute the Free Managed Ruleset on every hostname of the zone."
  }

  assert {
    condition     = cloudflare_ruleset.managed.phase == "http_request_firewall_managed" && cloudflare_ruleset.managed.zone_id == "0123456789abcdef0123456789abcdef"
    error_message = "The managed ruleset must be the zone's http_request_firewall_managed entrypoint."
  }
}

run "managed_ruleset_id_overrides_the_free_one" {
  command = plan

  variables {
    managed_ruleset_id = "efb7b8c949ac4650a09736fc376e9aee"
  }

  assert {
    condition     = cloudflare_ruleset.managed.rules[0].action_parameters.id == "efb7b8c949ac4650a09736fc376e9aee"
    error_message = "A paid plan's managed ruleset id must replace the free one."
  }
}
