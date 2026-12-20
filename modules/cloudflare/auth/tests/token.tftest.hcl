# Tests that the API token is optional and that the scripts and routes keep the names and
# keys v2.0.0 gave them, so provider v5 upgrades them in place. Needs OpenTofu 1.8+ for
# mock_provider.

mock_provider "cloudflare" {
  mock_data "cloudflare_accounts" {
    defaults = {
      # The provider types every attribute of a list element, so the unused ones are null.
      result = [{
        id           = "account-id"
        name         = "test"
        type         = "standard"
        created_on   = null
        legacy_flags = null
        managed_by   = null
        settings     = null
      }]
    }
  }

  mock_data "cloudflare_zone" {
    defaults = {
      id   = "zone-id"
      name = "example.com"
    }
  }
}

variables {
  name                 = "test"
  zone                 = "example.com"
  shared_auth_user     = "user"
  shared_auth_password = "password"
  protected_subdomains = [{ name = "staging" }]
}

run "token_omitted_reads_the_environment" {
  command = plan

  assert {
    condition     = var.token == null
    error_message = "token must default to null so the provider reads CLOUDFLARE_API_TOKEN."
  }

  assert {
    condition     = cloudflare_workers_route.http_basic_auth_catch_all_route["0"].pattern == "staging.example.com/*"
    error_message = "The route must still be planned on the protected subdomain."
  }
}

run "token_passed_still_plans" {
  command = plan

  variables {
    token = "test-token"
  }

  assert {
    condition     = cloudflare_workers_script.auth_noindex_worker_script.account_id == "account-id"
    error_message = "A root that passes token must keep planning as before."
  }
}

run "scripts_and_routes_keep_their_v2_names_and_keys" {
  command = plan

  variables {
    protected_subdomains = [
      { name = "staging" },
      { name = "dev", noindex = false },
      { name = "preview", auth = false },
    ]
  }

  assert {
    condition = [
      cloudflare_workers_script.auth_noindex_worker_script.script_name,
      cloudflare_workers_script.auth_only_worker_script.script_name,
      cloudflare_workers_script.noindex_only_worker_script.script_name,
    ] == ["example_com_basic_auth_noindex", "example_com_basic_auth_only", "example_com_noindex_only"]
    error_message = "script_name forces a replacement, so each script must keep the name v2.0.0 derived from the zone."
  }

  assert {
    condition = { for key, route in cloudflare_workers_route.http_basic_auth_catch_all_route : key => route.script } == {
      "0" = "example_com_basic_auth_noindex"
      "1" = "example_com_basic_auth_only"
      "2" = "example_com_noindex_only"
    }
    error_message = "Routes must stay keyed by list index, as v2.0.0 keyed them, each on the script for its auth and noindex flags."
  }

  assert {
    condition     = [for binding in cloudflare_workers_script.auth_only_worker_script.bindings : "${binding.type}:${binding.name}"] == ["secret_text:shared_auth_password", "secret_text:shared_auth_user"]
    error_message = "The basic-auth Workers must keep both credentials as secret_text bindings, sorted by name."
  }
}
