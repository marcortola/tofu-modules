# AGENTS.md

Conventions this repository follows. [README.md](README.md) documents each module's inputs,
outputs and notes; [docs/state-backend.md](docs/state-backend.md) documents the roots' R2 state
backend and `tofu-local`.

## Layout

- One module per directory under `modules/<provider>/<name>/`, split into `main.tf`,
  `variables.tf`, `outputs.tf` and `versions.tf`, with its tests in `tests/`.
- `versions.tf` requires OpenTofu `>= 1.10.0` and constrains each provider with `~>`. Modules
  hold no lock file.
- Both server modules render the shared cloud-init in `cloudinit/`: `shared.tpl` through
  `templatefile()` as the first cloud-config part, `server.yml` as the second.
- Content stays project-neutral: no consumer project's name in code, docs, commits or PRs.

## Hardening playbook

The server modules implement version 5.3.0 of the infrastructure hardening playbook
(`marcortola/boilerplates`, `saas/infrastructure/docs/hardening-playbook.md`).

## Inputs and behaviour

- Variables carry a `description`; inputs with a fixed format (SSH keys, CIDR blocks, bucket
  policies) carry `validation` blocks.
- `user_data`, `ssh_keys` and `public_net` (and `image` in `server-stateful`) are in
  `ignore_changes`, so a cloud-init change reaches newly created servers only. The README
  notes, and the description of any variable it adds, say so.
- A new input defaults to the previous behaviour, and its README note names the first release
  that has it ("v1.14.0 or later").

## Tests

- Plan-only `tofu test` with `mock_provider`, so tests need no credentials; one
  `tests/<concern>.tftest.hcl` per concern, `run` names in snake case stating the behaviour.
- The cloud-init render tests compare `local.shared_cloud_config` byte for byte with
  `cloudinit/testdata/shared-v<release>.golden` and state each other case as the exact lines it
  adds to that golden. A release that changes the default render replaces the golden.
- `cloudflare/auth`'s Worker code has Node tests: `node --test 'modules/cloudflare/auth/**/*.test.js'`.

## Checks

CI (`.github/workflows/validate.yml`) runs, per module, `tofu init -backend=false`,
`tofu validate` and `tofu test`; `tofu fmt -check -recursive` at the root; the same three in
`examples/r2-root`; and shellcheck plus `scripts/tests/tofu-local.sh` for `tofu-local`. Run the
checks a change reaches before pushing, with the devShell's OpenTofu (`direnv allow` or
`nix develop`) or a native one.

## Releases

- Conventional commits; a breaking change is `feat!:`.
- Releases are `vX.Y.Z` tags on `main`; `release.yml` publishes the GitHub release. Consumers pin
  a tag with `?ref=vX.Y.Z`.
- Workflow actions are pinned to a full commit SHA with the version as a comment
  (`@<sha> # vX.Y.Z`); Dependabot's `github-actions` ecosystem keeps them current.
