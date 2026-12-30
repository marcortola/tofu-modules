provider "cloudflare" {
  api_token = var.token
}

data "cloudflare_zone" "zone" {
  filter = {
    name = var.zone
  }
}

locals {
  # Let's Encrypt validates HTTP-01 from several countries, may one day be listed as a verified
  # bot, and can reach a path or method a request rule blocks, so every custom rule leaves the
  # challenge path open, and the skip rule below takes it past the managed rules and rate limits
  # on plain HTTP.
  acme_challenge_path = "/.well-known/acme-challenge/"
  acme_exception = format(
    "not starts_with(http.request.uri.path, %q)", local.acme_challenge_path
  )

  # The hardening playbook's Step 2 skip (v5.7.0): the challenge path skips every managed rule and
  # rate limit, so an HTTP-01 renewal through a proxied name does not depend on the managed rules,
  # rate limits or later custom rules. It covers the whole zone, like the managed ruleset it skips,
  # whatever hostnames holds. It matches plain HTTP only: HTTP-01 starts on port 80 (RFC 8555,
  # section 8.3), so an HTTPS request on the path stays under the managed rules and rate limits. Of
  # the phases a custom rule can skip, a Free zone runs rate limiting and managed rules; it has no
  # Super Bot Fight Mode (http_request_sbfm, Pro and above), and Bot Fight Mode and Workers are
  # outside the phases, so no rule skips them.
  acme_skip_rules = [
    {
      ref         = "acme_challenge_skip"
      description = "Skip the remaining custom rules, the rate limiting rules and the managed rules on the ACME HTTP-01 challenge path over plain HTTP"
      expression  = format("not ssl and starts_with(http.request.uri.path, %q)", local.acme_challenge_path)
      action      = "skip"
      enabled     = true

      action_parameters = {
        ruleset = "current"
        phases  = ["http_ratelimit", "http_request_firewall_managed"]
      }

      logging = {
        enabled = true
      }
    },
  ]

  # Cloudflare serves /cdn-cgi/ itself: a challenge loads its scripts and posts its answers
  # under /cdn-cgi/challenge-platform/, and Web Analytics posts to /cdn-cgi/rum. A request rule
  # that blocks POST or a path prefix there would break them without shielding the origin, so
  # the request rules leave /cdn-cgi/ open. The country and bot rules keep it closed: a visitor
  # they match is denied whether or not a challenge comes first.
  cdn_cgi_path = "/cdn-cgi/"
  cdn_cgi_exception = format(
    "not starts_with(http.request.uri.path, %q)", local.cdn_cgi_path
  )

  # Each list as a Rules language set, {"a" "b"}, and the host condition every custom rule
  # starts with while hostnames is set.
  sets = {
    hostnames         = "{${join(" ", [for host in var.hostnames : jsonencode(host)])}}"
    allowed_countries = "{${join(" ", [for country in var.allowed_countries : jsonencode(country)])}}"
    blocked_countries = "{${join(" ", [for country in var.blocked_countries : jsonencode(country)])}}"
  }
  host_condition = length(var.hostnames) > 0 ? "http.host in ${local.sets.hostnames} and " : ""

  # Each country rule covers its own hostnames when the caller scopes it, else the module's.
  country_host_conditions = {
    for key, hosts in {
      allowed = var.allowed_countries_hostnames
      blocked = var.blocked_countries_hostnames
    } :
    key => hosts == null ? local.host_condition : format(
      "http.host in {%s} and ", join(" ", [for host in hosts : jsonencode(host)])
    )
  }

  # Both country rules spare the ACME challenge path and each country-exempt prefix, compared as
  # written, case included. They keep /cdn-cgi/ closed (see cdn_cgi_exception). A prefix match
  # alone would reach past the prefix it names: Cloudflare's URL normalization removes plain dot
  # segments, but only while the zone's "Normalize incoming URLs" is on (the default; this module
  # does not manage it), and it keeps %2F encoded and does not read ..; as a dot segment, so
  # /health%2F..%2Fadmin or /health/..;/admin starts with /health while an origin that decodes
  # them may serve /admin. A path holding ".." therefore gets no country exemption; the refusal
  # reads %2E%2E as ".." only while normalization is on, since normalization decodes %2E. The ACME
  # exception keeps its plain prefix match, with the same weakness.
  country_exempt_exception = format(
    "(http.request.uri.path contains \"..\" or (%s))",
    join(" and ", [
      for prefix in var.country_exempt_paths :
      format("not starts_with(http.request.uri.path, %q)", prefix)
    ])
  )
  country_exceptions = concat(
    [local.acme_exception],
    length(var.country_exempt_paths) > 0 ? [local.country_exempt_exception] : [],
  )
  country_exceptions_description = length(var.country_exempt_paths) > 0 ? "the ACME HTTP-01 challenge and the country-exempt paths" : "the ACME HTTP-01 challenge"

  country_rules = concat(
    length(var.allowed_countries) == 0 ? [] : [
      {
        ref         = "allowed_countries"
        description = "Block countries outside the allow-list, except ${local.country_exceptions_description}"
        expression = join(" and ", concat(
          ["${local.country_host_conditions.allowed}not ip.src.country in ${local.sets.allowed_countries}"],
          local.country_exceptions,
        ))
        action  = "block"
        enabled = true
      },
    ],
    length(var.blocked_countries) == 0 ? [] : [
      {
        ref         = "blocked_countries"
        description = "Block the countries of the block-list, except ${local.country_exceptions_description}"
        expression = join(" and ", concat(
          ["${local.country_host_conditions.blocked}ip.src.country in ${local.sets.blocked_countries}"],
          local.country_exceptions,
        ))
        action  = "block"
        enabled = true
      },
    ],
  )

  bot_rules = var.block_verified_bots ? [
    {
      ref         = "verified_bots"
      description = "Block verified bots, except the ACME HTTP-01 challenge"
      expression  = "${local.host_condition}cf.client.bot and ${local.acme_exception}"
      action      = "block"
      enabled     = true
    },
  ] : []

  # Each request rule's host condition and its conditions, joined with `or`. Paths are
  # compared in lowercase, since many origins match paths regardless of case; a path with and
  # without its trailing slash is two entries of blocked_paths.
  request_rule_parts = {
    for key, rule in var.request_rules : key => {
      host_condition = rule.hostnames == null ? local.host_condition : format(
        "http.host in {%s} and ", join(" ", [for host in rule.hostnames : jsonencode(host)])
      )
      conditions = concat(
        length(rule.allowed_methods) == 0 ? [] : [format(
          "not http.request.method in {%s}",
          join(" ", [for method in rule.allowed_methods : jsonencode(method)])
        )],
        length(rule.blocked_paths) == 0 ? [] : [format(
          "lower(http.request.uri.path) in {%s}",
          join(" ", [for path in rule.blocked_paths : jsonencode(path)])
        )],
        [
          for prefix in rule.blocked_path_prefixes :
          format("starts_with(lower(http.request.uri.path), %q)", prefix)
        ],
      )
    }
  }

  request_rules = [
    for key, parts in local.request_rule_parts : {
      ref         = "request_${key}"
      description = "Block the methods and paths of request rule ${key}, except the ACME HTTP-01 challenge and Cloudflare's /cdn-cgi/ endpoints"
      expression = join(" and ", [
        "${parts.host_condition}(${join(" or ", parts.conditions)})",
        local.acme_exception,
        local.cdn_cgi_exception,
      ])
      action  = "block"
      enabled = true
    }
  ]

  custom_rules = concat(local.acme_skip_rules, local.country_rules, local.bot_rules, local.request_rules)
}

