locals {
  # Exposed as a local so the module tests can assert on the rendered text. The host runs no
  # Docker: its iptables rules drop the traffic of Incus's bridge. Debian 13 has no ntp package.
  shared_cloud_config = templatefile("${path.module}/../../../cloudinit/shared.tpl", {
    ssh_authorized_key             = var.ssh_key_resource.public_key
    additional_ssh_authorized_keys = []
    audit_ssh_public_key           = null
    install_docker                 = false
    ntp_package                    = "ntpsec"
  })

  # growpart and resize_rootfs would give the whole disk to the system partition, so both are
  # off and partition-disk.sh does the split. bootcmd runs on every boot, before the rest.
  disk_cloud_config = "#cloud-config\n${yamlencode({
    growpart      = { mode = "off" }
    resize_rootfs = false
    bootcmd       = [["bash", "-c", file("${path.module}/cloudinit/partition-disk.sh")]]
  })}"
}

resource "hcloud_server" "server" {
  name         = "${var.name}-ci-runner"
  location     = var.zone
  server_type  = var.type
  image        = "debian-13"
  ssh_keys     = [var.ssh_key_resource.id]
  firewall_ids = [module.firewall.ingress_id]

  # A larger type keeps the disk size: the storage pool would not grow with it.
  keep_disk = true

  user_data = data.cloudinit_config.server.rendered

  # No network block: a private network is where databases listen, and Hetzner's firewall does
  # not filter it.
  public_net {
    ipv4_enabled = true
    ipv6_enabled = false
  }

  lifecycle {
    # All three are set only at creation. The Hetzner API does not return ssh_keys and the
    # provider does not read public_net back into state, so an imported server would
    # otherwise plan a replacement (ssh_keys) or an update that powers it off and on
    # (public_net).
    ignore_changes = [user_data, ssh_keys, public_net]
  }
}

module "firewall" {
  source = "../firewall"
  name   = "${var.name}-ci-runner"
  rule = [
    {
      protocol   = "tcp"
      port       = 937
      source_ips = var.ssh_source_ips
    }
  ]
}

data "cloudinit_config" "server" {
  gzip          = false
  base64_encode = false

  part {
    content_type = "text/cloud-config"
    content      = local.shared_cloud_config
  }

  part {
    content_type = "text/cloud-config"
    content      = local.disk_cloud_config
    merge_type   = "list(append)+dict(recurse_array)+str()"
  }
}
