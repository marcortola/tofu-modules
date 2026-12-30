# AGENTS.md

Conventions this repository follows. [README.md](README.md) documents each module's inputs,
outputs and notes; [docs/state-backend.md](docs/state-backend.md) documents the roots' R2 state
backend and `tofu-local`.

## Layout

- One module per directory under `modules/<provider>/<name>/`, split into `main.tf`,
  `variables.tf`, `outputs.tf` and `versions.tf`, with its tests, where it has any, in
  `tests/`.
- `versions.tf` requires OpenTofu `>= 1.10.0` and constrains each provider it declares with
  `~>`. Modules hold no lock file.
- The three server modules render `cloudinit/shared.tpl` through `templatefile()` as the first
  cloud-config part. `server.yml` is the second part of `server-stateless` and `server-stateful`;
  `ci-runner`, which runs no Docker, has its own.
- `scripts/ci-runner-host.d/` is what `ci-runner-host` copies to a server: `root/` is laid out as
  the server's file system, and `converge` installs it.
- Content stays project-neutral: no consumer project's name in code, docs, commits or PRs.

## Hardening playbook

The server modules implement version 5.4.0 of the infrastructure hardening playbook
(`marcortola/boilerplates`, `saas/infrastructure/docs/hardening-playbook.md`); `cloudflare/edge`
implements version 5.7.0's Step 2 skip of the ACME HTTP-01 challenge path.

## Inputs and behaviour

- New variables carry a `description`; inputs with a fixed format (SSH keys, CIDR blocks,
  bucket policies) carry `validation` blocks.
- `user_data`, `ssh_keys` and `public_net` (and `image` in `server-stateful`) are in
  `ignore_changes`, so a cloud-init change reaches newly created servers only. The README
  notes, and the description of any variable it adds, say so.
- A new input defaults to the previous behaviour, and its README note names the first release
  that has it ("v1.14.0 or later").
- Every data source a module reads and every resource a plan refreshes must be readable with the
  roots' read-only plan token ([docs/state-backend.md](docs/state-backend.md)). A value whose
  endpoint needs a write permission is built locally, as `cloudflare/access` builds the tunnel
  token from its own secret, or left out.

## Tests

- `tofu test` with `mock_provider`, so tests need no credentials. A `run` uses
  `command = plan`, or `command = apply` against the mock when it reads a value unknown at
  plan time. One `tests/<concern>.tftest.hcl` per concern, `run` names in snake case stating
  the behaviour.
- The cloud-init render tests compare `local.shared_cloud_config` byte for byte with
  `cloudinit/testdata/shared-v<release>.golden` and state each other case as the exact lines it
  adds to that golden. A release that changes the default render replaces the golden.
- `cloudflare/auth`'s Worker code has Node tests: `node --test 'modules/cloudflare/auth/**/*.test.js'`.

## Checks

CI (`.github/workflows/validate.yml`) runs, per module, `tofu init -backend=false` and
`tofu validate`, plus `tofu test` in each module that has `tests/*.tftest.hcl`;
`tofu fmt -check -recursive` at the root; all three in `examples/r2-root`; and shellcheck plus
`scripts/tests/<name>.sh` for each of `tofu-local` and `ci-runner-host`. Run the checks a change
reaches before pushing, with the devShell's OpenTofu (`direnv allow` or `nix develop`) or a
native one.

## Releases

- Conventional commits; a breaking change is `feat!:`.
- Releases are `vX.Y.Z` tags on `main`; `release.yml` publishes the GitHub release. Consumers pin
  a tag with `?ref=vX.Y.Z`.
- Workflow actions are pinned to a full commit SHA with the version as a comment
  (`@<sha> # vX.Y.Z`); monthly Dependabot version updates keep them current, since
  Dependabot raises no security updates for SHA-pinned actions.
