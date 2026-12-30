#!/usr/bin/env bash
# Tests for scripts/ci-runner-host with op, ssh, curl, incus, systemctl and sleep stubbed on PATH
# (ci-runner-host-stubs/): no 1Password, server or network access. The ssh stub runs the host's
# own GARM code against a stubbed API, so adding, replacing and removing are tested end to end.
# Programs the host runs by itself are tested one by one; what the host's half does to the
# operating system needs a real server.
#
#   bash scripts/tests/ci-runner-host.sh
#
# Needs bash, jq, util-linux's flock and GNU coreutils and tar. Exits non-zero when any case fails.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
script=$here/../ci-runner-host
stubs=$here/ci-runner-host-stubs

STUB_SECRET=stub-secret-7f3a9c
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

failures=0
current=

fail() {
  echo "  FAIL [$current] $*" >&2
  failures=$((failures + 1))
}

assert_rc() {
  [[ $rc -eq $1 ]] || fail "exit status $rc, expected $1: $(<"$case_dir/out")"
}

# assert_has <file> <fixed string>: some line of the file contains the string.
assert_has() {
  grep -qF -- "$2" "$1" 2>/dev/null || fail "$(basename "$1") lacks: $2"
}

assert_lacks() {
  ! grep -qF -- "$2" "$1" 2>/dev/null || fail "$(basename "$1") holds: $2"
}

assert_absent() {
  [[ ! -e $1 ]] || fail "$(basename "$1") exists"
}

# assert_garm <jq filter> <expected>: what GARM holds.
assert_garm() {
  local actual
  actual=$(jq --compact-output "$1" "$STUB_HOST/garm.json")
  [[ $actual == "$2" ]] || fail "$1 is $actual, expected $2"
}

