# Plan-only tests for the server and its firewall: SSH is the only way in and the server joins
# no private network. The providers are mocked, so they need no credentials.
# Needs OpenTofu 1.8+ for mock_provider.

mock_provider "hcloud" {
  # hcloud_server.firewall_ids takes numbers, and the ID OpenTofu generates for a mocked
  # resource is a random string; a numeric firewall ID keeps the plan valid.
  mock_resource "hcloud_firewall" {
    defaults = {
      id = "1"
    }
  }
}

mock_provider "cloudinit" {}

variables {
  name           = "test"
  type           = "cx43"
  ssh_source_ips = ["203.0.113.10/32", "198.51.100.0/24"]
  ssh_key_resource = {
    id         = "1"
    public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test"
  }
}

run "firewall_opens_only_ssh_from_the_given_cidrs" {
  command = plan

  assert {
    condition = toset([for r in module.firewall.rules : {
      direction  = r.direction
      protocol   = r.protocol
      port       = r.port
      source_ips = r.source_ips
      }]) == toset([{
      direction  = "in"
      protocol   = "tcp"
      port       = "937"
      source_ips = toset(["203.0.113.10/32", "198.51.100.0/24"])
    }])
    error_message = "The firewall must hold one rule: TCP 937 from ssh_source_ips."
  }
}

run "server_is_debian_13_with_a_public_ipv4_and_no_private_network" {
  command = plan

  assert {
    condition     = hcloud_server.server.image == "debian-13"
    error_message = "The host must run Debian 13, the only release ci-runner-host supports."
  }

  assert {
    condition     = one(hcloud_server.server.public_net).ipv4_enabled && !one(hcloud_server.server.public_net).ipv6_enabled
    error_message = "The server must have a public IPv4 address and no IPv6."
  }

  assert {
    condition     = length(hcloud_server.server.network) == 0
    error_message = "The server must not join a private network."
  }
}

run "ssh_without_a_source_is_rejected" {
  command = plan

  variables {
    ssh_source_ips = []
  }

  expect_failures = [var.ssh_source_ips]
}

run "ssh_source_with_host_bits_is_rejected" {
  command = plan

  variables {
    ssh_source_ips = ["203.0.113.10/24"]
  }

  expect_failures = [var.ssh_source_ips]
}
