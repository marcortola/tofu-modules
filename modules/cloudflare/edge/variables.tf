variable "token" {
  description = "Cloudflare API token. Leave null to have the provider read CLOUDFLARE_API_TOKEN from the environment."
  type        = string
  default     = null
  sensitive   = true
}

variable "name" {
  description = "Name to be used on all the resources as identifier"
  type        = string
}

variable "zone" {
  description = "Name of the zone the edge settings apply to (e.g. example.com)"
  type        = string
}

variable "hostnames" {
  description = "Hostnames every custom rule but the ACME skip rule is limited to. Empty (the default) applies the custom rules to every hostname of the zone. allowed_countries_hostnames, blocked_countries_hostnames and a request rule's hostnames narrow one rule to some of them. The ACME skip rule, the managed ruleset and the bot settings always cover the whole zone."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for host in var.hostnames : can(regex("^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$", host))])
    error_message = "Each hostname must be a lower-case host name such as app.example.com."
  }
}

variable "allowed_countries" {
  description = "ISO 3166-1 alpha-2 codes of the countries allowed to reach the hostnames (e.g. [\"ES\", \"PT\"]). Every other country is blocked, except the ACME HTTP-01 challenge path. Empty (the default) adds no allow rule."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for country in var.allowed_countries : can(regex("^[A-Z]{2}$", country))])
    error_message = "Each country must be a two-letter upper-case ISO 3166-1 alpha-2 code such as ES."
  }
}

variable "allowed_countries_hostnames" {
  description = "Hostnames the allowed_countries rule covers, from v3.4.0. Null (the default) covers the module's hostnames. Each one must be one of the module's hostnames when those are set; with hostnames empty, any lower-case host name of the zone."
  type        = list(string)
  default     = null

  validation {
    condition = var.allowed_countries_hostnames == null ? true : (
      length(var.allowed_countries_hostnames) > 0 && alltrue([
        for host in var.allowed_countries_hostnames : length(var.hostnames) == 0 ?
        can(regex("^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$", host)) : contains(var.hostnames, host)
      ])
    )
    error_message = "allowed_countries_hostnames must be a non-empty list of lower-case host names, each one of the module's hostnames when those are set."
  }

  validation {
    condition     = var.allowed_countries_hostnames == null || length(var.allowed_countries) > 0
    error_message = "allowed_countries_hostnames scopes the allowed_countries rule, so it needs allowed_countries."
  }
}

variable "blocked_countries" {
  description = "ISO 3166-1 alpha-2 codes of the countries blocked from the hostnames (e.g. [\"CN\", \"RU\"]), from v3.4.0, except the ACME HTTP-01 challenge path. Empty (the default) adds no block rule."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for country in var.blocked_countries : can(regex("^[A-Z]{2}$", country))])
    error_message = "Each country must be a two-letter upper-case ISO 3166-1 alpha-2 code such as CN."
  }

  validation {
    condition     = length(setintersection(var.allowed_countries, var.blocked_countries)) == 0
    error_message = "A country cannot be in both allowed_countries and blocked_countries."
  }
}

variable "blocked_countries_hostnames" {
  description = "Hostnames the blocked_countries rule covers, from v3.4.0. Null (the default) covers the module's hostnames. Each one must be one of the module's hostnames when those are set; with hostnames empty, any lower-case host name of the zone."
  type        = list(string)
  default     = null

  validation {
    condition = var.blocked_countries_hostnames == null ? true : (
      length(var.blocked_countries_hostnames) > 0 && alltrue([
        for host in var.blocked_countries_hostnames : length(var.hostnames) == 0 ?
        can(regex("^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$", host)) : contains(var.hostnames, host)
      ])
    )
    error_message = "blocked_countries_hostnames must be a non-empty list of lower-case host names, each one of the module's hostnames when those are set."
  }

  validation {
    condition     = var.blocked_countries_hostnames == null || length(var.blocked_countries) > 0
    error_message = "blocked_countries_hostnames scopes the blocked_countries rule, so it needs blocked_countries."
  }
}

variable "country_exempt_paths" {
  description = "Path prefixes both country rules spare, from v3.4.0, besides the ACME HTTP-01 challenge path: a health route an uptime monitor in another country probes, for example. Compared as written, case included, against the path Cloudflare's URL normalization leaves; a path holding \"..\" gets no exemption. The other custom rules and the managed ruleset still apply to them."
  type        = list(string)
  default     = []

  validation {
    condition = alltrue([
      for path in var.country_exempt_paths :
      startswith(path, "/") && path != "/" && !can(regex("[&<>\"\\\\]", path))
    ])
    error_message = "Each country-exempt path must start with /, be more than /, which would exempt every path, and hold none of &, <, >, \" and \\, which the rule's string would escape."
  }

  validation {
    condition     = length(var.country_exempt_paths) == 0 || length(var.allowed_countries) + length(var.blocked_countries) > 0
    error_message = "country_exempt_paths exempts paths from the country rules, so it needs allowed_countries or blocked_countries."
  }
}

