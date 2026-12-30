# Tests the zone's bot settings and its SSL mode: Full (strict) by default, and no zone setting
# at all while manage_ssl is off. Needs OpenTofu 1.8+ for mock_provider.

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

run "bot_settings_block_ai_bots_with_fight_mode_and_managed_robots_txt_off" {
  command = plan

  assert {
    condition     = cloudflare_bot_management.zone.ai_bots_protection == "block" && cloudflare_bot_management.zone.fight_mode == false && cloudflare_bot_management.zone.is_robots_txt_managed == false
    error_message = "By default the module must block AI bots and keep Bot Fight Mode and managed robots.txt off."
  }
}

run "bot_settings_follow_their_inputs" {
  command = plan

  variables {
    ai_bots_protection    = "disabled"
    fight_mode            = true
    is_robots_txt_managed = true
  }

  assert {
    condition     = cloudflare_bot_management.zone.ai_bots_protection == "disabled" && cloudflare_bot_management.zone.fight_mode == true && cloudflare_bot_management.zone.is_robots_txt_managed == true
    error_message = "ai_bots_protection, fight_mode and is_robots_txt_managed must reach the zone's bot settings."
  }
}

run "ssl_is_strict_by_default" {
  command = plan

  assert {
    condition     = length(cloudflare_zone_setting.ssl) == 1 && cloudflare_zone_setting.ssl[0].setting_id == "ssl" && cloudflare_zone_setting.ssl[0].value == "strict"
    error_message = "By default the module must set the zone's SSL mode to strict."
  }
}

run "manage_ssl_off_creates_no_zone_setting" {
  command = plan

  variables {
    manage_ssl = false
  }

  assert {
    condition     = length(cloudflare_zone_setting.ssl) == 0
    error_message = "With manage_ssl off, the module must leave the zone's SSL setting to another root."
  }
}
