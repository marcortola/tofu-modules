# Plan-only tests for the shared cloud-init text (cloudinit/shared.tpl) this module renders.
# The cloudinit provider is mocked, so the tests assert on local.shared_cloud_config, the
# templatefile() result the module passes to the first cloud-config part.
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
  name       = "test"
  type       = "cx32"
  network_id = "1"
  ssh_key_resource = {
    id         = "1"
    public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test"
  }
}

# cloudinit/testdata/shared-v3.0.0.golden is v3.0.0's shared.tpl rendered with the key above.
run "audit_key_unset_renders_v3_0_0_text" {
  command = plan

  assert {
    condition     = local.shared_cloud_config == file("${path.module}/../../../cloudinit/testdata/shared-v3.0.0.golden")
    error_message = "Without audit_ssh_public_key the shared cloud-init must be byte-identical to v3.0.0's."
  }

  assert {
    condition     = data.cloudinit_config.data_cloudinit_config_server.part[0].content == local.shared_cloud_config
    error_message = "The first cloud-config part must carry the rendered shared template."
  }

  # Docker rotates json-file logs at 10 MB, three files per container. With no `defer` key,
  # write_files writes the file in cloud-init's init stage, before the final stage installs
  # docker.io and its first dockerd start reads it.
  assert {
    condition     = yamldecode(local.shared_cloud_config).write_files[3].path == "/etc/docker/daemon.json" && keys(yamldecode(local.shared_cloud_config).write_files[3]) == ["content", "path"]
    error_message = "write_files must end with /etc/docker/daemon.json, written without defer."
  }

  assert {
    condition = jsondecode(yamldecode(local.shared_cloud_config).write_files[3].content) == {
      "log-driver" = "json-file"
      "log-opts" = {
        "max-size" = "10m"
        "max-file" = "3"
      }
    }
    error_message = "daemon.json must set the json-file log driver with max-size 10m and max-file 3."
  }
}

run "audit_key_set_renders_locked_audit_user" {
  command = plan

  variables {
    audit_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit@example"
  }

  # The only differences from the golden are the audit user and the AllowUsers line.
  assert {
    condition = local.shared_cloud_config == replace(
      replace(
        file("${path.module}/../../../cloudinit/testdata/shared-v3.0.0.golden"),
        "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test\n\npackages:",
        join("\n", [
          "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
          "  - name: audit",
          "    lock_passwd: true",
          "    shell: /bin/sh",
          "    ssh_authorized_keys:",
          "      - 'restrict,command=\"/usr/local/bin/infra-audit-dispatch\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit@example'",
          "",
          "packages:",
        ])
      ),
      "      AllowUsers kamal\n",
      "      AllowUsers kamal audit\n"
    )
    error_message = "With audit_ssh_public_key set, only the audit user and 'AllowUsers kamal audit' may be added to the v3.0.0 text."
  }

  # The parsed user has no groups and no sudo, and its only key carries the forced command.
  assert {
    condition = yamldecode(local.shared_cloud_config).users[2] == {
      name        = "audit"
      lock_passwd = true
      shell       = "/bin/sh"
      ssh_authorized_keys = [
        "restrict,command=\"/usr/local/bin/infra-audit-dispatch\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit@example",
      ]
    }
    error_message = "The audit user must be exactly: locked password, /bin/sh, no groups, no sudo, one forced-command key."
  }

  assert {
    condition     = yamldecode(local.shared_cloud_config).users[1].name == "kamal" && length(yamldecode(local.shared_cloud_config).users) == 3
    error_message = "The audit user must be added after kamal, leaving the default and kamal users in place."
  }

  assert {
    condition     = strcontains(yamldecode(local.shared_cloud_config).write_files[2].content, "\nAllowUsers kamal audit\n")
    error_message = "sshd_config must allow both kamal and audit."
  }

  # Docker rotates json-file logs at 10 MB, three files per container. With no `defer` key,
  # write_files writes the file in cloud-init's init stage, before the final stage installs
  # docker.io and its first dockerd start reads it.
  assert {
    condition     = yamldecode(local.shared_cloud_config).write_files[3].path == "/etc/docker/daemon.json" && keys(yamldecode(local.shared_cloud_config).write_files[3]) == ["content", "path"]
    error_message = "write_files must end with /etc/docker/daemon.json, written without defer."
  }

  assert {
    condition = jsondecode(yamldecode(local.shared_cloud_config).write_files[3].content) == {
      "log-driver" = "json-file"
      "log-opts" = {
        "max-size" = "10m"
        "max-file" = "3"
      }
    }
    error_message = "daemon.json must set the json-file log driver with max-size 10m and max-file 3."
  }
}

