# Tests that the API token is optional. Needs OpenTofu 1.8+ for mock_provider.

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
