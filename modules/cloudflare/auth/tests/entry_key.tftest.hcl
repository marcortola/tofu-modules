# Tests that an entry's key replaces its list index as its route's key, so a caller can remove an
# entry without moving the routes after it, and that route keys are refused when blank, padded or
# repeated. Needs OpenTofu 1.8+ for mock_provider.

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

run "an_entry_key_keeps_a_route_when_an_earlier_entry_leaves" {
  command = plan

  variables {
    protected_subdomains = [
      { name = "staging" },
      { name = "preview", auth = false, key = "2" },
    ]
  }

  assert {
    condition = { for key, route in cloudflare_workers_route.http_basic_auth_catch_all_route : key => route.pattern } == {
      "0" = "staging.example.com/*"
      "2" = "preview.example.com/*"
    }
    error_message = "An entry's key must replace its list index as its route's key, and an entry without one keep its index."
  }
}

run "a_key_repeating_another_entrys_index_is_refused" {
  command = plan

  variables {
    protected_subdomains = [
      { name = "staging" },
      { name = "preview", key = "0" },
    ]
  }

  expect_failures = [var.protected_subdomains]
}

run "a_blank_key_is_refused" {
  command = plan

  variables {
    protected_subdomains = [{ name = "staging", key = " " }]
  }

  expect_failures = [var.protected_subdomains]
}

run "a_padded_key_is_refused" {
  command = plan

  variables {
    protected_subdomains = [{ name = "staging" }, { name = "preview", key = "2 " }]
  }

  expect_failures = [var.protected_subdomains]
}