# The zone's custom rules: the ACME skip rule first, then the caller's, each answering 403 at
# the edge. The ruleset exists even without a caller rule, since the skip rule always applies.
# A Free zone runs at most 5 custom rules, with no regular expressions; the inputs' validation
# caps the caller's (each country rule, the bot rule and each request rule) at 4, so with the skip
# rule the count stays within 5. The rules guard this zone's hostnames only: another Cloudflare
# zone pointed at the same origin reaches it without them.
resource "cloudflare_ruleset" "custom" {
  zone_id = data.cloudflare_zone.zone.id
  name    = "${var.name} firewall custom"
  kind    = "zone"
  phase   = "http_request_firewall_custom"
  rules   = local.custom_rules
}

# Up to v3.2.0 the ruleset had a count; moves its state for every caller that had custom rules.
moved {
  from = cloudflare_ruleset.custom[0]
  to   = cloudflare_ruleset.custom
}

# The managed ruleset, by default the Cloudflare Free Managed Ruleset (its id is in
# Cloudflare's WAF documentation, Managed Rules), on every hostname of the zone: Cloudflare's
# rules against high-impact, widely exploited vulnerabilities.
resource "cloudflare_ruleset" "managed" {
  zone_id = data.cloudflare_zone.zone.id
  name    = "${var.name} firewall managed"
  kind    = "zone"
  phase   = "http_request_firewall_managed"

  rules = [
    {
      ref         = "managed_ruleset"
      description = "Run the managed ruleset on every hostname of the zone"
      expression  = "true"
      action      = "execute"
      enabled     = true

      action_parameters = {
        id = var.managed_ruleset_id
      }
    },
  ]
}

# The zone's bot settings: Cloudflare's rule against AI scrapers and crawlers, Bot Fight Mode,
# off by default since no rule can skip it and it challenges scripted API clients, and the
# managed robots.txt. The provider deletes no bot setting, so destroying this resource changes
# nothing on the zone.
# `ignore_changes` leaves the settings it lists to the dashboard: provider v4 read back every
# setting the API returns, such as `enable_js`, which a Free zone cannot turn off, and planned
# to unset it. In v5 the provider defaults `is_robots_txt_managed` and `ai_bots_migration_opt_out`
# to `false` and sends that on create, so a zone that has managed robots.txt on keeps it only
# through `is_robots_txt_managed`; a plan still turns `ai_bots_migration_opt_out` back off.
resource "cloudflare_bot_management" "zone" {
  zone_id               = data.cloudflare_zone.zone.id
  ai_bots_protection    = var.ai_bots_protection
  fight_mode            = var.fight_mode
  is_robots_txt_managed = var.is_robots_txt_managed

  lifecycle {
    ignore_changes = [
      enable_js,
      sbfm_definitely_automated,
      sbfm_likely_automated,
      sbfm_verified_bots,
      sbfm_static_resource_protection,
      optimize_wordpress,
      suppress_session_score,
      auto_update_model,
    ]
  }
}

# Full (strict): Cloudflare verifies the origin's certificate against the requested name, so
# every proxied hostname of the zone needs a valid origin certificate, or it answers 526.
# Creating this resource writes the value even when the zone already has it. Destroying it,
# or turning manage_ssl off, changes nothing at Cloudflare: provider v5 deletes no zone
# setting, so the zone keeps strict.
resource "cloudflare_zone_setting" "ssl" {
  count = var.manage_ssl ? 1 : 0

  zone_id    = data.cloudflare_zone.zone.id
  setting_id = "ssl"
  value      = "strict"
}