# A key comment with YAML-significant characters must reach authorized_keys verbatim.
run "audit_key_comment_with_quote_and_hash_stays_verbatim" {
  command = plan

  variables {
    audit_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly it's #1: audit"
  }

  assert {
    condition = yamldecode(local.shared_cloud_config).users[2].ssh_authorized_keys == [
      "restrict,command=\"/usr/local/bin/infra-audit-dispatch\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly it's #1: audit",
    ]
    error_message = "The audit key must be quoted so YAML keeps its comment verbatim."
  }
}

run "audit_key_without_ssh_prefix_is_rejected" {
  command = plan

  variables {
    audit_ssh_public_key = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIAuditKeyOnly audit"
  }

  expect_failures = [var.audit_ssh_public_key]
}

run "audit_key_with_options_prefix_is_rejected" {
  command = plan

  variables {
    audit_ssh_public_key = "restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit"
  }

  expect_failures = [var.audit_ssh_public_key]
}

run "audit_key_with_embedded_newline_is_rejected" {
  command = plan

  variables {
    audit_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAISecondKey extra"
  }

  expect_failures = [var.audit_ssh_public_key]
}

# file() of a .pub file keeps its trailing newline; callers must trimspace() it.
run "audit_key_with_trailing_newline_is_rejected" {
  command = plan

  variables {
    audit_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit\n"
  }

  expect_failures = [var.audit_ssh_public_key]
}

run "audit_key_with_control_character_is_rejected" {
  command = plan

  variables {
    audit_ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit\u001b[0m"
  }

  expect_failures = [var.audit_ssh_public_key]
}

run "audit_key_empty_string_is_rejected" {
  command = plan

  variables {
    audit_ssh_public_key = ""
  }

  expect_failures = [var.audit_ssh_public_key]
}

# additional_ssh_authorized_keys appends kamal keys after ssh_key_resource's; the golden is
# the empty-list text, so each case states the exact lines it adds.
run "extra_keys_one_key_renders_after_ssh_key_resource_key" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example"]
  }

  assert {
    condition = local.shared_cloud_config == replace(
      file("${path.module}/../../../cloudinit/testdata/shared-v3.0.0.golden"),
      "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test\n",
      join("\n", [
        "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
        "      - 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example'",
        "",
      ])
    )
    error_message = "One extra key may only add its own quoted line under kamal's ssh_authorized_keys."
  }

  assert {
    condition = yamldecode(local.shared_cloud_config).users[1].ssh_authorized_keys == [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example",
    ]
    error_message = "kamal must keep ssh_key_resource's key first, followed by the extra key."
  }

  assert {
    condition     = length(yamldecode(local.shared_cloud_config).users) == 2 && strcontains(yamldecode(local.shared_cloud_config).write_files[2].content, "\nAllowUsers kamal\n")
    error_message = "Extra kamal keys must not add users or change AllowUsers."
  }
}

run "extra_keys_two_keys_render_in_list_order" {
  command = plan

  # The keys reach cloud-init only, never the server's ssh_keys.
  assert {
    condition     = toset(hcloud_server.server[0].ssh_keys) == toset(["1"])
    error_message = "additional_ssh_authorized_keys must never reach the server's ssh_keys."
  }

  variables {
    additional_ssh_authorized_keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example",
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABExtraKeyTwo desktop@example",
    ]
  }

  assert {
    condition = local.shared_cloud_config == replace(
      file("${path.module}/../../../cloudinit/testdata/shared-v3.0.0.golden"),
      "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test\n",
      join("\n", [
        "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
        "      - 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example'",
        "      - 'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABExtraKeyTwo desktop@example'",
        "",
      ])
    )
    error_message = "Two extra keys may only add their own quoted lines, in list order, under kamal's ssh_authorized_keys."
  }

  assert {
    condition = yamldecode(local.shared_cloud_config).users[1].ssh_authorized_keys == [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example",
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABExtraKeyTwo desktop@example",
    ]
    error_message = "kamal's keys must be ssh_key_resource's key, then the extra keys in list order."
  }
}

