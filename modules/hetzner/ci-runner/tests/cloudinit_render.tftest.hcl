# Plan-only tests for the cloud-init this module renders: the shared text without Docker, and
# the part that splits the disk. The cloudinit provider is mocked, so the tests assert on the
# locals the module passes to the cloud-config parts.
# Needs OpenTofu 1.8+ for mock_provider.

mock_provider "hcloud" {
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
  ssh_source_ips = ["203.0.113.10/32"]
  ssh_key_resource = {
    id         = "1"
    public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnly test"
  }
}

# Every line of the golden except Docker's, and Debian's name for ntp: the hardening of the
# server modules reaches this host too.
run "shared_cloud_init_is_the_golden_without_docker" {
  command = plan

  assert {
    condition = local.shared_cloud_config == replace(
      replace(
        replace(
          replace(
            replace(
              file("${path.module}/../../../cloudinit/testdata/shared-v3.0.0.golden"),
              "      - docker\n",
              ""
            ),
            "  - docker.io\n",
            ""
          ),
          "  - ntp\n",
          "  - ntpsec\n"
        ),
        join("\n", [
          "  - path: /etc/docker/daemon.json",
          "    content: |",
          "      {",
          "        \"log-driver\": \"json-file\",",
          "        \"log-opts\": {",
          "          \"max-size\": \"10m\",",
          "          \"max-file\": \"3\"",
          "        }",
          "      }",
          "",
        ]),
        ""
      ),
      join("\n", [
        "  - wget https://github.com/bcicen/ctop/releases/download/v0.7.7/ctop-0.7.7-linux-amd64 -O /usr/local/bin/ctop",
        "  - chmod +x /usr/local/bin/ctop",
        "",
      ]),
      ""
    )
    error_message = "The shared cloud-init must be v3.0.0's without the docker group, docker.io, daemon.json and ctop, and with ntpsec."
  }

  assert {
    condition     = data.cloudinit_config.server.part[0].content == local.shared_cloud_config
    error_message = "The first cloud-config part must carry the rendered shared template."
  }
}

run "first_boot_splits_the_disk_instead_of_growing_the_system_partition" {
  command = plan

  assert {
    condition = yamldecode(local.disk_cloud_config) == {
      growpart      = { mode = "off" }
      resize_rootfs = false
      bootcmd       = [["bash", "-c", file("${path.module}/cloudinit/partition-disk.sh")]]
    }
    error_message = "Cloud-init must not grow the system partition, and must run partition-disk.sh on every boot."
  }

  assert {
    condition     = startswith(local.disk_cloud_config, "#cloud-config\n")
    error_message = "The part must start with #cloud-config."
  }

  assert {
    condition     = data.cloudinit_config.server.part[1].content == local.disk_cloud_config
    error_message = "The second cloud-config part must carry the disk split."
  }
}
