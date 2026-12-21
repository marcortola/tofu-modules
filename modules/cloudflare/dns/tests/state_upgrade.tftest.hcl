# Tests that records keep the fully qualified names and TTL that v4 state holds, so the move to
# cloudflare_dns_record renames nothing. Needs OpenTofu 1.8+ for mock_provider.

mock_provider "cloudflare" {
  mock_data "cloudflare_zone" {
    defaults = {
      id   = "zone-id"
      name = "example.com"
    }
  }
}

variables {
  name = "test"
  zone = "example.com"
  records = {
    apex = { value = "192.0.2.10", type = "A" }
  }
}

run "names_expand_to_the_fully_qualified_name" {
  command = plan

  variables {
    records = {
      at          = { name = "@", value = "192.0.2.10", type = "A" }
      default     = { value = "192.0.2.10", type = "AAAA" }
      zone        = { name = "example.com", value = "v=spf1 -all", type = "TXT" }
      label       = { name = "www", value = "example.com", type = "CNAME" }
      multi_label = { name = "_dmarc.mailer", value = "v=DMARC1; p=none", type = "TXT" }
      qualified   = { name = "app.example.com", value = "192.0.2.11", type = "A" }
    }
  }

  assert {
    condition = { for key, record in cloudflare_dns_record.dns_record : key => record.name } == {
      at          = "example.com"
      default     = "example.com"
      zone        = "example.com"
      label       = "www.example.com"
      multi_label = "_dmarc.mailer.example.com"
      qualified   = "app.example.com"
    }
    error_message = "Each name must expand to the fully qualified name v4 state holds, or v5 renames the record in place."
  }
}

run "ttl_defaults_to_automatic" {
  command = plan

  variables {
    records = {
      unset = { value = "192.0.2.10", type = "A" }
      set   = { name = "www", value = "192.0.2.10", type = "A", ttl = 300 }
    }
  }

  assert {
    condition     = cloudflare_dns_record.dns_record["unset"].ttl == 1
    error_message = "An unset ttl must plan as 1 (automatic), since v5 requires one."
  }

  assert {
    condition     = cloudflare_dns_record.dns_record["set"].ttl == 300
    error_message = "A ttl passed in must be kept."
  }
}