run "extra_keys_with_audit_key_render_both" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example"]
    audit_ssh_public_key           = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit@example"
  }

  assert {
    condition = local.shared_cloud_config == replace(
      replace(
        file("${path.module}/../../../cloudinit/testdata/shared-v3.0.0.golden"),
        "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test\n\npackages:",
        join("\n", [
          "      - ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
          "      - 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example'",
          "  - name: audit",
          "    lock_passwd: true",
          "    shell: /bin/sh",
          "    ssh_authorized_keys:",
          "      - 'restrict,command=\"/usr/local/bin/infra-audit-dispatch\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit@example'",
          "",
          "packages:",
        ])
      ),
      "      AllowUsers kamal\n",
      "      AllowUsers kamal audit\n"
    )
    error_message = "With both set, the extra kamal key must precede the audit user, and AllowUsers must name kamal and audit."
  }

  # The extra key goes to kamal only; the audit user keeps its single forced-command key.
  assert {
    condition = yamldecode(local.shared_cloud_config).users[1].ssh_authorized_keys == [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop@example",
    ]
    error_message = "kamal must carry ssh_key_resource's key and the extra key."
  }

  assert {
    condition = yamldecode(local.shared_cloud_config).users[2].ssh_authorized_keys == [
      "restrict,command=\"/usr/local/bin/infra-audit-dispatch\" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAuditKeyOnly audit@example",
    ]
    error_message = "The audit user must keep only its forced-command key."
  }
}

# A key comment with YAML-significant characters must reach authorized_keys verbatim.
run "extra_key_comment_with_quote_and_hash_stays_verbatim" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne it's #1: laptop"]
  }

  assert {
    condition = yamldecode(local.shared_cloud_config).users[1].ssh_authorized_keys == [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test",
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne it's #1: laptop",
    ]
    error_message = "Extra keys must be quoted so YAML keeps their comments verbatim."
  }
}

# nullable = false turns an explicit null into the default empty list.
run "extra_keys_null_renders_v3_0_0_text" {
  command = plan

  variables {
    additional_ssh_authorized_keys = null
  }

  assert {
    condition     = local.shared_cloud_config == file("${path.module}/../../../cloudinit/testdata/shared-v3.0.0.golden")
    error_message = "A null additional_ssh_authorized_keys must render the same text as the empty list."
  }
}

run "extra_key_without_ssh_prefix_is_rejected" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIExtraKeyOne laptop"]
  }

  expect_failures = [var.additional_ssh_authorized_keys]
}

run "extra_key_with_options_prefix_is_rejected" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop"]
  }

  expect_failures = [var.additional_ssh_authorized_keys]
}

run "extra_key_with_embedded_newline_is_rejected" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAISecondKey extra"]
  }

  expect_failures = [var.additional_ssh_authorized_keys]
}

# file() of a .pub file keeps its trailing newline; callers must trimspace() it.
run "extra_key_with_trailing_newline_is_rejected" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop\n"]
  }

  expect_failures = [var.additional_ssh_authorized_keys]
}

run "extra_key_with_control_character_is_rejected" {
  command = plan

  variables {
    additional_ssh_authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop\u001b[0m"]
  }

  expect_failures = [var.additional_ssh_authorized_keys]
}

run "extra_key_empty_string_is_rejected" {
  command = plan

  variables {
    additional_ssh_authorized_keys = [""]
  }

  expect_failures = [var.additional_ssh_authorized_keys]
}

# One bad entry rejects the whole list, wherever it sits.
run "extra_keys_valid_then_invalid_entry_is_rejected" {
  command = plan

  variables {
    additional_ssh_authorized_keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExtraKeyOne laptop",
      "not-a-key",
    ]
  }

  expect_failures = [var.additional_ssh_authorized_keys]
}