# Every case: no key, plain or encoded, reaches the script's output or a command's arguments.
assert_no_secret() {
  local file encoded
  for file in "$case_dir/out" "$STUB_LOG"/*.argv; do
    [[ -e $file ]] || continue
    assert_lacks "$file" "$STUB_SECRET"
    [[ ! -e $STUB_HOST/garm.json ]] || while read -r encoded; do
      assert_lacks "$file" "$encoded"
    done < <(jq --raw-output '.credentials[].app.private_key_bytes' "$STUB_HOST/garm.json")
  done
}

# put_key <vault file> <text>: a key in the PEM form GitHub hands out.
put_key() {
  printf -- '-----%s RSA PRIVATE KEY-----\n%s-%s\n-----%s RSA PRIVATE KEY-----\n' \
    BEGIN "$STUB_SECRET" "$2" END >"$STUB_VAULT/$1"
}

# new_case <name>: an empty host, a vault with the keys of one organization and one personal
# account, and the configuration that names both.
new_case() {
  current=$1
  case_dir=$(mktemp -d "$tmp/case.XXXXXX")
  STUB_LOG=$case_dir/log STUB_VAULT=$case_dir/vault STUB_HOST=$case_dir/host
  export STUB_LOG STUB_VAULT STUB_HOST
  mkdir "$STUB_LOG" "$STUB_VAULT" "$STUB_HOST"
  put_key Infra_org-app_key organization
  put_key "Infra_user app_key" account
  config=$case_dir/config.json
  cat >"$config" <<'JSON'
{
  "host": "203.0.113.10",
  "onepassword_account": "my.1password.eu",
  "places": 4,
  "cpus": 4,
  "memory_gib": 7,
  "scale_set": "ci-runner",
  "entities": [
    {
      "organization": "example-org",
      "app_id": 11,
      "installation_id": 111,
      "private_key": "op://Infra/org-app/key"
    },
    {
      "account": "example-user",
      "repositories": ["app", "site"],
      "app_id": 22,
      "installation_id": 222,
      "private_key": "op://Infra/user app/key"
    }
  ]
}
JSON
}

# edit <jq filter>: changes the configuration.
edit() {
  jq "$1" "$config" >"$case_dir/edited"
  mv "$case_dir/edited" "$config"
}

run() {
  rc=0
  rm -f "$STUB_LOG/writes"
  PATH="$stubs:$PATH" "$script" "$config" >"$case_dir/out" 2>&1 </dev/null || rc=$?
}

# --- Install and update ---

new_case installs_every_entity
run
assert_rc 0
assert_has "$STUB_LOG/op.argv" "read --account my.1password.eu op://Infra/user app/key"
assert_has "$STUB_LOG/ssh.argv" "-p 937"
assert_has "$STUB_LOG/ssh.argv" "kamal@203.0.113.10 sudo /var/lib/ci-runner/source/converge"
assert_garm '[.credentials[] | [.name, .auth_type, .app.app_id, .app.installation_id]]' \
  '[["example-org","app",11,111],["example-user","app",22,222]]'
assert_garm '[.organizations[] | [.name, .credentials_name]]' '[["example-org","example-org"]]'
assert_garm '[.repositories[] | [.owner, .name, .credentials_name]]' \
  '[["example-user","app","example-user"],["example-user","site","example-user"]]'
assert_garm '[.sets[] | [.name, .max_runners, .enabled]]' \
  '[["ci-runner",4,true],["ci-runner",4,true],["ci-runner",4,true]]'
jq --raw-output '.credentials[0].app.private_key_bytes | @base64d' "$STUB_HOST/garm.json" |
  cmp --silent - <(cat "$STUB_VAULT/Infra_org-app_key" && echo) || fail "the key arrived changed"
assert_no_secret

current=second_run_changes_nothing
run
assert_rc 0
assert_has "$case_dir/out" "no changes"
assert_absent "$STUB_LOG/writes"

current=replaced_key_reaches_its_app_only
put_key "Infra_user app_key" replacement
run
assert_rc 0
assert_has "$case_dir/out" "changes made: 1"
assert_has "$STUB_LOG/writes" "PUT /github/credentials/2"
assert_garm '.credentials[1].app.private_key_bytes | @base64d | contains("replacement")' true
assert_no_secret

current=number_of_places_updates_the_scale_sets
edit '.places = 2'
run
assert_rc 0
assert_garm '[.sets[].max_runners]' '[2,2,2]'

# --- Removal ---

new_case removes_what_the_configuration_drops
run
edit 'del(.entities[0]) | .entities[0].repositories = ["app"]'
run
assert_rc 0
assert_garm '[.organizations, [.repositories[].name], [.credentials[].name], (.sets | length)]' \
  '[[],["app"],["example-user"],1]'
assert_absent "$STUB_HOST/digests/example-org"
assert_no_secret

current=empty_list_removes_everything
edit '.entities = []'
run
assert_rc 0
assert_garm '[.repositories, .credentials, .sets]' '[[],[],[]]'

new_case renamed_scale_set_replaces_the_old_one
run
edit '.scale_set = "other"'
run
assert_rc 0
assert_garm '[.sets[].name]' '["other","other","other"]'

new_case removal_waits_for_the_running_job
run
touch "$STUB_HOST/job-running"
edit 'del(.entities[0])'
run
assert_rc 0
assert_has "$STUB_LOG/sleep.argv" "10"
assert_garm '.organizations' '[]'

new_case removal_survives_a_refusal_from_github
run
touch "$STUB_HOST/github-refuses"
edit 'del(.entities[0])'
run
assert_rc 0
assert_has "$case_dir/out" "warning: GitHub may still list scale set ci-runner of example-org"
assert_garm '.organizations' '[]'

# --- Refusals, all before the host is touched ---

# refused <name> <jq filter> <message>
refused() {
  new_case "$1"
  edit "$2"
  run
  assert_rc 1
  assert_has "$case_dir/out" "$3"
  assert_absent "$STUB_LOG/op.argv"
  assert_absent "$STUB_LOG/ssh.argv"
  assert_no_secret
}

refused refuses_a_key_in_the_file ".entities[0].private_key = \"$STUB_SECRET\"" \
  "entities[0]: private_key is not an op:// reference"
refused refuses_an_unknown_field '.image = "x"' 'unknown field "image"'
refused refuses_a_missing_number 'del(.places)' "places is not a number"
refused refuses_a_host_ssh_reads_as_an_option '.host = "-oProxyCommand=x"' "host is not an address"
refused refuses_an_entity_of_both_kinds '.entities[0].account = "x"' \
  "entities[0]: needs either organization or account"
refused refuses_an_account_without_repositories 'del(.entities[1].repositories)' \
  "entities[1]: repositories is not a list"
refused refuses_an_owner_named_twice '.entities[1].account = "Example-Org"' "names example-org twice"

new_case refuses_what_is_not_json
echo "{" >"$config"
run
assert_rc 1
assert_has "$case_dir/out" "not valid JSON"

new_case stops_when_a_key_cannot_be_read
rm "$STUB_VAULT/Infra_user app_key"
run
assert_rc 1
assert_has "$case_dir/out" "could not read the private key of entities[1]"
assert_absent "$STUB_LOG/ssh.argv"
assert_no_secret

new_case stops_when_the_item_holds_no_key
echo "$STUB_SECRET" >"$STUB_VAULT/Infra_org-app_key"
run
assert_rc 1
assert_has "$case_dir/out" "entities[0] is not a private key"
assert_absent "$STUB_LOG/ssh.argv"
assert_no_secret

new_case fails_when_the_host_does_not_answer
touch "$STUB_LOG/unreachable"
run
assert_rc 1
assert_has "$case_dir/out" "could not copy"

new_case refuses_xtrace
rc=0
PATH="$stubs:$PATH" bash -x "$script" "$config" >"$case_dir/out" 2>&1 || rc=$?
assert_rc 1
assert_absent "$STUB_LOG/op.argv"

# Incus lets containers created together pass the host's limit, so GARM's provider makes one at
# a time.
new_case containers_are_created_one_at_a_time
cp "$here/../ci-runner-host.d/root/usr/local/lib/ci-runner/run-provider" "$case_dir"
cat >"$case_dir/garm-provider-incus" <<'PROVIDER'
#!/usr/bin/env bash
cd "$(dirname "$0")" || exit
mkdir creating || touch overlap
sleep 0.3
rmdir creating
echo created >>created
PROVIDER
chmod +x "$case_dir/garm-provider-incus"
for _ in 1 2 3; do
  GARM_COMMAND=CreateInstance bash "$case_dir/run-provider" 2>/dev/null &
done
wait
assert_absent "$case_dir/overlap"
[[ $(wc -l <"$case_dir/created") -eq 3 ]] || fail "not every container was created"

# host_program <name>: makes a copy of the program in the case's host that keeps to that host.
host_program() {
  sed --expression "s|/usr/local/lib/ci-runner|$STUB_HOST|g" \
    --expression "s|/run/lock|$STUB_HOST|g" \
    --expression "s|/etc/ci-runner/garm-admin-password|$STUB_HOST/password|g" \
    "$here/../ci-runner-host.d/root/usr/local/lib/ci-runner/$1" >"$STUB_HOST/$1"
}

new_case reboot_waits_for_a_running_install
run
rm -f "$STUB_LOG/writes"
host_program garm-api
host_program reboot-when-idle
exec 8>"$STUB_HOST/ci-runner-host"
flock 8
PATH="$stubs:$PATH" bash "$STUB_HOST/reboot-when-idle" 8>&- &
sleep 1
assert_absent "$STUB_LOG/writes"
assert_absent "$STUB_LOG/systemctl.argv"
exec 8>&-
wait $! || fail "the reboot failed after the install"
assert_garm '[.sets[].enabled]' '[false,false,false]'
assert_has "$STUB_LOG/systemctl.argv" "reboot"

# build_image [<text>]: rebuilds the job image over an old one; the incus command that contains
# the text fails.
build_image() {
  host_program build-image
  touch "$STUB_HOST/job-image" "$STUB_HOST/check-image"
  echo '[{"fingerprint": "old", "aliases": [{"name": "ci-runner"}],
    "properties": {"ci-runner.recipe": "stub"}},
    {"fingerprint": "ubuntu", "aliases": [], "properties": {}}]' >"$STUB_HOST/images.json"
  [[ $# -eq 0 ]] || echo "$1" >"$STUB_HOST/incus-fails"
  rc=0
  PATH="$stubs:$PATH" bash "$STUB_HOST/build-image" >"$case_dir/out" 2>&1 || rc=$?
}

# assert_images <expected>: the images left, each with its aliases.
assert_images() {
  local actual
  actual=$(jq --compact-output '[.[] | [.fingerprint, .aliases[].name]]' "$STUB_HOST/images.json")
  [[ $actual == "$1" ]] || fail "the images are $actual, expected $1"
}

new_case new_image_replaces_the_old_one
build_image
assert_rc 0
assert_images '[["ubuntu"],["new","ci-runner"]]'

for step in "exec ci-runner-test" "image alias delete" "--request PUT"; do
  new_case "old_image_stays_when_a_build_stops_at: $step"
  build_image "$step"
  assert_rc 1
  assert_images '[["old","ci-runner"],["ubuntu"]]'
done

new_case usage_without_a_file
rc=0
PATH="$stubs:$PATH" "$script" >"$case_dir/out" 2>&1 || rc=$?
assert_rc 2

if [[ $failures -gt 0 ]]; then
  echo "ci-runner-host tests: $failures failed" >&2
  exit 1
fi
echo "ci-runner-host tests: all passed"
