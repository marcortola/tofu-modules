# Tests the custom rules' exact expressions, with and without a hostname scope and with the ACME
# HTTP-01 exception on every rule and the /cdn-cgi/ exception on the request rules, that each
# country rule follows its own hostnames and spares the country-exempt paths unless the path holds
# "..", that a caller without the v3.4.0 inputs keeps v3.3.0's rule descriptions, that the ACME skip
# rule leads them on the whole zone and skips the managed rules and rate limits on plain HTTP, that
# the defaults plan the custom entrypoint with the skip rule alone, and the managed ruleset's
# execute rule. Needs OpenTofu 1.8+ for mock_provider.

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
    condition = [for rule in cloudflare_ruleset.custom.rules : [rule.ref, rule.action, rule.expression]] == [
      ["acme_challenge_skip", "skip", "not ssl and starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["allowed_countries", "block", "not ip.src.country in {\"ES\" \"PT\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["verified_bots", "block", "cf.client.bot and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["request_surface", "block", "(not http.request.method in {\"GET\" \"HEAD\" \"POST\"} or lower(http.request.uri.path) in {\"/metrics\" \"/metrics/\"} or starts_with(lower(http.request.uri.path), \"/admin/\") or starts_with(lower(http.request.uri.path), \"/internal/\")) and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and not starts_with(http.request.uri.path, \"/cdn-cgi/\")"],
    ]
    error_message = "Without hostnames, each caller rule must match every hostname and spare the ACME challenge, and each request rule /cdn-cgi/."
  }

  assert {
    condition     = cloudflare_ruleset.custom.phase == "http_request_firewall_custom" && cloudflare_ruleset.custom.name == "test firewall custom"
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
    condition = [for rule in cloudflare_ruleset.custom.rules : [rule.ref, rule.expression]] == [
      ["acme_challenge_skip", "not ssl and starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["allowed_countries", "http.host in {\"app.example.com\" \"api.example.com\"} and not ip.src.country in {\"ES\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["verified_bots", "http.host in {\"app.example.com\" \"api.example.com\"} and cf.client.bot and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["request_api", "http.host in {\"api.example.com\"} and (not http.request.method in {\"GET\" \"POST\"}) and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and not starts_with(http.request.uri.path, \"/cdn-cgi/\")"],
      ["request_app", "http.host in {\"app.example.com\" \"api.example.com\"} and (starts_with(lower(http.request.uri.path), \"/admin/\")) and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and not starts_with(http.request.uri.path, \"/cdn-cgi/\")"],
    ]
    error_message = "With hostnames, every rule but the zone-wide ACME skip must be limited to them, and a request rule's own hostnames must narrow it further."
  }
}

run "country_rules_cover_their_own_hostnames_and_spare_the_exempt_paths" {
  command = plan

  variables {
    hostnames                   = ["admin.example.com", "app.example.com", "staging.example.com"]
    allowed_countries           = ["ES", "DE"]
    allowed_countries_hostnames = ["admin.example.com", "staging.example.com"]
    blocked_countries           = ["CN", "RU"]
    blocked_countries_hostnames = ["app.example.com"]
    country_exempt_paths        = ["/health", "/public/v1/health-check"]
    request_rules = {
      surface = {
        blocked_path_prefixes = ["/admin/"]
      }
    }
  }

  assert {
    condition = [for rule in cloudflare_ruleset.custom.rules : [rule.ref, rule.action, rule.expression]] == [
      ["acme_challenge_skip", "skip", "not ssl and starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["allowed_countries", "block", "http.host in {\"admin.example.com\" \"staging.example.com\"} and not ip.src.country in {\"ES\" \"DE\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and (http.request.uri.path contains \"..\" or (not starts_with(http.request.uri.path, \"/health\") and not starts_with(http.request.uri.path, \"/public/v1/health-check\")))"],
      ["blocked_countries", "block", "http.host in {\"app.example.com\"} and ip.src.country in {\"CN\" \"RU\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and (http.request.uri.path contains \"..\" or (not starts_with(http.request.uri.path, \"/health\") and not starts_with(http.request.uri.path, \"/public/v1/health-check\")))"],
      ["request_surface", "block", "http.host in {\"admin.example.com\" \"app.example.com\" \"staging.example.com\"} and (starts_with(lower(http.request.uri.path), \"/admin/\")) and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and not starts_with(http.request.uri.path, \"/cdn-cgi/\")"],
    ]
    error_message = "Each country rule must cover its own hostnames and spare the ACME challenge and every country-exempt path unless the path holds .., while the request rules keep the module's hostnames and no country exemption."
  }
}

run "blocked_countries_without_a_scope_cover_the_hostnames" {
  command = plan

  variables {
    hostnames         = ["app.example.com", "api.example.com"]
    blocked_countries = ["KP"]
  }

  assert {
    condition = [for rule in cloudflare_ruleset.custom.rules : [rule.ref, rule.action, rule.expression]] == [
      ["acme_challenge_skip", "skip", "not ssl and starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["blocked_countries", "block", "http.host in {\"app.example.com\" \"api.example.com\"} and ip.src.country in {\"KP\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
    ]
    error_message = "Without blocked_countries_hostnames, the block rule must cover the module's hostnames, spare the ACME challenge and, like the allow rule, keep /cdn-cgi/ closed."
  }
}

run "blocked_countries_alone_spare_the_exempt_paths" {
  command = plan

  variables {
    blocked_countries    = ["KP"]
    country_exempt_paths = ["/health"]
  }

  assert {
    condition = [for rule in cloudflare_ruleset.custom.rules : [rule.ref, rule.description, rule.expression]] == [
      ["acme_challenge_skip", "Skip the remaining custom rules, the rate limiting rules and the managed rules on the ACME HTTP-01 challenge path over plain HTTP", "not ssl and starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"],
      ["blocked_countries", "Block the countries of the block-list, except the ACME HTTP-01 challenge and the country-exempt paths", "ip.src.country in {\"KP\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\") and (http.request.uri.path contains \"..\" or (not starts_with(http.request.uri.path, \"/health\")))"],
    ]
    error_message = "With blocked_countries alone, country_exempt_paths must be accepted and the block rule must spare the exempt prefix unless the path holds .."
  }
}

run "a_scoped_country_rule_without_hostnames_covers_only_its_names" {
  command = plan

  variables {
    allowed_countries           = ["ES"]
    allowed_countries_hostnames = ["admin.example.com"]
  }

  assert {
    condition     = cloudflare_ruleset.custom.rules[1].expression == "http.host in {\"admin.example.com\"} and not ip.src.country in {\"ES\"} and not starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")"
    error_message = "With hostnames empty, a scoped country rule must cover the names it lists and no other."
  }
}

run "rules_without_the_v3_4_0_inputs_keep_the_v3_3_0_descriptions" {
  command = plan

  variables {
    allowed_countries   = ["ES"]
    block_verified_bots = true
    request_rules = {
      surface = {
        blocked_path_prefixes = ["/admin/"]
      }
    }
  }

  assert {
    condition = [for rule in cloudflare_ruleset.custom.rules : [rule.ref, rule.description]] == [
      ["acme_challenge_skip", "Skip the remaining custom rules, the rate limiting rules and the managed rules on the ACME HTTP-01 challenge path over plain HTTP"],
      ["allowed_countries", "Block countries outside the allow-list, except the ACME HTTP-01 challenge"],
      ["verified_bots", "Block verified bots, except the ACME HTTP-01 challenge"],
      ["request_surface", "Block the methods and paths of request rule surface, except the ACME HTTP-01 challenge and Cloudflare's /cdn-cgi/ endpoints"],
    ]
    error_message = "A caller without the v3.4.0 inputs must keep v3.3.0's rule descriptions, so its plan is unchanged."
  }
}

run "no_countries_adds_no_country_rule" {
  command = plan

  variables {
    block_verified_bots = true
  }

  assert {
    condition     = [for rule in cloudflare_ruleset.custom.rules : rule.ref] == ["acme_challenge_skip", "verified_bots"]
    error_message = "An empty allowed_countries must add no country rule."
  }
}

run "defaults_plan_the_custom_entrypoint_with_the_acme_skip_rule_alone" {
  command = plan

  assert {
    condition     = [for rule in cloudflare_ruleset.custom.rules : rule.ref] == ["acme_challenge_skip"]
    error_message = "Without caller rules, the custom entrypoint must still exist, holding the ACME skip rule and no verified-bot rule."
  }
}

run "acme_skip_rule_skips_the_remaining_custom_rules_rate_limits_and_managed_rules" {
  command = plan

  variables {
    hostnames           = ["app.example.com"]
    block_verified_bots = true
  }

  assert {
    condition = (
      cloudflare_ruleset.custom.rules[0].ref == "acme_challenge_skip" &&
      cloudflare_ruleset.custom.rules[0].action == "skip" &&
      cloudflare_ruleset.custom.rules[0].expression == "not ssl and starts_with(http.request.uri.path, \"/.well-known/acme-challenge/\")" &&
      cloudflare_ruleset.custom.rules[0].enabled
    )
    error_message = "The first custom rule must skip on the plain-HTTP ACME challenge path of every hostname of the zone."
  }

  assert {
    condition = (
      cloudflare_ruleset.custom.rules[0].action_parameters.ruleset == "current" &&
      cloudflare_ruleset.custom.rules[0].action_parameters.phases == tolist(["http_ratelimit", "http_request_firewall_managed"]) &&
      cloudflare_ruleset.custom.rules[0].logging.enabled
    )
    error_message = "The ACME skip rule must skip the remaining custom rules, the rate limiting phase and the managed rules phase, and log its matches."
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