variable "block_verified_bots" {
  description = "Block Cloudflare's verified bots (cf.client.bot) on the hostnames, except the ACME HTTP-01 challenge path. Off by default, since the rule also blocks search engine crawlers, link previews, uptime monitors and webhook senders that Cloudflare lists as verified bots."
  type        = bool
  default     = false
}

variable "request_rules" {
  description = "Rules that block requests by method and path, one custom rule each (ref request_<key>, so a key is lower-case letters, digits and underscores). A request matches when its method is not in allowed_methods, or its path, compared in lowercase, equals one of blocked_paths or starts with one of blocked_path_prefixes. hostnames narrows a rule to some of the module's hostnames. Every rule spares the ACME HTTP-01 challenge path and, from v3.1.1, Cloudflare's /cdn-cgi/ endpoints."
  type = map(object({
    allowed_methods       = optional(list(string), [])
    blocked_paths         = optional(list(string), [])
    blocked_path_prefixes = optional(list(string), [])
    hostnames             = optional(list(string))
  }))
  default = {}

  validation {
    condition     = alltrue([for key in keys(var.request_rules) : can(regex("^[a-z0-9_]+$", key))])
    error_message = "Each request rule key must be lower-case letters, digits and underscores, since it names the rule's ref."
  }

  validation {
    condition = alltrue([
      for rule in values(var.request_rules) :
      length(rule.allowed_methods) + length(rule.blocked_paths) + length(rule.blocked_path_prefixes) > 0
    ])
    error_message = "Each request rule needs allowed_methods, blocked_paths or blocked_path_prefixes."
  }

  validation {
    condition = alltrue(flatten([
      for rule in values(var.request_rules) : [for method in rule.allowed_methods : can(regex("^[A-Z]+$", method))]
    ]))
    error_message = "Each allowed method must be an upper-case HTTP method such as GET."
  }

  validation {
    condition = alltrue(flatten([
      for rule in values(var.request_rules) : [
        for path in concat(rule.blocked_paths, rule.blocked_path_prefixes) :
        startswith(path, "/") && path == lower(path) && !can(regex("[&<>\"\\\\]", path))
      ]
    ]))
    error_message = "Each blocked path and prefix must start with /, be lower case, since paths are compared in lowercase, and hold none of &, <, >, \" and \\, which the rule's string would escape."
  }

  validation {
    condition = alltrue([
      for rule in values(var.request_rules) : rule.hostnames == null ? true : (
        length(rule.hostnames) > 0 && alltrue([
          for host in rule.hostnames : length(var.hostnames) == 0 ?
          can(regex("^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$", host)) : contains(var.hostnames, host)
        ])
      )
    ])
    error_message = "A request rule's hostnames must be a non-empty list of lower-case host names, each one of the module's hostnames when those are set."
  }

  # A Free zone runs at most 5 custom rules, and the module's ACME skip rule takes one.
  validation {
    condition = (
      (length(var.allowed_countries) > 0 ? 1 : 0) + (length(var.blocked_countries) > 0 ? 1 : 0) +
      (var.block_verified_bots ? 1 : 0) + length(var.request_rules) <= 4
    )
    error_message = "The custom rules (the allowed-countries rule, the blocked-countries rule, the verified-bot rule and one per request rule) exceed 4, which with the module's ACME skip rule fill the Free plan's 5."
  }
}

variable "managed_ruleset_id" {
  description = "Id of the managed ruleset to run on the zone. The default is the Cloudflare Free Managed Ruleset, the one a Free zone can run; a paid plan can pass another, such as the Cloudflare Managed Ruleset."
  type        = string
  default     = "77454fe2d30c4220b5701f6fdfb893ba"

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.managed_ruleset_id))
    error_message = "managed_ruleset_id must be a 32-character hexadecimal ruleset id."
  }
}

variable "ai_bots_protection" {
  description = "Cloudflare's rule against AI scrapers and crawlers: block, disabled or only_on_ad_pages."
  type        = string
  default     = "block"

  validation {
    condition     = contains(["block", "disabled", "only_on_ad_pages"], var.ai_bots_protection)
    error_message = "ai_bots_protection must be block, disabled or only_on_ad_pages."
  }
}

variable "fight_mode" {
  description = "Bot Fight Mode. Off by default: no rule can skip it, and it challenges scripted API clients."
  type        = bool
  default     = false
}

variable "is_robots_txt_managed" {
  description = "Cloudflare's managed robots.txt: its AI crawler directives ahead of the origin's robots.txt, or in its place when the origin has none. Off by default, the provider's default: false turns a zone's managed robots.txt off."
  type        = bool
  default     = false
}

variable "manage_ssl" {
  description = "Set the zone's SSL mode to Full (strict). Turn it off for a zone whose SSL setting another root manages."
  type        = bool
  default     = true
}
