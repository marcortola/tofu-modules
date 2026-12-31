# OpenTofu Modules

Reusable OpenTofu modules for provisioning infrastructure on **Hetzner Cloud** with **Cloudflare** integration.
Roots keep their state in Cloudflare R2 ([docs/state-backend.md](docs/state-backend.md)) and run plans and
applies locally through [`tofu-local`](#tofu-local). [`ci-runner-host`](#ci-runner-host) turns a
[hetzner/ci-runner](#hetznerci-runner) server into a host of GitHub Actions runners.

## Prerequisites

- v1.14.0 and earlier: Terraform 1.3 or later; v1.15.0 and later: OpenTofu 1.10.0 or later.
  The supported optional Nix devShell pins OpenTofu (`direnv allow` or `nix develop`), but a
  compatible native installation also works. The module tests (`tofu test` in a module with
  `tests/*.tftest.hcl` files) mock their providers, so they need no credentials. The
  `cloudflare/auth` Worker tests need Node 22 or later (`node --test 'modules/cloudflare/auth/**/*.test.js'`).
- Hetzner Cloud API token
- Cloudflare provider v5 (`~> 5.30`) for the Cloudflare modules from v3.0.0; earlier versions need v4 ([Upgrading to v3.0.0](#upgrading-to-v300))
- Cloudflare API token (for the Cloudflare modules): pass it as `token`, or leave `token` unset and export `CLOUDFLARE_API_TOKEN`, which the provider reads from the environment (v1.15.0 or later; older versions require `token`)
- S3 credentials (for object storage module)

## Modules

| Module                                               | Description                                         |
|------------------------------------------------------|-----------------------------------------------------|
| [hetzner/network](#hetznernetwork)                   | VPC and subnet                                      |
| [hetzner/firewall](#hetznerfirewall)                 | Ingress firewall rules                              |
| [hetzner/server-stateful](#hetznerserver-stateful)   | Database servers with delete protection and backups |
| [hetzner/server-stateless](#hetznerserver-stateless) | Web/app servers (ephemeral)                         |
| [hetzner/ci-runner](#hetznerci-runner)               | Host of ephemeral GitHub Actions runners (v3.5.0+)  |
| [hetzner/object-storage](#hetznerobject-storage)     | S3-compatible buckets                               |
| [cloudflare/dns](#cloudflaredns)                     | DNS records                                         |
| [cloudflare/auth](#cloudflareauth)                   | Worker-based HTTP auth and noindex headers          |
| [cloudflare/redirect](#cloudflareredirect)           | Per-host 301/302 redirects via Single Redirects     |
| [cloudflare/edge](#cloudflareedge)                   | WAF rules, bot settings and SSL strict (v3.1.0+)    |
| [cloudflare/access](#cloudflareaccess)               | Access, one-time PIN and Tunnel (v3.2.0+)           |

## Complete Example

Full infrastructure setup with database, web servers, DNS, and storage:

```hcl
terraform {
  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.45"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 4.0"
    }
    minio = {
      source  = "aminueza/minio"
      version = "~> 3.44"
    }
  }
}

provider "hcloud" {
  token = var.hcloud_token
}

provider "cloudflare" {
  api_token = var.cloudflare_token
}

# SSH Key
resource "hcloud_ssh_key" "default" {
  name = "deploy-key"
  public_key = file("~/.ssh/id_rsa.pub")
}

# Network
module "network" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/network?ref=v1.0.0"

  name     = "production"
  ip_range = "10.0.0.0/8"
  zone     = "nbg1"
}

# Database Server (stateful)
module "database" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/server-stateful?ref=v1.0.0"

  name             = "postgres"
  type             = "cx32"
  zone             = "nbg1"
  instances_count  = 1
  network_id       = module.network.vpc_id
  ssh_key_resource = hcloud_ssh_key.default

  additional_firewall_rules = [
    { protocol = "tcp", port = 5432 }  # PostgreSQL
  ]
}

# Web Servers (stateless)
module "web" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/server-stateless?ref=v1.0.0"

  name             = "web"
  type             = "cx22"
  zone             = "nbg1"
  instances_count  = 2
  network_id       = module.network.vpc_id
  ssh_key_resource = hcloud_ssh_key.default
}

# DNS Records
module "dns" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/dns?ref=v1.0.0"

  token = var.cloudflare_token
  zone  = "example.com"
  name  = "production"

  records = {
    root = {
      value   = module.web.server_ips[0]
      type    = "A"
      proxied = true
    }
    www = {
      name    = "www"
      value   = module.web.server_ips[0]
      type    = "A"
      proxied = true
    }
    staging = {
      name    = "staging"
      value   = module.web.server_ips[1]
      type    = "A"
      proxied = true
    }
  }
}

# Auth Protection for Staging
module "auth" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/auth?ref=v1.0.0"

  token                = var.cloudflare_token
  zone                 = "example.com"
  name                 = "staging-protection"
  shared_auth_user     = var.staging_user
  shared_auth_password = var.staging_password

  protected_subdomains = [
    { name = "staging", auth = true, noindex = true }
  ]
}

# Object Storage
module "storage" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/object-storage?ref=v1.0.0"

  s3_access_key = var.s3_access_key
  s3_secret_key = var.s3_secret_key
  zone          = "nbg1"

  buckets = {
    assets = {
      name = "myapp-assets"
      acl  = "public-read"
    }
    backups = {
      name = "myapp-backups"
      acl  = "private"
    }
  }
}
```

## Module Reference

### hetzner/network

Creates a VPC with a /24 subnet.

```hcl
module "network" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/network?ref=v1.0.0"

  name     = "production"
  ip_range = "10.0.0.0/8"
  zone     = "nbg1"  # optional, default: nbg1
}
```

| Variable   | Required | Default | Description                         |
|------------|----------|---------|-------------------------------------|
| `name`     | yes      | -       | Name identifier                     |
| `ip_range` | yes      | -       | VPC CIDR block (e.g., "10.0.0.0/8") |
| `zone`     | no       | `nbg1`  | Hetzner datacenter                  |

| Output          | Description                         |
|-----------------|-------------------------------------|
| `vpc_id`        | Network ID (pass to server modules) |
| `vpc_subnet_id` | Subnet ID                           |

---

### hetzner/firewall

Inbound firewall. The server modules call it for their base and additional rules and
attach it to their servers.

```hcl
module "firewall" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/firewall?ref=v1.9.0"

  name = "web"

  rule = [
    { protocol = "tcp", port = 443, source_ips = ["173.245.48.0/20", "2400:cb00::/32"] },
    { protocol = "tcp", port = 937 }, # open to all
  ]

  # Optional: attach the firewall here. The server modules attach it through
  # hcloud_server.firewall_ids instead and pass no apply_to.
  apply_to = [
    { server = hcloud_server.web.id },
    { label_selector = "role=web" },
  ]
}
```

| Variable   | Required | Default | Description                               |
|------------|----------|---------|-------------------------------------------|
| `name`     | yes      | -       | Name identifier                           |
| `rule`     | yes      | -       | Inbound rules (see below)                 |
| `apply_to` | no       | `[]`    | Servers to attach the firewall to (below) |

Rule fields:

- `protocol` (required): `tcp` or `udp`
- `port` (required): port number
- `source_ips` (optional, default `["0.0.0.0/0", "::/0"]`): CIDR blocks allowed to
  connect; it must not be empty, and a single address needs a prefix such as `/32`.
  Each entry must be a network address in canonical form: no host bits set
  (`10.0.0.0/24`, not `10.0.0.5/24`) and IPv6 in lower case with zeros compressed
  (`2001:db8::/32`, not `2001:DB8:0::/32`), the form OpenTofu's `cidrhost` prints.
  Hetzner Cloud firewalls filter only public interfaces, so list public addresses.
  Requires v1.9.0 or later; older versions silently ignore `source_ips` and open the
  port to all addresses.

`apply_to` entries take exactly one of:

- `server`: a server ID
- `label_selector`: a label selector, such as `role=web`

| Output       | Description                                    |
|--------------|------------------------------------------------|
| `ingress_id` | Firewall ID (pass to `hcloud_server`)          |
| `rules`      | Rendered inbound rules, including `source_ips` |

---

### hetzner/server-stateful

Database/stateful servers with delete protection and automatic backups enabled.

```hcl
module "database" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/server-stateful?ref=v1.14.0"

  name       = "postgres"
  type       = "cx32"
  network_id = module.network.vpc_id
  ssh_key_resource = hcloud_ssh_key.default

  # Optional
  zone            = "nbg1"
  instances_count = 1
  os              = "ubuntu-24.04"
  enable_backups  = true

  # Optional audit account for new servers (requires v1.11.0 or later).
  audit_ssh_public_key = trimspace(file("~/.ssh/audit.pub"))

  # Optional extra kamal keys for new servers (requires v1.14.0 or later).
  additional_ssh_authorized_keys = [trimspace(file("~/.ssh/id_ed25519.pub"))]

  # source_ips requires v1.9.0 or later; older versions silently ignore it and
  # open the port to all addresses.
  additional_firewall_rules = [
    { protocol = "tcp", port = 5432, source_ips = ["203.0.113.10/32"] }, # PostgreSQL, admin IP only
    { protocol = "tcp", port = 6379 }                                    # Redis, open to all
  ]
}
```

| Variable                         | Required | Default        | Description                          |
|----------------------------------|----------|----------------|--------------------------------------|
| `name`                           | yes      | -              | Name identifier                      |
| `type`                           | yes      | -              | Server type (cx22, cx32, cx42, etc.) |
| `network_id`                     | yes      | -              | VPC ID from network module           |
| `ssh_key_resource`               | yes      | -              | hcloud_ssh_key resource              |
| `zone`                           | no       | `nbg1`         | Datacenter                           |
| `instances_count`                | no       | `1`            | Number of servers                    |
| `os`                             | no       | `ubuntu-24.04` | OS image                             |
| `enable_backups`                 | no       | `true`         | Enable Hetzner backups               |
| `additional_firewall_rules`      | no       | `[]`           | Extra rules to open (see below)      |
| `audit_ssh_public_key`           | no       | `null`         | Audit account key (see below)        |
| `additional_ssh_authorized_keys` | no       | `[]`           | Extra kamal keys (see below)         |

| Output               | Description                       |
|----------------------|-----------------------------------|
| `server_ips`         | List of public IPv4 addresses     |
| `server_private_ips` | List of private network addresses |

**Notes:**

- Delete and rebuild protection enabled
- Lifecycle `prevent_destroy` is set
- Base firewall opens port 937 (SSH) to all addresses
- Each `additional_firewall_rules` entry takes `protocol`, `port` and an optional
  `source_ips` list of CIDR blocks (see [hetzner/firewall](#hetznerfirewall)); without
  `source_ips` the rule accepts `0.0.0.0/0` and `::/0`. `source_ips` requires v1.9.0
  or later: older versions silently ignore it and open the port to all addresses.
- `audit_ssh_public_key` adds a locked `audit` account to cloud-init (see
  [Audit account](#audit-account)); it only affects newly created servers, since
  `user_data` is in `ignore_changes`
- `additional_ssh_authorized_keys` adds keys for `kamal` after `ssh_key_resource`'s key
  through cloud-init only (see [Extra kamal keys](#extra-kamal-keys)); it only affects
  newly created servers, since `user_data` is in `ignore_changes`
- Cloud-init writes `/etc/docker/daemon.json` with json-file log rotation (v3.0.0 or later;
  see [Docker log rotation](#docker-log-rotation)); it only reaches newly created servers,
  since `user_data` is in `ignore_changes`
- `ssh_key_resource` only takes effect on newly created servers, both as the server's
  Hetzner `ssh_keys` entry (root's key; root cannot log in) and as `kamal`'s cloud-init key.
  `ssh_keys` is in `ignore_changes` (v1.15.0 or later) because the Hetzner API does not
  return it, so an imported server would otherwise plan a replacement. Changing the key no
  longer touches existing servers: rotate `kamal`'s key on them by hand
- `public_net` (IPv4 on, IPv6 off) is in `ignore_changes` (v1.15.0 or later): the hcloud
  provider does not read it back into state, so an imported server would otherwise plan
  an in-place update that powers the server off and on

---

### hetzner/server-stateless

Web/application servers designed for ephemeral workloads.

```hcl
module "web" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/server-stateless?ref=v1.14.0"

  name       = "web"
  type       = "cx22"
  network_id = module.network.vpc_id
  ssh_key_resource = hcloud_ssh_key.default

  # Optional
  zone            = "nbg1"
  instances_count = 3
  prevent_destroy = false

  # Optional audit account for new servers (requires v1.11.0 or later).
  audit_ssh_public_key = trimspace(file("~/.ssh/audit.pub"))

  # Optional extra kamal keys for new servers (requires v1.14.0 or later).
  additional_ssh_authorized_keys = [trimspace(file("~/.ssh/id_ed25519.pub"))]

  # Accept HTTP and HTTPS only from these CIDR blocks (default: all addresses).
  # Port 937 (SSH) stays open to all. web_source_ips and per-rule source_ips
  # require v1.9.0 or later; older versions reject web_source_ips but silently
  # ignore per-rule source_ips, which opens that port to all addresses.
  web_source_ips = [
    "173.245.48.0/20", # Cloudflare ranges, abridged
    "2400:cb00::/32",
    "203.0.113.10/32", # monitoring
  ]

  additional_firewall_rules = [
    { protocol = "tcp", port = 9100, source_ips = ["203.0.113.20/32"] }, # node exporter, monitoring host
  ]
}
```

A server that serves no web traffic, such as a background worker, can drop ports
80 and 443 so its firewall holds only SSH plus its additional rules
(`enable_web_ports` requires v1.12.0 or later; older versions reject it):

```hcl
module "worker" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/server-stateless?ref=v1.12.0"

  name       = "worker"
  type       = "cx22"
  network_id = module.network.vpc_id
  ssh_key_resource = hcloud_ssh_key.default

  # Firewall: port 937 (SSH) from all addresses, then the rules below.
  enable_web_ports = false

  additional_firewall_rules = [
    { protocol = "tcp", port = 9100, source_ips = ["203.0.113.20/32"] }, # node exporter, monitoring host
  ]
}
```

| Variable                         | Required | Default                  | Description                                  |
|----------------------------------|----------|--------------------------|----------------------------------------------|
| `name`                           | yes      | -                        | Name identifier                              |
| `type`                           | yes      | -                        | Server type                                  |
| `network_id`                     | yes      | -                        | VPC ID from network module                   |
| `ssh_key_resource`               | yes      | -                        | hcloud_ssh_key resource                      |
| `zone`                           | no       | `nbg1`                   | Datacenter                                   |
| `instances_count`                | no       | `1`                      | Number of servers                            |
| `os`                             | no       | `ubuntu-24.04`           | OS image                                     |
| `prevent_destroy`                | no       | `false`                  | Enable delete protection                     |
| `enable_web_ports`               | no       | `true`                   | Open ports 80 and 443 (see below)            |
| `web_source_ips`                 | no       | `["0.0.0.0/0", "::/0"]`  | CIDR blocks allowed on ports 80 and 443      |
| `additional_firewall_rules`      | no       | `[]`                     | Extra rules to open (see below)              |
| `audit_ssh_public_key`           | no       | `null`                   | Audit account key (see below)                |
| `additional_ssh_authorized_keys` | no       | `[]`                     | Extra kamal keys (see below)                 |

| Output               | Description                       |
|----------------------|-----------------------------------|
| `server_ips`         | List of public IPv4 addresses     |
| `server_private_ips` | List of private network addresses |

**Notes:**

- No automatic backups (unlike stateful)
- Base firewall opens ports 80 and 443 to `web_source_ips` (all addresses by default)
  and port 937 (SSH) to all addresses
- `enable_web_ports = false` omits the 80 and 443 rules and ignores `web_source_ips`;
  the firewall then holds port 937 (SSH, all addresses) followed by
  `additional_firewall_rules`. The default renders the same rules as v1.11.0
- Each `additional_firewall_rules` entry takes `protocol`, `port` and an optional
  `source_ips` list of CIDR blocks (see [hetzner/firewall](#hetznerfirewall)); without
  `source_ips` the rule accepts `0.0.0.0/0` and `::/0`. `source_ips` requires v1.9.0
  or later: older versions silently ignore it and open the port to all addresses.
- `audit_ssh_public_key` adds a locked `audit` account to cloud-init (see
  [Audit account](#audit-account)); it only affects newly created servers, since
  `user_data` is in `ignore_changes`
- `additional_ssh_authorized_keys` adds keys for `kamal` after `ssh_key_resource`'s key
  through cloud-init only (see [Extra kamal keys](#extra-kamal-keys)); it only affects
  newly created servers, since `user_data` is in `ignore_changes`
- Cloud-init writes `/etc/docker/daemon.json` with json-file log rotation (v3.0.0 or later;
  see [Docker log rotation](#docker-log-rotation)); it only reaches newly created servers,
  since `user_data` is in `ignore_changes`
- `ssh_key_resource` only takes effect on newly created servers, both as the server's
  Hetzner `ssh_keys` entry (root's key; root cannot log in) and as `kamal`'s cloud-init key.
  `ssh_keys` is in `ignore_changes` (v1.15.0 or later) because the Hetzner API does not
  return it, so an imported server would otherwise plan a replacement. Changing the key no
  longer touches existing servers: rotate `kamal`'s key on them by hand, or recreate a
  stateless server with `tofu apply -replace` (with `prevent_destroy = false`)
- `public_net` (IPv4 on, IPv6 off) is in `ignore_changes` (v1.15.0 or later): the hcloud
  provider does not read it back into state, so an imported server would otherwise plan
  an in-place update that powers the server off and on

---

### hetzner/ci-runner

A Debian 13 server for ephemeral GitHub Actions runners, v3.5.0 or later. The module creates the
server, splits its disk and closes it to everything but SSH;
[`ci-runner-host`](#ci-runner-host) then installs what runs the jobs.

```hcl
module "ci_runner" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/ci-runner?ref=v3.5.0"

  name             = "acme"
  type             = "cpx32"
  ssh_key_resource = hcloud_ssh_key.default
  ssh_source_ips   = ["203.0.113.10/32"]

  # Optional
  zone = "nbg1"
}
```

| Variable           | Required | Default | Description                                               |
|--------------------|----------|---------|-----------------------------------------------------------|
| `name`             | yes      | -       | Name identifier; the server is `<name>-ci-runner`         |
| `type`             | yes      | -       | Server type (x86), with a disk larger than 80 GB          |
| `ssh_key_resource` | yes      | -       | hcloud_ssh_key resource, authorized for `kamal`           |
| `ssh_source_ips`   | yes      | -       | CIDR blocks allowed on port 937 (SSH), the only open port |
| `zone`             | no       | `nbg1`  | Datacenter                                                |

| Output      | Description         |
|-------------|---------------------|
| `server_ip` | Public IPv4 address |

**Notes:**

- The server has a public address and no private network, and the module offers no way to add
  one: a job runs whatever its workflow says, and a private network is where databases listen
- It shares the user, SSH, IPv6 and update settings of [Server Configuration](#server-configuration)
  with the other servers, but installs no Docker, whose iptables rules would drop the traffic of
  the jobs' containers. Each job has a Docker of its own
- There are no backups and no delete protection: everything on the server can be built again
- `user_data`, `ssh_keys` and `public_net` are in `ignore_changes`, so a new cloud-init or key
  only reaches newly created servers
- A larger `type` keeps the disk's size (`keep_disk`). For more disk, create another server

**How first boot splits the disk:** cloud-init runs
[partition-disk.sh](modules/hetzner/ci-runner/cloudinit/partition-disk.sh), with cloud-init's own
growth of the system partition turned off. The script makes the system partition 40 GB and the
rest of the disk one empty partition, labelled `ci-runner-incus`, which `ci-runner-host` gives to
Incus as an LVM storage pool. Each job's container gets a file system of a fixed size in that
pool, so a job that fills its disk stops alone. Hetzner's image grows the system partition over
the whole disk before cloud-init starts, but not its file system, so the script can still shrink
the partition back to 40 GB.

**Why it is safe to run again:** cloud-init runs the script on every boot. It never shrinks a file
system, and never moves or formats a partition. It looks for the label first, so a disk already
split is left as it is, and a first boot cut halfway is completed by the next. When the system's
file system is already larger than 40 GB, it changes nothing and says so in cloud-init's log, and
`ci-runner-host` refuses the server.

---

### hetzner/object-storage

S3-compatible object storage buckets, each with an optional bucket policy and CORS rules.
The module configures the `aminueza/minio` provider (3.44 or later) with
`s3_compat_mode = true`, which the provider requires on non-MinIO backends.

```hcl
module "storage" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/object-storage?ref=v1.10.0"

  s3_access_key = var.s3_access_key
  s3_secret_key = var.s3_secret_key
  zone          = "nbg1"

  buckets = {
    public_assets = {
      name = "myapp-public"
      acl  = "public-read"
    }
    private_data = {
      name = "myapp-private"
      acl  = "private"
    }
    # Objects readable by URL, bucket not listable, browser uploads from the app.
    uploads = {
      name = "myapp-uploads"
      policy = jsonencode({
        Version = "2012-10-17"
        Statement = [{
          Effect    = "Allow"
          Principal = { AWS = ["*"] }
          Action    = ["s3:GetObject"]
          Resource  = ["arn:aws:s3:::myapp-uploads/*"]
        }]
      })
      cors_rules = [{
        allowed_origins = ["https://app.example.com"]
        allowed_methods = ["PUT"]
        allowed_headers = ["content-type"]
      }]
    }
  }
}
```

| Variable        | Required | Default | Description                           |
|-----------------|----------|---------|---------------------------------------|
| `s3_access_key` | yes      | -       | S3 access key                         |
| `s3_secret_key` | yes      | -       | S3 secret key                         |
| `buckets`       | yes      | -       | Map of bucket definitions (see below) |
| `zone`          | no       | `nbg1`  | Object storage region                 |

Bucket fields:

- `name` (required): bucket name
- `acl` (optional, default `private`): `private`, `public-read` or `public-read-write`.
  The provider's `acl` is not an S3 ACL but a canned bucket policy: `public-read` writes
  one that also grants `s3:ListBucket`, so anyone can list the bucket's objects.
- `policy` (optional): bucket policy as a JSON object, such as the output of
  `jsonencode()`. It requires `acl = "private"`, because any other `acl` writes the same
  bucket policy. Use it for access `acl` cannot express, such as `s3:GetObject` without
  `s3:ListBucket`.
- `cors_rules` (optional, default `[]`): CORS rules, each with `allowed_origins` and
  `allowed_methods` (`GET`, `PUT`, `POST`, `DELETE`, `HEAD`) and optional
  `allowed_headers`, `expose_headers` and `max_age_seconds`.

`policy` and `cors_rules` require v1.10.0 or later; older versions silently ignore them.

| Output               | Description                              |
|----------------------|------------------------------------------|
| `bucket_names`       | Map of bucket names                      |
| `bucket_urls`        | Map of bucket domain URLs                |
| `public_bucket_urls` | URLs for public buckets by `acl` (below) |
| `endpoint`           | S3 endpoint URL                          |

`public_bucket_urls` lists only `public-read` and `public-read-write` buckets: a bucket
made public by its `policy` keeps `acl = "private"` and is not included.

---

### cloudflare/dns

DNS record management.

```hcl
module "dns" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/dns?ref=v1.0.0"

  token = var.cloudflare_token
  zone  = "example.com"
  name  = "production"

  records = {
    root = {
      value   = "1.2.3.4"
      type    = "A"
      proxied = true
    }
    www = {
      name    = "www"
      value   = "1.2.3.4"
      type    = "CNAME"
      proxied = true
    }
    mail = {
      name     = "mail"
      value    = "mail.provider.com"
      type     = "MX"
      priority = 10
    }
  }
}
```

| Variable  | Required | Default | Description          |
|-----------|----------|---------|----------------------|
| `token`   | no       | `null`  | Cloudflare API token; `null` reads `CLOUDFLARE_API_TOKEN` |
| `zone`    | yes      | -       | Domain name          |
| `name`    | yes      | -       | Resource identifier  |
| `records` | yes      | -       | Map of DNS records   |

Record fields:

- `value` (required): Record value
- `type` (required): A, AAAA, CNAME, MX, TXT, etc.
- `name` (optional): `@` (the default) or the zone name for the apex, a short or multi-label name relative to the
  zone (`www`, `_dmarc.mail`), or a fully qualified name under the zone (`app.example.com`). The module plans the
  fully qualified name Cloudflare stores.
- `proxied` (optional): Enable Cloudflare proxy
- `ttl` (optional): Time-to-live in seconds, default `1` (automatic)
- `priority` (optional): For MX/SRV records

---

### cloudflare/auth

HTTP Basic Auth and/or noindex headers via Cloudflare Workers, which also redirect http to https and send HSTS.

```hcl
module "auth" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/auth?ref=v1.0.0"

  token                = var.cloudflare_token
  zone                 = "example.com"
  name                 = "staging-auth"
  shared_auth_user     = var.auth_user
  shared_auth_password = var.auth_password

  protected_subdomains = [
    { name = "staging", auth = true, noindex = true }, # Full protection
    { name = "dev", auth = true, noindex = false }, # Auth only
    { name = "preview", auth = false, noindex = true }   # Noindex only
  ]
}
```

| Variable               | Required | Default | Description                   |
|------------------------|----------|---------|-------------------------------|
| `token`                | no       | `null`  | Cloudflare API token; `null` reads `CLOUDFLARE_API_TOKEN` |
| `zone`                 | yes      | -       | Domain name                   |
| `name`                 | yes      | -       | Resource identifier           |
| `shared_auth_user`     | yes      | -       | HTTP Basic Auth username      |
| `shared_auth_password` | yes      | -       | HTTP Basic Auth password      |
| `protected_subdomains` | yes      | -       | List of subdomains to protect |

Subdomain options:

- `name` (required): Subdomain name
- `auth` (optional, default: true): Enable HTTP Basic Auth
- `noindex` (optional, default: true): Add X-Robots-Tag noindex header
- `key` (optional, default: the entry's list index, v3.6.0 or later): Key of the entry's route in the state

**Notes:**

- Each route is keyed by its entry's list index unless the entry sets `key`, so removing an entry shifts every
  later entry onto another route, and the plan rewrites each of their patterns. To remove one, give every later
  entry its current route key as `key`, its `key` or, when it sets none, its index (the fourth of five leaving:
  `key = "4"` on the fifth); the plan then destroys only the removed entry's route. No two entries may share a
  route key, so an entry appended after keyed ones may need its own `key`. A key holds no whitespace.
- Three worker scripts are deployed based on auth/noindex combinations. Each handles a request in this order:
  1. A path starting with `/.well-known/` goes to the origin over http or https, with no auth, no redirect and no
     `X-Robots-Tag`. This keeps ACME HTTP-01 issuance and renewal working when the origin obtains its own certificate,
     because the challenge arrives over plain http. Only the path is matched, so `.well-known` in a query string does
     not skip auth.
  2. Any other `http://` request is redirected to the same URL on `https://`, with host, path and query kept and any
     port dropped: `301` for `GET` and `HEAD`, `308` for every other method. The redirect happens before basic auth,
     so the Worker never asks for credentials over plain http and HSTS keeps later visits on https. A browser that
     saved credentials for an `http://` name before v1.13.0 may still send them once before it is redirected.
  3. Basic auth and/or the `X-Robots-Tag: noindex, nofollow` header, as configured for the subdomain. A malformed
     `Authorization: Basic` header answers `401`.
- Every https response, the `401` included, carries `Strict-Transport-Security: max-age=31536000` (no
  `includeSubDomains`, no `preload`). If the origin already sends `Strict-Transport-Security`, its value is kept. Http
  responses, redirects included, never carry it, and protocol switches (`101`, WebSockets) pass through unchanged.
- From v1.13.0, every protected name must have an edge certificate, because http is redirected to https. Universal
  SSL covers the zone apex and first-level subdomains only, so a `name` containing a dot (such as `app.staging`) needs
  an Advanced or custom certificate, or its https URL fails.

---

### cloudflare/redirect

Per-host URL redirects implemented as a Cloudflare **Single Redirects** ruleset (`http_request_dynamic_redirect` phase, zone-scoped). Use this to retire a domain by 301-ing some or all of its hosts to a replacement, preserving path and query string. Each map entry produces one rule inside a single ruleset.

```hcl
module "redirect" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/redirect?ref=v1.6.0"

  token = var.cloudflare_token
  zone  = "old-domain.com"
  name  = "old-domain"

  rules = {
    apex = {
      source_host = "@"
      target_url  = "https://new-domain.com"
    }
    www = {
      source_host = "www"
      target_url  = "https://new-domain.com"
    }
    clubs = {
      source_host = "clubs"
      target_url  = "https://clubs.new-domain.com"
    }
    api = {
      source_host     = "api"
      target_url      = "https://api.new-domain.com"
      placeholder_dns = true # host has no real origin; module creates the proxied record
    }
  }
}
```

| Variable  | Required | Default | Description                                |
|-----------|----------|---------|--------------------------------------------|
| `token`   | no       | `null`  | Cloudflare API token; `null` reads `CLOUDFLARE_API_TOKEN` |
| `zone`    | yes      | -       | Source domain (the one to redirect from)   |
| `name`    | yes      | -       | Resource identifier                        |
| `rules`   | no       | `{}`    | Map of redirect rules                      |

Rule fields:

- `source_host` (required): subdomain label (e.g. `www`) or `@` for the apex
- `target_url` (required): absolute destination URL (e.g. `https://new-domain.com`)
- `preserve_path` (optional, default `true`): append the original path to `target_url`
- `preserve_query` (optional, default `true`): forward the original query string
- `status_code` (optional, default `301`): HTTP redirect status (301, 302, 307, 308)
- `placeholder_dns` (optional, default `false`): when `true`, the module creates a proxied A record for `source_host` pointing at `192.0.2.1`, so the redirect fires for a host with no real origin (see notes). Leave `false` for any host that already resolves to a real origin — otherwise the placeholder collides with the existing record.

**Notes:**

- Cloudflare allows only **one ruleset per zone per phase** — do not instantiate this module twice against the same `zone`.
- The host must be **proxied** (orange-cloud) at the DNS layer for the redirect to fire. A Dynamic Redirect rule only acts on traffic Cloudflare actually proxies. For a host with no real origin, set `placeholder_dns = true` and the module creates a proxied A record at `192.0.2.1` (RFC 5737 TEST-NET) for you — unroutable, never contacted, but enough to route the request through the edge where the redirect short-circuits it. (Equivalently you can create that record yourself in the `cloudflare/dns` module and leave `placeholder_dns = false`.)
- Using `placeholder_dns = true` requires the API token to also hold **`Zone → DNS → Edit`** on the source zone, in addition to the Single Redirect permission below.
- Do not set `placeholder_dns = true` for `source_host = "@"` (apex) when the zone already has an apex record — the placeholder will collide with it.
- The rule fires before origin: no backend is contacted.
- Use `preserve_path = false` together with a fully-qualified `target_url` (e.g. `https://new-domain.com/welcome`) when you want every request on the source host to land on a fixed path.
- **Required Cloudflare API token permission:** `Zone → Single Redirect → Edit` on the source zone, with Zone Resources scoped to include that zone. Without it, `tofu apply` fails with `request is not authorized`. (`Zone → Config Rules`, `Zone → Transform Rules`, and `Zone → WAF` permissions do NOT cover the `http_request_dynamic_redirect` phase used by this module.)

---

### cloudflare/edge

A zone's edge protection (v3.1.0 or later): the Cloudflare Free Managed Ruleset, a custom rule that
skips the remaining custom rules, the rate limits and the managed rules on the ACME HTTP-01
challenge path over plain HTTP (v3.3.0 or later), up to four custom WAF rules of
the caller (a country allow-list, a country block-list (v3.4.0 or later), each on all or some of
the hostnames, an optional block on verified bots, and method and path rules), the zone's bot
settings, and the SSL mode Full (strict).

```hcl
module "edge" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/edge?ref=v3.4.0"

  zone              = "example.com"
  name              = "example"
  hostnames         = ["app.example.com", "api.example.com"]
  allowed_countries = ["ES", "PT"]

  request_rules = {
    api = {
      hostnames             = ["api.example.com"]
      allowed_methods       = ["GET", "HEAD", "POST", "OPTIONS"]
      blocked_paths         = ["/metrics", "/metrics/"]
      blocked_path_prefixes = ["/admin/"]
    }
  }
}
```

Different country rules per name (v3.4.0 or later): the admin and staging names admit three
countries, the app admits every country but those it blocks, and an uptime monitor abroad still
reaches each health route. The request rule covers all three names.

```hcl
module "edge" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/edge?ref=v3.4.0"

  zone      = "example.com"
  name      = "example"
  hostnames = ["admin.example.com", "app.example.com", "staging.example.com"]

  allowed_countries           = ["ES", "DE", "NL"]
  allowed_countries_hostnames = ["admin.example.com", "staging.example.com"]
  blocked_countries           = ["CN", "RU"]
  blocked_countries_hostnames = ["app.example.com"]
  country_exempt_paths        = ["/health", "/api/v1/health"]

  request_rules = {
    surface = {
      allowed_methods = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]
      blocked_paths   = ["/metrics", "/metrics/"]
    }
  }
}
```

| Variable                      | Required | Default   | Description                                       |
|-------------------------------|----------|-----------|---------------------------------------------------|
| `token`                       | no       | `null`    | API token; `null` reads `CLOUDFLARE_API_TOKEN`    |
| `zone`                        | yes      | -         | Zone name                                         |
| `name`                        | yes      | -         | Resource identifier, starts the rulesets' names   |
| `hostnames`                   | no       | `[]`      | Hosts caller rules cover; `[]` is every host      |
| `allowed_countries`           | no       | `[]`      | ISO codes allowed; `[]` adds no allow rule        |
| `allowed_countries_hostnames` | no       | `null`    | Hosts the allow rule covers; `null`: `hostnames`  |
| `blocked_countries`           | no       | `[]`      | ISO codes blocked; `[]` adds no block rule        |
| `blocked_countries_hostnames` | no       | `null`    | Hosts the block rule covers; `null`: `hostnames`  |
| `country_exempt_paths`        | no       | `[]`      | Path prefixes both country rules spare            |
| `block_verified_bots`         | no       | `false`   | Block verified bots, search crawlers among them   |
| `request_rules`               | no       | `{}`      | Method and path rules, one custom rule each       |
| `managed_ruleset_id`          | no       | Free      | Managed ruleset id; default: the Free one         |
| `ai_bots_protection`          | no       | `"block"` | `block`, `disabled` or `only_on_ad_pages`         |
| `fight_mode`                  | no       | `false`   | Bot Fight Mode                                    |
| `is_robots_txt_managed`       | no       | `false`   | Cloudflare's managed robots.txt                   |
| `manage_ssl`                  | no       | `true`    | Set the zone's SSL mode to Full (strict)          |

Request rule fields, each rule needing at least one of the first three. A rule's key (lower-case
letters, digits and underscores) names its ref, `request_<key>`. Paths start with `/`, are lower
case and hold none of `&`, `<`, `>`, `"` and `\`.

- `allowed_methods` (optional): block every method not in this list (upper case, e.g. `GET`)
- `blocked_paths` (optional): block these exact paths, compared in lowercase; a path with and
  without its trailing slash is two entries
- `blocked_path_prefixes` (optional): block every path starting with one of these, compared in
  lowercase
- `hostnames` (optional): the hosts this rule covers instead of the module's `hostnames`, each one
  of them when those are set

| Output                  | Description                                       |
|-------------------------|---------------------------------------------------|
| `custom_entrypoint_id`  | Custom entrypoint id                              |
| `managed_entrypoint_id` | Managed entrypoint id                             |

**Notes:**

- The custom rules, in this order; the caller's (items 2 to 5) each answer 403 at the edge:
  1. `acme_challenge_skip` (v3.3.0 or later), the hardening playbook's Step 2 skip (v5.7.0): a
     plain-HTTP request (`not ssl`) whose path starts with `/.well-known/acme-challenge/`, on any
     hostname of the zone whatever `hostnames` holds, skips the remaining custom rules
     (`ruleset = "current"`), the rate limiting rules (`http_ratelimit`) and the managed rules
     (`http_request_firewall_managed`), and each match is logged. HTTP-01 validation always
     starts on port 80 (RFC 8555, section 8.3), so an HTTPS request on that path stays under the
     managed rules and rate limits. A proxied kamal-proxy name renews its Let's Encrypt
     certificate over HTTP-01 only if nothing earlier answers that path:
     - a redirect to HTTPS (Always Use HTTPS, or a redirect rule not sparing the path) runs before
       this rule; the validator follows it, and that HTTPS request is outside this rule, so the
       managed rules and rate limits apply to it and, under Full (strict), the origin needs a
       certificate already, which a first issuance lacks;
     - an Access application on the name runs after the skipped phases and needs its own bypass
       for the path;
     - Browser Integrity Check, Security Level and User Agent Blocking are not skipped;
     - Bot Fight Mode cannot be skipped and Workers are outside the phases a rule skips, so keep
       `fight_mode` off and no Worker on the path;
     - a Free zone has no Super Bot Fight Mode; on a Pro or higher zone it still applies to the
       path, so do not set it to challenge or block definitely automated traffic or verified bots.

     Check it with `curl -i http://<name>/.well-known/acme-challenge/probe`, which reaches the
     origin and gets its 404.
  2. `allowed_countries`: blocks every country outside `allowed_countries`, except the ACME HTTP-01
     challenge path (`/.well-known/acme-challenge/`), since Let's Encrypt validates from several
     countries, and the country-exempt paths (below).
  3. `blocked_countries` (v3.4.0 or later), only with `blocked_countries` set: blocks the countries
     it lists, except the ACME challenge path and the country-exempt paths. A country cannot be in
     both lists.
  4. `verified_bots`, only with `block_verified_bots` on: blocks Cloudflare's verified bots
     (`cf.client.bot`), which include search engine crawlers, link previews, uptime monitors and
     webhook senders, except the ACME challenge path, in case a CA's validator is ever listed as
     one.
  5. `request_<key>`, one per `request_rules` entry in key order: blocks a request whose method is
     outside `allowed_methods`, or whose lowercase path is in `blocked_paths` or starts with one of
     `blocked_path_prefixes`, except the ACME challenge path, so an HTTP-01 renewal still reaches
     the origin.
     From v3.1.1, it also spares Cloudflare's own endpoints under `/cdn-cgi/`, where a challenge
     loads its scripts and posts its answers (`/cdn-cgi/challenge-platform/`) and Web Analytics
     reports (`/cdn-cgi/rum`). An entry of `blocked_paths` or `blocked_path_prefixes` under
     `/cdn-cgi/` has no effect.

  With `hostnames` set, every caller rule is limited to those hostnames (`http.host in {...}`), or
  to the subset its own hostnames name.
  From v3.4.0, `allowed_countries_hostnames` and `blocked_countries_hostnames` limit each country
  rule to some names; `null`, the default, leaves it on the module's `hostnames`. Each name must be
  one of `hostnames` when those are set, so every caller rule stays within them; with `hostnames`
  empty, a scoped rule covers the names it lists, as a request rule's `hostnames` does. A scope
  needs its country list, and an empty scope is rejected. Both country rules also spare each
  `country_exempt_paths` prefix (a health route an uptime monitor abroad probes, for example),
  compared as written, case included, so `/health` also spares `/healthz` and `/health/deep`; a
  prefix starts with `/`, is more than `/` and holds none of `&`, `<`, `>`, `"` and `\`. A path
  holding `..` gets no exemption: the prefix is compared with the path Cloudflare's URL
  normalization leaves, which removes plain dot segments (`/health/../admin` becomes `/admin`) and
  decodes `%2E`, but keeps `%2F` encoded and does not read `..;` as a dot segment, so
  `/health%2F..%2Fadmin` or `/health/..;/admin` would start with `/health` while an origin that
  decodes them serves `/admin`. That normalization runs only while the zone's Normalize incoming
  URLs setting is on, the default, which the module does not manage; keep it on, or `%2E%2E`
  passes the `..` refusal. The ACME challenge path's exception keeps its plain prefix match on
  every caller rule, with the same weakness. The exemption lifts the country rules only: the bot
  and request rules and the managed ruleset still apply to those paths. Both country rules keep
  `/cdn-cgi/` closed: a visitor they match is denied whether or not a challenge comes first.
  From v3.3.0 the custom entrypoint always exists, since the skip rule always applies: on a zone
  whose call has no caller rule, the upgrade creates it, so check the phase's entrypoint first (see
  the entrypoint note below). A `moved` block takes the state of `cloudflare_ruleset.custom[0]`
  to `cloudflare_ruleset.custom`, so a zone that had caller rules gets an in-place update.
- Call the module once per zone: a second call against the same `zone` fails on the entrypoints,
  and both calls would write the zone's single bot settings resource. Use
  `request_rules[*].hostnames`, `allowed_countries_hostnames` and `blocked_countries_hostnames` for
  rules that differ per host.
- A Free zone runs at most five custom rules and no regular expressions. From v3.3.0 the inputs are
  rejected when the caller's rules add up to more than four, since the skip rule takes the fifth
  (before v3.3.0, more than five). Each country rule counts as one, the block rule too from v3.4.0:
  1 (`allowed_countries` set) + 1 (`blocked_countries` set) + 1 (`block_verified_bots` on) + one per
  `request_rules` entry must be at most 4, and 1 skip rule + 4 = 5. Both country rules and the bot
  rule leave room for one request rule.
- The managed ruleset runs on every request of the zone, whatever `hostnames` holds. A paid plan can
  pass another managed ruleset's id as `managed_ruleset_id`.
- A zone holds one entrypoint ruleset per phase. If WAF custom rules were ever made in the dashboard
  (`Security > WAF > Custom rules`), or a managed ruleset was deployed there, that phase's
  entrypoint exists and creating the module's fails mid-apply. Check each before the first apply
  (a 404 means none):
  `GET /zones/<zone id>/rulesets/phases/http_request_firewall_custom/entrypoint` and
  `GET /zones/<zone id>/rulesets/phases/http_request_firewall_managed/entrypoint`. Import one that
  exists with an `import` block, `to = module.edge.cloudflare_ruleset.custom` (`custom[0]` before
  v3.3.0) or `to = module.edge.cloudflare_ruleset.managed` (`edge` being the example's module
  label), `id = "zones/<zone id>/<ruleset id>"`. The module then owns every rule of that phase. The
  rulesets are named `<name> firewall custom` and `<name> firewall managed`, and the provider
  replaces a ruleset whose name changes: an imported entrypoint with another name is deleted and
  created again on the first apply, which leaves its phase without rules for that moment.
- Bot settings: `ai_bots_protection` (Cloudflare's rule against AI scrapers and crawlers),
  `fight_mode` (Bot Fight Mode) and `is_robots_txt_managed` apply to the whole zone. Bot Fight Mode
  is off by default: no rule can skip it, and it challenges scripted API clients. The settings the
  dashboard owns, such as `enable_js`, which a Free zone cannot turn off, are in `ignore_changes`.
  `is_robots_txt_managed` (v3.5.0 or later; Cloudflare's managed robots.txt) is `false` by default,
  as before, so the first apply and every later plan turn a zone's managed robots.txt off unless it
  is `true`. Provider v5 defaults `ai_bots_migration_opt_out` to `false`, so a plan turns it back
  off when Cloudflare sets it. Destroying the module changes no bot setting: the provider deletes
  none.
- SSL: Full (strict) makes Cloudflare verify the origin's certificate against the requested name, so
  every proxied hostname of the zone needs a valid origin certificate, or it answers 526. Set
  `manage_ssl = false` for a zone whose SSL setting another root manages. Provider v5 deletes no
  zone setting, so destroying the module or turning `manage_ssl` off leaves the zone at strict.
- **Required Cloudflare API token permissions**, on the zone: `Zone → Zone → Read`,
  `Zone → Zone WAF → Edit` (the custom and managed rulesets), `Zone → Bot Management → Edit`, and
  `Zone → Zone Settings → Edit` while `manage_ssl` is on.
- The rules guard this zone's hostnames only: another Cloudflare zone pointed at the same origin
  reaches it without them.

### cloudflare/access

Cloudflare Access in front of a set of hostnames (v3.2.0 or later): a self-hosted Access application
per hostname, one allow policy for a list of emails that log in with a one-time PIN, and,
for the applications with a `service`, a remotely managed Cloudflare Tunnel whose ingress requires
each application's Access token, with a proxied CNAME per hostname and an optional tunnel health
notification.

An internal tool's UIs, served through a tunnel from a host with no public port:

```hcl
module "ops_access" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/access?ref=v3.2.0"

  name           = "ops"
  account_id     = var.cloudflare_account_id
  zone_id        = var.cloudflare_zone_id
  team_name      = "example-team"
  allowed_emails = var.access_allowed_emails # sensitive, from the secret store
  tunnel_name    = "ops-production"

  applications = {
    grafana  = { hostname = "grafana.example.com", service = "http://grafana:3000" }
    rabbitmq = { hostname = "rabbitmq.example.com", service = "http://10.0.0.3:55672", session_duration = "8h" }
  }

  tunnel_health_notification = true
  notification_emails        = var.access_allowed_emails
}
```

An admin app that keeps its own DNS record and origin, with no tunnel, reusing the identity provider
the call above created in the same account, and leaving its ACME HTTP-01 challenge path public so its
origin keeps renewing its certificate through Cloudflare's proxy:

```hcl
module "admin_access" {
  source = "git::https://github.com/marcortola/tofu-modules.git//modules/cloudflare/access?ref=v3.2.0"

  name                 = "admin"
  account_id           = var.cloudflare_account_id
  team_name            = "example-team"
  allowed_emails       = var.access_allowed_emails
  identity_provider_id = module.ops_access.identity_provider_id

  applications = {
    admin = { hostname = "admin.example.com", public_paths = ["/.well-known/acme-challenge/*"] }
  }
}
```

| Variable                     | Required | Default | Description                                                    |
|------------------------------|----------|---------|----------------------------------------------------------------|
| `token`                      | no       | `null`  | API token; `null` reads `CLOUDFLARE_API_TOKEN`                 |
| `name`                       | yes      | -       | Resource identifier, starts the policy and application names   |
| `account_id`                 | yes      | -       | Account that holds the Zero Trust organisation                 |
| `team_name`                  | yes      | -       | Zero Trust team name, the label before `.cloudflareaccess.com` |
| `applications`               | yes      | -       | Access applications by key (fields below)                      |
| `allowed_emails`             | yes      | -       | Emails allowed through Access; sensitive                       |
| `zone_id`                    | no       | `null`  | Zone of the hostnames; required with a `service` and `dns_record` |
| `tunnel_name`                | no       | `null`  | Tunnel name; required with a `service`                         |
| `identity_provider_id`       | no       | `null`  | Existing one-time PIN identity provider; `null` creates one    |
| `tunnel_health_notification` | no       | `false` | Email on each health status change of the tunnel               |
| `notification_emails`        | no       | `[]`    | The notification's recipients; sensitive                       |

Application fields:

- `hostname` (required): the lower-case host name Access protects, one per application
- `session_duration` (optional, default `24h`): how long a login lasts, a Go duration such as `8h`
- `service` (optional): the HTTP or HTTPS origin the tunnel serves the hostname from, as cloudflared
  reaches it (e.g. `http://grafana:3000` on a Docker network, or a private address): scheme, host and
  an optional port, with no path or trailing slash, which cloudflared refuses
- `dns_record` (optional, default `true`): with a `service`, whether the module creates the hostname's
  proxied CNAME to the tunnel; `false` creates the ingress only, for the cutover below
- `public_paths` (optional, default `[]`): without a `service` only, path patterns starting with `/`
  that Access lets through without a login (a public override on the application's destination), such
  as `/.well-known/acme-challenge/*`; a `*` matches within one path segment, so end a pattern with it
  to cover the paths below

| Output                 | Description                                                         |
|------------------------|---------------------------------------------------------------------|
| `applications`         | Each application's `hostname` and Access audience tag `aud`, by key |
| `team_domain`          | `<team_name>.cloudflareaccess.com`                                  |
| `identity_provider_id` | The one-time PIN identity provider the applications log in with     |
| `tunnel_id`            | Tunnel id; `null` without a `service`                               |
| `tunnel_token`         | Token cloudflared runs with; sensitive, `null` without a `service`  |

**Notes:**

- Prerequisite: the account's Zero Trust organisation, created once in the dashboard, which picks the
  team name.
- Login: one-time PIN only. Each application allows just that identity provider and skips the
  provider choice, so a user types an email and gets a code; the policy lets in `allowed_emails` and
  nobody else. New Zero Trust organisations no longer get the one-time PIN by default, so the module
  creates it. A second call in the same account passes the first call's `identity_provider_id`, as
  does a call in an account whose one-time PIN already exists (its id is in
  `GET /accounts/<account id>/access/identity_providers`).
- With a `service`: each ingress rule sets cloudflared's `access` origin request (Protect with
  Access), so cloudflared refuses a request whose `Cf-Access-Jwt-Assertion` is not a valid token for
  that application's audience, and the origin is reached through Access only. The last rule is the
  catch-all `http_status:404`. Run cloudflared on a host that reaches each `service`, with the token
  in the environment, never on the command line: `cloudflared tunnel --no-autoupdate run` with
  `TUNNEL_TOKEN` set from `tunnel_token`, which the root re-exports as a sensitive output. The module
  generates the tunnel secret (`random_bytes`, 32 bytes) and builds the token from it as cloudflared
  encodes one: base64 of the JSON `{"a": <account id>, "t": <tunnel id>, "s": <secret in base64>}`.
  It never reads the token from Cloudflare, whose endpoint needs `Cloudflare Tunnel → Edit`, so plans
  run with a read-only token. The secret, the token and the emails are in the state, which the R2
  backend encrypts ([docs/state-backend.md](docs/state-backend.md)).
- With a `service` and `dns_record` on (the default), the module creates the hostname's proxied CNAME
  to `<tunnel id>.cfargotunnel.com`, keyed by application key. Cloudflare refuses that CNAME beside
  another record of the same name, so a hostname a root already serves moves to the tunnel in two
  applies:
  1. Add the application with `dns_record = false`, while the old record still serves. Apply, start
     cloudflared with `tunnel_token`, and check that the tunnel is healthy.
  2. Drop `dns_record = false`, remove the hostname's record from the root (for a `cloudflare/dns`
     call, its `records` entry), and add a `moved` block from that record to the module's, so the
     plan shows one record that must be replaced: OpenTofu deletes the old record, then creates the
     CNAME, in that order, in one apply. Both are `cloudflare_dns_record`, and a root may move
     resources between its own module calls:

     ```hcl
     moved {
       from = module.dns.cloudflare_dns_record.dns_record["grafana"] # the cloudflare/dns call's records key
       to   = module.ops_access.cloudflare_dns_record.tunnel["grafana"] # this call's applications key
     }
     ```

     The hostname answers nothing for the seconds between the delete and the create. Without the
     `moved` block the delete and the create are unrelated, run in parallel, and the create can fail
     while the old record still exists. Remove the block once applied.
- Without a `service`: the module creates only the Access application and the policy; the hostname's
  record, proxied, stays with the caller. Cloudflare's proxy then reaches the origin directly, so the
  origin must validate `Cf-Access-Jwt-Assertion` itself, against the keys at
  `https://<team_domain>/cdn-cgi/access/certs` and the application's `aud`, or any client that finds
  the origin's address bypasses Access. An origin that gets its certificate through the proxy with an
  ACME HTTP-01 challenge (kamal-proxy's Let's Encrypt) needs
  `public_paths = ["/.well-known/acme-challenge/*"]`, or Access answers the challenge with its login
  page and the certificate is never issued. A tunnel application cannot have public paths: cloudflared
  still requires the Access token on every request.
- One owner for the one-time PIN identity provider: the first call (or a
  `cloudflare_zero_trust_access_identity_provider` in the root that holds the account's shared
  resources) creates it, and every other call in the account passes its id as `identity_provider_id`.
  Destroying the owning call deletes the identity provider, and the other calls' applications are left
  with no login, so retire the owner last or move the identity provider to the root first.
- The tunnel health notification (`tunnel_health_event`) is filtered to this module's tunnel, so two
  calls in one account each report their own.
- **Required Cloudflare API token permissions**: a plan only reads, so it needs the read permissions,
  and an apply the edit ones. On the account: `Access: Apps and Policies → Read` (apply: `Edit`),
  `Access: Organizations, Identity Providers, and Groups → Read` (`Edit`) while the module creates the
  identity provider, `Cloudflare Tunnel → Read` (`Edit`) with a `service`, and `Notifications → Read`
  (`Edit`) with the notification; on the zone, `Zone → DNS → Read` (`Edit`) with a `service` and
  `dns_record`. The `hashicorp/random` provider, which generates the tunnel secret, needs no
  credential.

---

## Server Configuration

All servers are provisioned with cloud-init that:

- Creates a `kamal` user (UID 1000) with sudo access, and Docker access where there is Docker
- Configures SSH on **port 937** (not 22)
- Disables root login and password authentication
- Installs Docker (not on [hetzner/ci-runner](#hetznerci-runner)), git, curl, htop, ntp
- Enables unattended security upgrades
- Disables IPv6
- Sets default Docker container log rotation (see [Docker log rotation](#docker-log-rotation))

**SSH connection:**

```bash
ssh -p 937 kamal@<server-ip>
```

### Extra kamal keys

`kamal` gets `ssh_key_resource`'s key, which is also the server's Hetzner `ssh_keys` entry.
`server-stateless` and `server-stateful` take an optional `additional_ssh_authorized_keys`
list (v1.14.0 or later) to authorize more keys for `kamal`, for example a personal key next to
a CI-only `ssh_key_resource`. Each entry must be a single line starting with `ssh-`, with no
newline, so wrap `file()` in `trimspace()`. Cloud-init writes them to `kamal`'s `ssh_authorized_keys`
after `ssh_key_resource`'s key, in list order.

The keys go through cloud-init only, never the server's `ssh_keys`, so they only take
effect on newly created servers: `user_data` is in `ignore_changes`, so setting or changing
the list never touches or replaces existing servers. Add or remove a key on an existing
server by hand: removing it from the list does not revoke it there. An empty list leaves
the rendered cloud-init unchanged.

### Audit account

`server-stateless` and `server-stateful` take an optional `audit_ssh_public_key` (v1.11.0 or
later). It must be a single line starting with `ssh-`, with no newline, so wrap `file()` in
`trimspace()`.
When it is set, cloud-init also:

- Creates an `audit` user with a locked password, shell `/bin/sh`, no supplementary groups and no sudo
  rule. The shell is a real one because sshd runs a forced command through the login
  shell; `nologin` would refuse it.
- Installs the key as that user's only authorized key, restricted to a forced command:

  ```text
  restrict,command="/usr/local/bin/infra-audit-dispatch" ssh-ed25519 AAAA... comment
  ```

- Writes `AllowUsers kamal audit` to `sshd_config` instead of `AllowUsers kamal`.

The modules do not install `/usr/local/bin/infra-audit-dispatch`, the scripts it runs, or
any sudoers rules they need; those come from the consumer's own installer. Until that
installer runs, every `audit` login fails closed because the forced command does not exist.

Like the rest of cloud-init, this only takes effect on newly created servers: `user_data`
is in `ignore_changes`, so setting or changing the key never touches existing servers.
With the variable unset, cloud-init adds no `audit` user and keeps `AllowUsers kamal`.

### Docker log rotation

From v3.0.0, cloud-init writes `/etc/docker/daemon.json` on `server-stateless` and
`server-stateful`:

```json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

Containers that set no log options of their own then rotate their log at 10 MB and keep
three files. Docker fills in only the options a container leaves unset, so a container's own
log options win. Kamal's containers set only `max-size 10m` by default, so they now keep three
files instead of the `json-file` driver's default of one.
`write_files` runs in cloud-init's init stage, before the final stage installs `docker.io`,
so the daemon reads the file on its first start.

This only takes effect on newly created servers: `user_data` is in `ignore_changes`, so
upgrading the module never touches existing servers. Write the same file on an existing
server by hand and restart Docker. Restarting Docker stops every running container, and only
those with a restart policy start again; containers created before the restart keep their old
log settings until they are recreated.

---

## Hetzner Server Types

| Type | vCPU | RAM   | Use Case              |
|------|------|-------|-----------------------|
| cx22 | 2    | 4 GB  | Small web apps        |
| cx32 | 4    | 8 GB  | Medium workloads      |
| cx42 | 8    | 16 GB | Databases, heavy apps |
| cx52 | 16   | 32 GB | Large databases       |

## Zones

| Zone | Location             |
|------|----------------------|
| nbg1 | Nuremberg, Germany   |
| fsn1 | Falkenstein, Germany |
| hel1 | Helsinki, Finland    |

---

## Version Pinning

Always pin to a specific version:

```hcl
source = "git::https://github.com/marcortola/tofu-modules.git//modules/hetzner/network?ref=v1.0.0"
```

---

## Upgrading to v3.0.0

v3.0.0 is a breaking release: the Cloudflare modules require the Cloudflare provider v5 (`~> 5.30`), and a root
cannot run v4 and v5 side by side. Their inputs are unchanged, so a root that calls them changes:

1. the module `ref` to `v3.0.0`;
2. its own `cloudflare/cloudflare` constraint to `~> 5.30`, then `tofu init -upgrade` to refresh its lock file for the
   platforms it already lists;
3. its own Cloudflare resources and data sources, which it migrates to v5 itself, following Cloudflare's
   [version 5 migration guide](https://registry.terraform.io/providers/cloudflare/cloudflare/latest/docs/guides/version-5-migration).

The modules carry their own state across with `moved` blocks and the provider's state upgrades, and keep the
`moved` blocks for every root still on v2:

| Module                | v2 address (provider v4)                     | v3 address (provider v5)                         |
|-----------------------|----------------------------------------------|--------------------------------------------------|
| `cloudflare/dns`      | `cloudflare_record.dns_record`               | `cloudflare_dns_record.dns_record`               |
| `cloudflare/redirect` | `cloudflare_record.redirect_placeholders`    | `cloudflare_dns_record.redirect_placeholders`    |

`cloudflare_workers_script`, `cloudflare_workers_route` (keyed by list index, as before) and `cloudflare_ruleset`
keep their addresses, and the provider upgrades their state in place. The first v5 plan of a root therefore shows
moves and in-place updates only: state-upgrade differences and the Worker scripts' re-upload. A record that sets
no `ttl` now plans `ttl = 1` (automatic); where Cloudflare holds another TTL, the plan changes it in place, so set
`ttl` to keep it. A replacement, a destroy, or a change to a DNS record's name, content, type or proxied flag is a
defect; stop and report it. Once v5 has written a root's state, provider v4 can no longer read it.

---

## tofu-local

Plans and applies a root against its R2 state with credentials from 1Password, read through the
infrastructure repository's committed `.tofu-local.env` (`op://` references only):

```sh
nix run github:marcortola/tofu-modules/<tag>#tofu-local -- plan <root dir>
nix run github:marcortola/tofu-modules/<tag>#tofu-local -- apply <root dir>
```

`plan` runs with `-lock=false` and the read-only credentials, and exits 3 with `apply in progress`
while an apply holds the root's lock. `apply` runs only on a clean checkout at the fetched default
branch, and applies the saved plan it shows after a "yes" typed at a terminal. `push-errored` and
`unlock` recover an apply that could not save its state or left a lock. `tofu` and `op` come from
the caller's `PATH`.
The backend and encryption blocks, the env file format, the credentials and the recovery steps are
in [docs/state-backend.md](docs/state-backend.md).

## ci-runner-host

Installs and updates a host of ephemeral GitHub Actions runners, over SSH, on a server of the
[hetzner/ci-runner](#hetznerci-runner) module (v3.5.0 or later):

```sh
nix run github:marcortola/tofu-modules/<tag>#ci-runner-host -- <configuration file>
```

The first run takes about fifteen minutes and ends with a reboot into a newer kernel. Run the same
command after changing the configuration or this repository's version; when there is nothing to
change it prints `no changes`. `ssh` and `op` come from the caller's `PATH`, and `ssh` needs a key
`kamal` accepts and the host in its known hosts.

```json
{
  "host": "203.0.113.20",
  "onepassword_account": "acme.1password.com",
  "places": 3,
  "cpus": 4,
  "memory_gib": 2,
  "disk_gb": 25,
  "scale_set": "acme-ci",
  "entities": [
    {
      "organization": "acme",
      "app_id": 123456,
      "installation_id": 12345678,
      "private_key": "op://CI/acme runner app/private key"
    },
    {
      "account": "a-person",
      "repositories": ["website", "tools"],
      "app_id": 234567,
      "installation_id": 23456789,
      "private_key": "op://CI/a-person runner app/private key"
    }
  ]
}
```

| Field                         | Description                                                             |
|-------------------------------|-------------------------------------------------------------------------|
| `host`                        | The server's address, the module's `server_ip`                          |
| `onepassword_account`         | 1Password account that holds the keys                                   |
| `places`                      | Jobs the host runs at once, across all the entities                     |
| `cpus`, `memory_gib`          | Limits of each job                                                      |
| `disk_gb`                     | Disk of each job, 25 when absent                                        |
| `scale_set`                   | Name of the scale set in each entity, the workflows' `runs-on`          |
| `organization`                | A GitHub organization: one scale set, for all its repositories          |
| `account`, `repositories`     | A personal account: one scale set in each repository listed             |
| `app_id`, `installation_id`   | The entity's GitHub App                                                 |
| `private_key`                 | 1Password reference of the App's private key, in PEM form               |

**The GitHub App.** Each organization or account has its own App, installed on it, without a
webhook. An organization's App needs the organization permission "Self-hosted runners: Read and
write"; a personal account's App needs the repository permissions "Administration: Read and
write" and "Metadata: Read-only" on the repositories listed. The App ID is on the App's settings
page and the installation ID at the end of the URL of the installation's settings.

**Keys.** The script reads each key with `op read` and sends it on SSH's standard input: it is
never in an argument, a file on the workstation or the output. On the host, GARM keeps it in its
database, encrypted with a passphrase only root can read. To replace a key, store the new one in
1Password under the same reference and run the command again. GARM accepts a key without asking
GitHub, so let one job run before deleting the old key there.

**What the host runs.** [GARM](https://github.com/cloudbase/garm) listens for jobs and starts an
[Incus](https://linuxcontainers.org/incus/) container for each, which is deleted when the job
ends. Inside, a job has its own Docker, Nix, Node, yarn, pnpm and PHP, and `sudo`. It reaches the
internet and, on the host, DNS, GARM and a cache of Docker Hub's images: no private or link-local
address, so not Hetzner's metadata either, and no other job. On the network the jobs share, each
one's port is isolated from the others' and lets out only what carries the job's own MAC and IP
address, so a job cannot take over another's address.
A container that restarts loses the network: a job cannot come back under another address.

> [!WARNING]
> Containers share the host's kernel, so a job that breaks out of its container reaches the other
> jobs and the Apps' keys. Use the host for repositories whose authors are trusted: never for a
> public repository that runs workflows of pull requests from forks.

**What the host does on its own:**

- Every Sunday it builds the job image again. The new image replaces the old one only after a
  container started from it has run Docker and Nix; a failure keeps the old image and leaves
  `ci-runner-image.service` failed.
- It installs Debian's security updates and, from backports, the kernel. When one needs a reboot,
  the host stops taking jobs at 03:00, waits up to 90 minutes for the running ones and reboots;
  jobs wait on GitHub meanwhile. After 90 minutes it takes jobs again, leaves
  `ci-runner-reboot.service` failed and tries the next night.
- It checks the image cache every minute and empties it when it passes 15 GB.

`ssh -p 937 kamal@<server-ip> systemctl --failed` lists what went wrong, and
`sudo journalctl --unit <unit>` says why.

**Removing.** An entity or repository dropped from the configuration loses its scale set, once its
running jobs end. Run the command before uninstalling its App, which GARM needs to tell GitHub.
Before destroying a server, run the command with `"entities": []`; otherwise GitHub keeps the
scale sets, and a new host cannot create them under the same name until each is deleted in the
organization's or repository's runner settings.

**Sizes.** The jobs' disks plus 20 GB for the images have to fit the server's disk minus 40 GB, and
the jobs' memory plus 1 GiB for the host the server's memory; the script refuses a configuration
that does not. The weekly build of the image uses one more job's memory while it runs. Each job can
have 20,000 processes and the host about 8,000 per GiB of its memory: on a server with less than
2.5 GiB for each place, hostile jobs can together leave the host unable to start a process until
they end.

**Changing the limits.** A changed CPU or memory limit applies at once, to running jobs too, so
lower it while none runs. The script cannot lower `places` below the jobs running at that moment.

**The first job.** GitHub's first list of runner downloads for a repository just added can come
empty. GARM asks again after two minutes, so that repository's first job may wait that long.
