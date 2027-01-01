# R2 state backend

Every root keeps its OpenTofu state in Cloudflare R2: one bucket per project, `<project>-tfstate`,
in the EU jurisdiction of the Cloudflare account that already serves the project. OpenTofu reaches
it through the `s3` backend, locks it with a lock object next to the state (`use_lockfile`) and
encrypts state and plan files with a passphrase. Plans and applies run on a workstation through
[`tofu-local`](#tofu-local), which takes every credential from 1Password; CI only formats,
validates and tests, with no credential. A root writes the values a deploy reads as GitHub
Actions variables ([Deploy variables](#deploy-variables)).

[`examples/r2-root`](../examples/r2-root) holds the blocks below and its committed lock file, and
is checked by CI the way an infrastructure repository's CI checks its roots
(`tofu fmt -check -recursive`, then `tofu init -backend=false -lockfile=readonly -input=false`,
`tofu validate` and `tofu test`). Names use placeholders: `<project>`, `<root>`, `<account>`
(the Cloudflare account's name), `<account id>` (its ID),
`<owner>/<repo>`.

Docs checked on 2026-12-10 are listed under [Sources](#sources).

## Credentials

| Credential                                  | Scope                                                       | Used by                            |
|---------------------------------------------|-------------------------------------------------------------|------------------------------------|
| R2 "Admin Read & Write" token               | per Cloudflare account: its buckets                         | the account's `r2` root (operator) |
| R2 "Admin Read only" token                  | per Cloudflare account: its buckets and their objects       | `tofu-local plan`, drift check     |
| R2 "Object Read & Write" token              | the project's state bucket                                  | `tofu-local apply` (operator)      |
| State passphrase                            | per Cloudflare account: every root whose bucket is in it    | both                               |
| Provider write tokens (Hetzner, Cloudflare) | the project                                                 | `tofu-local apply`                 |
| Hetzner read token                          | the project                                                 | `tofu-local plan`, drift check     |
| Cloudflare read token                       | per Cloudflare account: every project in it                 | `tofu-local plan`, drift check     |
| GitHub fine-grained write token             | per owner: Environments and Variables write                 | `tofu-local apply`                 |
| GitHub fine-grained read token              | per owner: Metadata, Contents, Environments, Variables read | `tofu-local plan`, drift check     |

The operator creates every value straight into 1Password; the agent receives only `op://`
references, through the repository's [`.tofu-local.env`](#tofu-localenv), and never reads a value.

**Buckets in code, one root per account.** Each Cloudflare account has one `r2` root that manages
every bucket in it: each project's `<project>-tfstate` and, for a project with a database, its
`<project>-pitr`. R2's bucket permissions ("Admin Read & Write", "Admin Read only") apply to the
whole account; only the object permissions can be limited to chosen buckets (R2 API tokens docs).
So the account-wide write permission sits with that one root, which only the operator applies,
and every project root keeps a write token limited to its own state bucket: a leaked project
write token can alter or delete one bucket's state, and reads it only as ciphertext.

**The `r2` root's code.**

- Its state is the key `r2.tfstate` in its own account's `<project>-tfstate` bucket, like any
  other root's.
- Its provider reads the token from `TF_VAR_cloudflare_r2_token`, not `CLOUDFLARE_API_TOKEN`: the
  repository's one `.tofu-local.env` also serves roots whose `CLOUDFLARE_API_TOKEN` is a
  project-scoped token, and the provider prefers its `api_token` argument to that variable
  (`internal/provider.go`, [Sources](#sources)). The
  `[plan]` block maps the "Admin Read only" Token value to it, the `[apply]` block the "Admin
  Read & Write" one.
- The buckets are one `cloudflare_r2_bucket` resource with `for_each` over a set of names, each
  with `jurisdiction = "eu"` and `lifecycle { prevent_destroy = true }`. A bucket dropped from the
  set is an instance the plan would destroy, so `prevent_destroy` refuses it; one resource block
  per bucket would take the lifecycle with the block when it is deleted.
- It is OpenTofu only, so it stays out of what Terraform tooling discovers. In a repository that
  still has Terraform roots, the Terraform CI job that finds roots by `backend.tf` excludes the r2
  root's path (`-not -path '<r2 root dir>/*'`), and ci-deploy's
  `tofu-check` checks the root instead; Dependabot lists its directory under
  `package-ecosystem: opentofu`, not `terraform`.

**One read token and one passphrase per Cloudflare account.** The readers, the agent's plans and
the weekly drift check, are the same for every project, so each Cloudflare account has one
"Admin Read only" token and one passphrase: two of each in all. The bucket permission is what the
`r2` root's plan needs, and it covers every bucket in the account, so a new bucket needs no token
change. It also reads every object in the account: state, which the passphrase decrypts, and
pgBackRest repositories, which stay encrypted with a cipher the readers do not hold.

**Cloudflare tokens are account-owned.** Every Cloudflare token, a CI token included, is an account
API token of the Cloudflare account that holds the project's zones, created under Manage account >
Account API tokens (`https://dash.cloudflare.com/<account id>/api-tokens`), never a user token from
My Profile > API Tokens. A user token belongs to the login that created it: no other member can see,
edit, roll or revoke it, and it stops working when that member leaves. An account token is listed for
the account's Super Administrators and outlives its creator.

- Only a Super Administrator, or a member with the API Token Provisioning permission, creates one.
- A project's write token names only that project's zones, with the permissions its roots use, so an
  apply of one project cannot edit another's zones. Account permissions have no such limit: they
  cover the whole account.
- One read token per account serves the plans and drift checks of every project in it.
- `GET /accounts/<account id>/tokens/verify` checks one; `/user/tokens/verify` rejects it.
- Removing a member revokes no account token, so offboarding rolls each one they could have copied.
- Cloudflare's compatibility matrix lists the products that accept one (Sources). It marks Turnstile
  and Super Bot Fight Mode as not supported and has no row for Notifications, Web Analytics, Origin
  CA certificates or zone settings. On 2027-01-01 an account token still created and deleted a
  Turnstile widget, a notification policy, a Web Analytics site and an Origin CA certificate, and
  wrote a zone's bot settings and SSL mode. If Cloudflare starts refusing one of them, the roots
  that use it fail until that project's token is a user token from the operator's login.
- Page Rules refuse account tokens (error 1011): use rulesets.
- A missing write permission shows only when an apply writes, since a plan only reads. Add it to the
  token, whose value does not change, and apply again.

**GitHub tokens.** A fine-grained personal access token has one resource owner, so each owner
(user or organisation) whose repositories receive deploy variables gets its own read and write
token, limited to the repositories involved. Environment variables fall under the "Environments"
repository permission and repository variables under "Variables"; "Metadata" read is always
granted.

R2 tokens are created under R2 object storage > Account Details > API Tokens > Manage > Create
Account API token. Save the Token value, Access Key ID and Secret Access Key to a new 1Password
item at once; the secret is not shown again. The `r2` root's provider takes the Token value
(`TF_VAR_cloudflare_r2_token`, below) and its backend the key pair; a project root's backend takes
the pair.

## New Cloudflare account (operator, once per account)

1. **The `r2` root's bucket.** Cloudflare dashboard > R2 object storage > Create bucket: the
   bucket of the project that holds the account's `r2` root, Location > Specify jurisdiction >
   European Union. The jurisdiction cannot be changed after creation. The root's first apply
   imports it, so it is in code like every other bucket.
2. **Admin tokens.** "Admin Read & Write" in an item named `<account> R2 admin`, and "Admin Read
   only" in `<account> R2 read`.
3. **Passphrase.** A generated 1Password password of 32 characters or more (pbkdf2 requires at
   least 16), in its own item (`<account> state passphrase`); every project in the account reuses
   it. Losing it loses the state of every root in the account: there is no other copy of the key.
4. **First apply.** Once the root's `.tofu-local.env` names these items, write the expected counts
   down (the one bucket to import, every other to add, `0 to change, 0 to destroy`), run
   `tofu-local plan` and compare: stop on any other count, and apply only on a match. A plan after
   the apply reads `No changes.`

## New project

1. **Buckets.** A pull request adds `<project>-tfstate` (and `<project>-pitr` if the project has
   a database) to the account's `r2` root, each with `jurisdiction = "eu"` and `prevent_destroy`;
   the operator applies it with `tofu-local apply`. No lifecycle rule: R2 already aborts incomplete
   multipart uploads seven days after they start (R2 object lifecycles docs).
2. **Read & write token** (operator). Permission "Object Read & Write", applied to the
   `<project>-tfstate` bucket only, in its own item.
3. **Provider tokens** (operator). Hetzner read and write tokens and a Cloudflare write token for the
   project, and, if they do not exist yet, the Cloudflare account's read token and the owner's GitHub
   read and write tokens, each in its own item.
4. The operator gives the agent the `op://` references (vault, item, field), never the values.
   The agent writes them into the repository's `.tofu-local.env`.

## Backend block

```hcl
# State lives in <account>'s R2 bucket <project>-tfstate, encrypted with the account's state
# passphrase. tofu-local fills AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY with an R2 key pair
# (the account's read pair to plan, the read-write pair the [apply] block names to apply) and
# TF_VAR_state_passphrase from .tofu-local.env; never put a credential here.
terraform {
  backend "s3" {
    bucket = "<project>-tfstate"
    key    = "<root>.tfstate"
    region = "auto"
    endpoints = {
      s3 = "https://<account id>.eu.r2.cloudflarestorage.com"
    }
    use_lockfile                = true
    use_path_style              = true
    skip_credentials_validation = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true
  }
}
```

- `key`: flat, `<root>.tfstate` (`shared.tfstate`, `web-prod.tfstate`, `r2.tfstate`), no folders:
  the lock is `<root>.tfstate.tflock` beside it.
- `endpoints.s3`: a bucket created in a jurisdiction is reachable only through that
  jurisdiction's endpoint; for the EU it is `https://<account id>.eu.r2.cloudflarestorage.com`.
  Any other S3 tool (the aws CLI, a check script) must use the endpoint the backend block names:
  the global endpoint answers `NoSuchBucket` for an EU bucket (observed on 2026-12-11). Listing is
  per jurisdiction too, so a default-jurisdiction call does not list an EU bucket (R2 API, list
  buckets, [Sources](#sources)).
- `region = "auto"`: R2's region for the S3 API (`us-east-1` and an empty value alias to it).
- `use_lockfile`: OpenTofu writes `<key>.tflock` next to the state with a conditional
  `PutObject` (`If-None-Match: *`), which R2 evaluates atomically, so two applies cannot hold the
  lock at once. It is also the object `tofu-local plan` looks for to report an apply in progress.
- `use_path_style`: keeps the bucket in the URL path, the form `tofu-local` uses for its lock
  check.
- `skip_credentials_validation`, `skip_region_validation`, `skip_requesting_account_id`: skip
  the AWS STS and region checks R2 does not answer; Cloudflare's own example sets the three.
- `skip_metadata_api_check`: credentials come from the environment only, never from an EC2
  metadata endpoint.
- `skip_s3_checksum`: OpenTofu's docs give it for S3 APIs that do not validate AWS checksums.

The backend reads `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from the environment, which
`tofu-local` fills from the block it runs with; those two variables hold the R2 key pair. R2 has
no object versioning
(`PutBucketVersioning` is not implemented), so the bucket keeps no state history: a state lost
to a bad apply is rebuilt with `import` blocks. The IDs of what a root once imported stay in git
history ([Deploy variables](#deploy-variables)); a resource the root created never had a block.

## State encryption

```hcl
terraform {
  encryption {
    key_provider "pbkdf2" "state" {
      passphrase = var.state_passphrase
    }

    method "aes_gcm" "state" {
      keys = key_provider.pbkdf2.state
    }

    state {
      method   = method.aes_gcm.state
      enforced = true
    }

    plan {
      method   = method.aes_gcm.state
      enforced = true
    }
  }
}

variable "state_passphrase" {
  description = "State and plan encryption passphrase, from TF_VAR_state_passphrase (16 characters or more)"
  type        = string
  sensitive   = true
}
```

`TF_VAR_state_passphrase` feeds the passphrase. OpenTofu allows variables in the encryption block
when their value is known at `tofu init`; `tofu init` with the backend fails without it ("Unable
to compute static value"), while `tofu init -backend=false` and `tofu validate` need no value, so
CI runs without one. Checked with OpenTofu 1.11.8 against a local S3 server: the state it wrote
held only `encrypted_data`. No `TF_ENCRYPTION` override is needed.

`enforced = true` refuses to write an unencrypted state or plan, so a missing or removed method
fails loudly instead of leaking.

### Tests

`tofu test` keeps state in memory and ignores the backend, but evaluates the encryption block, so
it needs the variable; without it every run fails. Each test file sets a dummy of 16 characters
or more:

```hcl
variables {
  state_passphrase = "dummy-passphrase-for-tofu-test"
}
```

A test that mocks a provider cannot plan `import` blocks against it: OpenTofu 1.13.11 crashes
with "Importing is not supported in testing context", so a root that imports gates its `import`
blocks with a variable the tests set to `[]`, or to `false` for a bool
([Deploy variables](#deploy-variables)). Each concern has its own `tests/*.tftest.hcl`, with its
own `mock_provider` blocks and `variables`: OpenTofu cannot share mock blocks between files.

### Encrypting a plaintext state

A state that already exists unencrypted (pushed by hand, or moved from another backend) is
encrypted in two pull requests, each applied before the next:

1. Add the encryption block with an `unencrypted` fallback and **without** `enforced` (OpenTofu
   refuses "to use unencrypted method since the enforced flag is set"):

   ```hcl
   method "unencrypted" "migrate" {}

   state {
     method = method.aes_gcm.state
     fallback {
       method = method.unencrypted.migrate
     }
   }
   ```

   with the same for `plan`. Run `tofu-local apply`: OpenTofu reads the plaintext state through
   the fallback and writes it back encrypted. With nothing to change, answer "yes" to "Rewrite
   the state?": applying a plan without changes still writes the state.
2. Remove the `unencrypted` method and both `fallback` blocks, set `enforced = true`, and confirm
   with `tofu-local plan` that the root reads its state.

## tofu-local

```sh
nix run github:marcortola/tofu-modules/<tag>#tofu-local -- plan <root dir>
nix run github:marcortola/tofu-modules/<tag>#tofu-local -- apply <root dir>
nix run github:marcortola/tofu-modules/<tag>#tofu-local -- push-errored <root dir>
nix run github:marcortola/tofu-modules/<tag>#tofu-local -- unlock <root dir> <lock id>
```

`tofu` and `op` come from the caller's `PATH` (the infrastructure repository's devShell pins
`tofu`); the flake app brings `git`, `jq` and `curl`. Each run reads the repository's
`.tofu-local.env`, resolves one block through `op run --env-file`, runs `tofu init` in the root
and then:

| Mode           | Block     | Does                                                                                                                        |
|----------------|-----------|-----------------------------------------------------------------------------------------------------------------------------|
| `plan`         | `[plan]`  | `tofu plan -lock=false`; prints `apply in progress` and exits 3 instead when the root's `.tflock` exists                    |
| `apply`        | `[apply]` | on a clean checkout whose `HEAD` is the fetched default branch: saves a plan, shows it, applies that plan file after "yes"  |
| `push-errored` | `[apply]` | after "yes": decrypts `errored.tfstate` with the root's passphrase, pushes it as the root's state, then deletes the file    |
| `unlock`       | `[apply]` | `tofu force-unlock` of the given lock ID after "yes"                                                                        |

Exit status: 0 done, 1 refused or failed, 2 usage, 3 apply in progress. An `apply` whose plan has
no changes asks "Rewrite the state?" instead; anything but "yes" exits 0 with nothing applied.
`apply`, `push-errored` and `unlock` read "yes" from a terminal only: run with input from a pipe
or a file, they refuse before resolving any credential.

`apply` refuses uncommitted changes and untracked files (whatever `status.showUntrackedFiles`
says), an ignored `*.tf`, `*.tf.json`, `*.tofu`, `*.tofu.json`, `*.tfvars` or `*.tfvars.json` in the
root (tofu loads an ignored `*.auto.tfvars` all the same; `.terraform/` aside), a `HEAD` behind,
ahead of or diverged from `origin`'s default branch (fetched first), and a root holding
`errored.tfstate`. Every mode
but `plan` runs `tofu init -lockfile=readonly`, so only the committed lock file's providers run
with write credentials.

A root whose lock file names the `integrations/github` provider, from any registry, is refused
when its block maps no `GITHUB_TOKEN`. `GH_PATH` names a missing file, so the provider's
`gh auth token` fallback fails, `gh`'s keyring included, and `GH_CONFIG_DIR` points at an empty
temporary directory. Before `op run`, `tofu-local` clears what the caller's shell could add:
`TF_WORKSPACE`, `TF_DATA_DIR`, `TF_ENCRYPTION` (it overrides the code's encryption block),
`GH_TOKEN`, and every variable named `TF_LOG*` (a log can record a value), `TF_CLI_ARGS*`,
`TF_VAR_*`, `AWS_*`, `HCLOUD_*`, `CLOUDFLARE_*` or `GITHUB_*` (credentials, inputs and API
hosts); only the env file supplies credentials and inputs. Only the default workspace
is supported. `tofu-local` refuses to run under `set -x`; no value reaches an argument, a file or
its own output, and `op` masks any value a child prints.

`plan` checks the lock with a signed `HEAD` request on `<key>.tflock`, the credentials passed to
`curl` on standard input. If the check cannot tell (no lock settings in the backend, a network
error), it warns and plans anyway: with `-lock=false` a plan never waits on, or blocks, an apply.

### .tofu-local.env

Committed at the top of the infrastructure repository. It holds references, never values:

```ini
# 1Password account (sign-in address or account ID) holding every reference below.
account=my.1password.eu

[plan]
AWS_ACCESS_KEY_ID="op://Infrastructure/<account> R2 read/access key id"
AWS_SECRET_ACCESS_KEY="op://Infrastructure/<account> R2 read/secret access key"
TF_VAR_state_passphrase="op://Infrastructure/<account> state passphrase/password"
HCLOUD_TOKEN="op://Infrastructure/<project> Hetzner read/credential"
CLOUDFLARE_API_TOKEN="op://Infrastructure/<account> Cloudflare read/credential"
GITHUB_TOKEN="op://Infrastructure/<owner> GitHub read/token"

[apply]
AWS_ACCESS_KEY_ID="op://Infrastructure/<project> R2 read-write/access key id"
AWS_SECRET_ACCESS_KEY="op://Infrastructure/<project> R2 read-write/secret access key"
TF_VAR_state_passphrase="op://Infrastructure/<account> state passphrase/password"
HCLOUD_TOKEN="op://Infrastructure/<project> Hetzner write/credential"
CLOUDFLARE_API_TOKEN="op://Infrastructure/<project> Cloudflare write/credential"
GITHUB_TOKEN="op://Infrastructure/<owner> GitHub write/token"
```

Blank lines and `#` comments are ignored. `account=` comes first; every other line is
`NAME=op://...`, quoted when the reference holds spaces, and may not contain `$`, a backslash or a
backtick, so `op` never interpolates. Anything else is refused with its line number, never its
content. One file serves every root of the repository; a root that needs other credentials lives
in another repository.

## Deploy variables

A root writes each value a deploy reads (addresses, zone IDs, `KNOWN_HOSTS`) as a GitHub Actions
variable of the deploying repository, which ci-deploy exports with `vars: ${{ toJSON(vars) }}`.
Each repository, environment and name belongs to exactly one root; two roots writing the same
variable undo each other's applies.

```hcl
terraform {
  required_providers {
    github = {
      source  = "integrations/github"
      version = "~> 6.13"
    }
  }
}

provider "github" {
  owner = "<owner>"
}

locals {
  # `ssh-keyscan -p 937 <address>` from a trusted network after first boot, checked against
  # the server's console: one entry per key type the server offers.
  host_public_keys = {
    "192.0.2.10" = ["ssh-ed25519 AAAA...", "ssh-rsa AAAA..."]
  }

  deploy_variables = {
    WEB_SERVER_IPS = join(",", module.web.server_ips)
    KNOWN_HOSTS = join("\n", flatten([
      for ip in module.web.server_ips : [for key in lookup(local.host_public_keys, ip, []) : "[${ip}]:937 ${key}"]
    ]))
  }
}

resource "github_actions_environment_variable" "deploy" {
  for_each = local.deploy_variables

  repository    = "<repo>"
  environment   = "<environment>"
  variable_name = each.key
  value         = each.value

  lifecycle {
    precondition {
      condition     = alltrue([for ip in module.web.server_ips : length(lookup(local.host_public_keys, ip, [])) > 0])
      error_message = "Every address needs its host public keys in local.host_public_keys."
    }
  }
}
```

- **Lists** are joined with `,`, as ci-deploy wrote them before; ci-deploy's host reader accepts
  commas and whitespace.
- **`KNOWN_HOSTS`** is built from a committed map of host public keys whose values are lists,
  one entry per key type the server offers, rendered as one `[address]:port key` line per key,
  never from a scan at plan time. The `precondition` fails the plan when a server has no key in
  the map, so a new server cannot ship a `KNOWN_HOSTS` that refuses it.
- **A public deploying repository** prints the `known-hosts` input in its run logs, so its
  `KNOWN_HOSTS` holds hashed lines instead (ci-deploy README, "In a public repository"): each list
  entry is one whole line `ssh-keyscan -H -p 937 <address>` prints, which hashes `[address]:937`,
  and the root flattens the lists as they are, without the plain prefix.
- **No environment.** A repository without environments (a private repository on GitHub Free)
  uses `github_actions_variable` with `repository`, `variable_name` and `value`.
- **Variables set before the root owned them** are imported, not recreated:

  ```hcl
  variable "imported_variables" {
    type    = set(string)
    default = ["WEB_SERVER_IPS"]
  }

  import {
    for_each = var.imported_variables
    to       = github_actions_environment_variable.deploy[each.key]
    id       = "<repo>:<environment>:${each.key}"
  }
  ```

  The import ID is `<repository>:<environment>:<variable>` for an environment variable (a `:` in
  the environment name is written `??`) and `<repository>:<variable>` for a
  `github_actions_variable`. Tests set `imported_variables = []` ([Tests](#tests)). A root with
  its IDs inline may gate the blocks with a bool instead, `for_each = var.import_live_resources ?
  toset([<id>]) : toset([])`, which the tests set to `false`. Once the import has been applied,
  delete the `import` blocks, the variable that gates them (the bool or the list) and its setting
  in `tests/*.tftest.hcl`: the IDs stay in git history for a state rebuild, since R2 keeps no state
  versions. The account's `r2` root is the exception: it imports each new project's existing
  bucket, so it keeps `imported_buckets` and empties it once each import is applied.

## When something goes wrong

**An apply could not save its state.** OpenTofu writes what it could not upload to
`errored.tfstate` in the root, encrypted like the state, and `tofu-local apply` refuses to run
while that file exists. `tofu state push` reads its input as plaintext and refuses an encrypted
file ("This state file is encrypted and can not be read without an encryption configuration"),
so `tofu-local push-errored <root>` decrypts it first: it builds a throwaway root in a private
temporary directory whose local state is `errored.tfstate` and whose encryption block is the one
above (the same key provider and method names, plus an `unencrypted` fallback for a file written
before the root was encrypted), runs `tofu state pull` there and pipes the result into
`tofu state push -` in the root, which encrypts it again. The plaintext stays in memory and the
pipe; nothing is pushed unless the pull succeeded, and the file is deleted once the push has.

No `-force` is needed: OpenTofu writes `errored.tfstate` with the state's lineage and the serial
it incremented before the upload that failed, and `state push` accepts a state of the same lineage
with a higher serial. It refuses another lineage, an older serial, or the same serial with
different content; if it does, stop and work out which state is right before anything else runs
against the root. An apply that lost the backend usually could not release its lock either, so
`push-errored` then fails to take the lock and prints its ID: once sure that apply has ended, run
`tofu-local unlock <root> <lock id>` and then `push-errored` again. Checked on 2026-12-10 with
OpenTofu 1.13.11 against a local S3 server: an apply cut off from it left an encrypted
`errored.tfstate` (serial 3 over the remote's 1) and its lock; after `unlock`, `push-errored`
pushed it without `-force`, and `tofu-local plan` read the pushed state with no changes.

**A stale lock.** An apply killed mid-run leaves `<key>.tflock`: `tofu-local plan` keeps printing
`apply in progress`, and an apply fails to take the lock, printing its ID. Only the operator
removes it, and only after confirming no apply runs anywhere:
`tofu-local unlock <root> <lock id>`. The agent never unlocks.

## Weekly drift check

A weekly audit, kept outside this repository, plans the roots it lists with `-lock=false` and the
read-only credentials and reports drift. Add each new root to that list when it is created.

## Moving a root to OpenTofu

From v1.15.0 every module in this repository targets OpenTofu only, and the repository is
`marcortola/tofu-modules` (formerly `marcortola/terraform-modules`; GitHub redirects the old
URL, so older tags keep resolving, as long as no repository named
`marcortola/terraform-modules` is created again). A root still on Terraform switches tool in
the pull request that pins v1.15.0 or later. Besides running `tofu` wherever it ran
`terraform` (ci-deploy's `tofu-check` defaults to OpenTofu 1.13.11), that pull request:

1. Points every module `source` at `git::https://github.com/marcortola/tofu-modules.git`,
   with a `ref` of v1.15.0 or later.

2. Locks the providers with OpenTofu for every platform CI and the team run on, and commits
   the lock file. Add one `-platform` per platform in use (`linux_amd64` covers
   GitHub-hosted Ubuntu runners; a Mac on Apple silicon needs `darwin_arm64`):

   ```sh
   rm -f .terraform.lock.hcl
   tofu init -backend=false
   tofu providers lock -platform=linux_amd64 -platform=darwin_arm64
   ```

   The lock file then records `registry.opentofu.org/...` providers only; a
   `registry.terraform.io/...` entry left in it means the old file was kept. `tofu init`
   selects the newest version each constraint allows, not the one the old file recorded:
   compare the `version` lines of both files and name every change in the pull request.

3. Moves the Dependabot entry for the root's `.tf` directories from the `terraform`
   ecosystem to `package-ecosystem: opentofu`. GitHub raises version updates for
   `opentofu`, but no security updates.

4. Leaves no old name behind: `git grep -n terraform-modules` prints nothing in the root's
   repository, docs, `CLAUDE.md`/`AGENTS.md` and workflow comments included.


## Sources

Checked on 2026-12-10.

- OpenTofu S3 backend (`endpoints`, `use_path_style`, `use_lockfile`, the `skip_*` arguments):
  <https://opentofu.org/docs/language/settings/backends/s3/>
- OpenTofu source, lock object `<key>.tflock` written with `If-None-Match`:
  <https://github.com/opentofu/opentofu/blob/main/internal/backend/remote-state/s3/client.go>
- OpenTofu state encryption (variables in the block, the pbkdf2 16-character minimum, `enforced`,
  `fallback`, the `unencrypted` migration): <https://opentofu.org/docs/language/state/encryption/>
- OpenTofu environment variables (`TF_VAR_name`, `TF_ENCRYPTION`):
  <https://opentofu.org/docs/cli/config/environment-variables/>
- OpenTofu `tofu test` (test file `variables`, mock providers):
  <https://opentofu.org/docs/cli/commands/test/>
- OpenTofu source, `errored.tfstate` written through the root's encryption:
  <https://github.com/opentofu/opentofu/blob/main/internal/backend/local/backend_apply.go>
- OpenTofu state locking and `force-unlock`: <https://opentofu.org/docs/language/state/locking/>,
  <https://opentofu.org/docs/cli/commands/force-unlock/>
- OpenTofu `tofu providers lock`, one `-platform` per platform:
  <https://opentofu.org/docs/cli/commands/providers/lock/>
- Cloudflare R2 API tokens (Admin permissions account-wide, Object permissions per bucket,
  secret shown once, jurisdiction endpoints): <https://developers.cloudflare.com/r2/api/tokens/>
- Cloudflare account API tokens (who creates one, the compatibility matrix), checked on 2026-12-31:
  <https://developers.cloudflare.com/fundamentals/api/get-started/account-owned-tokens/>
- Cloudflare R2 object lifecycles (default rule aborting multipart uploads after seven days):
  <https://developers.cloudflare.com/r2/buckets/object-lifecycles/>
- Cloudflare R2 data location (jurisdictions, fixed after creation):
  <https://developers.cloudflare.com/r2/reference/data-location/>
- Cloudflare API, R2 list buckets (per jurisdiction, `cf-r2-jurisdiction` defaults to `default`):
  <https://developers.cloudflare.com/api/resources/r2/subresources/buckets/methods/list>
- Cloudflare provider source, `api_token` preferred to `CLOUDFLARE_API_TOKEN`:
  <https://github.com/cloudflare/terraform-provider-cloudflare/blob/main/internal/provider.go>
- Cloudflare R2 S3 API compatibility (region `auto`, conditional `PutObject`, no
  `PutBucketVersioning`): <https://developers.cloudflare.com/r2/api/s3/api/>
- Cloudflare R2 with the Terraform AWS provider (the three `skip_*` settings):
  <https://developers.cloudflare.com/r2/examples/terraform-aws/>
- integrations/github provider: authentication order (app, `token` or `GITHUB_TOKEN`,
  `gh auth token`, anonymous), `github_actions_environment_variable` and `github_actions_variable`
  import IDs: <https://github.com/integrations/terraform-provider-github/tree/main/docs>
- GitHub fine-grained token permissions (environment variables under "Environments",
  repository variables under "Variables"):
  <https://docs.github.com/en/rest/authentication/permissions-required-for-fine-grained-personal-access-tokens>
- 1Password CLI `op run` (`--env-file`, masking, global `--account`):
  <https://www.1password.dev/cli/reference/commands/run>
- OpenTofu source (v1.13.11), `state push` reading its input with encryption disabled, `state pull`
  writing plaintext, `CheckValidImport` (same lineage and higher serial accepted without
  `-force`), the serial incremented before the upload:
  <https://github.com/opentofu/opentofu/blob/v1.13.11/internal/command/state_push.go>,
  <https://github.com/opentofu/opentofu/blob/v1.13.11/internal/command/state_pull.go>,
  <https://github.com/opentofu/opentofu/blob/v1.13.11/internal/states/statemgr/migrate.go>,
  <https://github.com/opentofu/opentofu/blob/v1.13.11/internal/states/remote/state.go>
- OpenTofu local backend (`path`): <https://opentofu.org/docs/language/settings/backends/local/>
- OpenTofu `tofu init -lockfile=readonly`: <https://opentofu.org/docs/cli/commands/init/>
- OpenTofu environment variables (`TF_CLI_ARGS`, `TF_CLI_ARGS_name`, `TF_DATA_DIR`,
  `TF_WORKSPACE`): <https://opentofu.org/docs/cli/config/environment-variables/>; logging
  (`TF_LOG`, `TF_LOG_CORE`, `TF_LOG_PROVIDER`, `TF_LOG_PATH`):
  <https://opentofu.org/docs/internals/debugging/>
- integrations/github provider v6.13.0, the `gh auth token` fallback run from `GH_PATH` and
  ignored when it fails:
  <https://github.com/integrations/terraform-provider-github/blob/v6.13.0/github/provider.go>;
  `gh` reading its token from the environment, then its config, then the keyring:
  <https://github.com/cli/cli/blob/trunk/internal/config/config.go>
- curl `--config -` (options read from standard input, kept out of the process table):
  <https://curl.se/docs/manpage.html#-K>
- OpenSSH `ssh-keyscan -H` hashing `[host]:port` for a non-default port:
  <https://github.com/openssh/openssh-portable/blob/master/ssh-keyscan.c>; ci-deploy hashed
  `KNOWN_HOSTS` in a public repository:
  <https://github.com/marcortola/ci-deploy/blob/main/README.md>
- Dependabot `opentofu`: updates `.terraform.lock.hcl` when present:
  <https://docs.github.com/en/code-security/reference/supply-chain-security/supported-ecosystems-and-repositories>
- Dependabot supported ecosystems, `opentofu` (version updates, no security updates):
  <https://docs.github.com/en/code-security/reference/supply-chain-security/supported-ecosystems-and-repositories>
