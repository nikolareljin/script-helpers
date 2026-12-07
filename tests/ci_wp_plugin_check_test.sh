#!/usr/bin/env bash
# SCRIPT: ci_wp_plugin_check_test.sh
# DESCRIPTION: Asserts ci_wp_plugin_check.sh loads WP-CLI config a way WP-CLI supports.
# USAGE: bash tests/ci_wp_plugin_check_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_wp_plugin_check_test.sh
# ----------------------------------------------------
#
# The helper passed `wp --config=<path>`. WP-CLI has no such parameter and
# refuses the command before it runs:
#
#   $ wp --config=/tmp/wp-cli.yml core version
#   Error: Parameter errors:
#    unknown --config parameter
#
# The supported mechanism is WP_CLI_CONFIG_PATH, which the helper already
# exported on every `docker run` while also passing the argument that broke it.
#
# Not every command surfaces this. `wp cli version` accepts `--config` without
# complaint, which is why the smoke test below runs `wp core version`.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

SCRIPT="scripts/ci_wp_plugin_check.sh"
failures=0
note()  { echo "[ci_wp_plugin_check_test] $*"; }
# A failure prints the output under test, hostile lines included. Shown so
# that none runs as a workflow command in the log of the CI running this test.
error() {
  printf '%s\n' "[ci_wp_plugin_check_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}

# 1. No wp invocation may pass --config.
if grep -n -- 'wp --config' "$SCRIPT" >/dev/null 2>&1; then
  error "$SCRIPT passes --config to wp, which WP-CLI does not accept:"
  grep -n -- 'wp --config' "$SCRIPT" | sed 's/^/    /' >&2
else
  note "no wp invocation passes --config"
fi

# 2. And the replacement must actually be set. Dropping --config without
#    exporting WP_CLI_CONFIG_PATH swaps a loud failure for a silent one: WP-CLI
#    would run with default config and never say the file was ignored.
wp_runs=$(grep -c 'WP_CLI_CONFIG_CONTENTS=' "$SCRIPT")
wp_paths=$(grep -c 'WP_CLI_CONFIG_PATH=' "$SCRIPT")
if [[ "$wp_runs" -gt 0 && "$wp_runs" -eq "$wp_paths" ]]; then
  note "all $wp_runs wp container invocations export WP_CLI_CONFIG_PATH"
else
  error "$wp_runs invocations write a config but only $wp_paths say where to read it"
fi

# 3. Last run's reports must be cleared. out_dir persists between runs, and a
#    run whose check produces nothing discards its output rather than
#    installing it, so a stale file would be read as this run's findings.
if grep -q 'rm -f -- "${out_dir}/plugin-check.json"' "$SCRIPT"; then
  note "previous reports are cleared before the run"
else
  error "$SCRIPT never removes a previous plugin-check.json; stale findings would be reported as current"
fi

# 4. Smoke test: the payload the helper actually ships, run in the real image.
#    Extracted from the script rather than retyped, so editing the helper
#    without editing this test cannot leave the test passing on old text.
payload="$(sed -n "s/.*sh -c '\(.*\)' -- \"\\\$@\".*/\1/p" "$SCRIPT" | sed -n 1p)"
if [[ -z "$payload" ]]; then
  error "could not extract the wp payload from $SCRIPT; the test would assert nothing"
elif ! docker info >/dev/null 2>&1; then
  # The macOS runner has no Docker daemon, and the repository's convention for
  # that is to skip rather than fail -- see docker_install_test.sh. The smoke
  # test is not optional, it is enforced on the Linux leg, which has one. A
  # host where docker exists but the run fails is a failure, not a skip.
  note "SKIP the smoke test -- Docker is not usable on this host; the Linux leg is where it runs"
else
  out="$(docker run --rm --entrypoint sh \
    -e WP_CLI_CONFIG_CONTENTS='color: false' \
    -e WP_CLI_CONFIG_PATH=/tmp/wp-cli.yml \
    wordpress:cli -c "$payload" -- core version 2>&1)"
  # `wp core version` on a container with no WordPress installed still fails,
  # and should: the assertion is about which failure. A parameter error means
  # the command never ran at all.
  # -E, not a BRE with \|: BSD grep does not read that as alternation, so on
  # macOS the pattern would be taken literally and never match -- a false pass.
  if grep -qiE 'unknown --config parameter|Parameter errors' <<<"$out"; then
    error "wp rejected the command before running it:"
    sed 's/^/    /' <<<"$out" >&2
  else
    note "wp accepted the command; config is loaded from the environment"
  fi
fi

# 5. The exclusion flags must reach `wp plugin check`, and must be absent when
#    nothing was asked for. `--exclude-files=` with an empty value makes
#    plugin-check treat the empty string as a filename and skip nothing, which
#    looks like it worked.
argv_case() {   # <label> <expect: yes|no> [extra args...]
  local label="$1" expect="$2"; shift 2
  local dir; dir="$(mktemp -d)"
  mkdir -p "$dir/bin" "$dir/proj"
  # The helper refuses a compose file that is not there, before it ever builds
  # the check command. A stub is enough: docker is the stand-in below.
  printf 'services:\n  wpcli:\n    image: wordpress:cli\n' > "$dir/compose.yml"
  cat > "$dir/bin/docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "$dir/argv"
EOF
  chmod +x "$dir/bin/docker"
  : > "$dir/argv"
  PATH="$dir/bin:$PATH" bash "$SCRIPT" \
    --compose-file "$dir/compose.yml" --plugin-slug "p/p.php" \
    --plugin-src "$dir/proj" --out-dir "$dir/out" --db-wait-seconds 1 \
    --cleanup false "$@" >/dev/null 2>&1

  # The run must have reached `wp plugin check` at all. Asserting only that a
  # flag is absent passes just as well when the helper died before that step,
  # and `[[ -n "$x" ]] && arr+=(...)` under `set -e` is exactly that shape.
  if grep -qx -- 'check' "$dir/argv" 2>/dev/null; then
    note "$label: the run reached wp plugin check"
  else
    error "$label: the run never reached wp plugin check, so the flag assertions prove nothing"
  fi

  # Both flags, separately. Asserting only one meant the other could be
  # dropped entirely with the suite still green -- checked by doing it.
  local flag found
  for flag in --exclude-directories --exclude-files; do
    found=no
    grep -q -- "${flag}=" "$dir/argv" 2>/dev/null && found=yes
    if [[ "$found" == "$expect" ]]; then
      note "$label: ${flag} present=$found, as expected"
    else
      error "$label: ${flag} present=$found, expected $expect"
    fi
  done
  if [[ "$expect" == "no" ]] && grep -qE -- '--exclude-(files|directories)=$' "$dir/argv" 2>/dev/null; then
    error "$label: an empty exclusion flag was passed; plugin-check would skip nothing"
  fi
  rm -rf "$dir"
}

argv_case "with exclusions" yes --exclude-directories "vendor,test" --exclude-files ".gitignore"
argv_case "without exclusions" no
# An empty password leaves the array of `exec` environment arguments empty.
# bash 3.2 calls "${empty[@]}" an unbound variable under `set -u`, and the run
# stopped at the database wait (scripts/local_test_bash32.sh shows it).
argv_case "empty database password" no --db-password ''

# 6. The plugin-check install retries. It downloads inside the container, where
#    a DNS miss shows up as 'Download failed. "A valid URL was not provided."',
#    and a single attempt turned that blip into a failed check. The function is
#    extracted from the script and run against a stub run_wp, so the test runs
#    the shipped code and needs no Docker.
install_fn="$(sed -n '/^install_plugin_check() {$/,/^}$/p' "$SCRIPT")"
if [[ -z "$install_fn" ]]; then
  error "could not extract install_plugin_check from $SCRIPT; the retry is untested"
else
  retry_case() {
    local label="$1" fail_first="$2" attempts="$3" want_rc="$4" want_calls="$5"
    local calls_file rc calls
    calls_file="$(mktemp)"
    # The stubs and settings are read by the eval'd function, which shellcheck
    # cannot see.
    # shellcheck disable=SC2034,SC2317
    rc="$(
      calls=0
      run_wp() { calls=$((calls + 1)); echo "$calls" > "$calls_file"; [[ "$calls" -gt "$fail_first" ]]; }
      log_warn() { :; }
      sleep() { :; }
      plugin_check_install_attempts="$attempts"
      plugin_check_retry_delay=5
      eval "$install_fn"
      install_plugin_check >/dev/null 2>&1
      echo $?
    )"
    calls="$(cat "$calls_file")"; rm -f "$calls_file"
    if [[ "$rc" == "$want_rc" && "$calls" == "$want_calls" ]]; then
      note "plugin-check install: $label (rc $rc after $calls attempt(s))"
    else
      error "plugin-check install: $label: rc $rc after $calls attempt(s), want rc $want_rc after $want_calls"
    fi
  }
  retry_case "first try works" 0 3 0 1
  retry_case "two DNS misses, then works" 2 3 0 3
  retry_case "always fails, stops at the limit" 9 3 1 3
  retry_case "one attempt configured" 9 1 1 1
fi

# 7. Bad retry settings and numeric options exit 2 before anything runs.
#    08 is the case that matters: bash arithmetic reads it as bad octal.
for bad in "PLUGIN_CHECK_RETRY_DELAY=08" "PLUGIN_CHECK_RETRY_DELAY=-1" \
           "PLUGIN_CHECK_INSTALL_ATTEMPTS=0" "PLUGIN_CHECK_INSTALL_ATTEMPTS=abc"; do
  out="$(env "$bad" bash "$SCRIPT" --plugin-slug probe --compose-file /nonexistent 2>&1)"
  rc=$?
  if [[ $rc -eq 2 && "$out" == *PLUGIN_CHECK_INSTALL_ATTEMPTS* ]]; then
    note "$bad refused (rc 2)"
  else
    error "$bad: rc $rc, want 2 with the retry-settings message; output: $out"
  fi
done
for bad in "--host-port 08" "--db-wait-seconds 09" "--db-wait-seconds 0"; do
  # shellcheck disable=SC2086 # split the option from its value on purpose
  out="$(bash "$SCRIPT" --plugin-slug probe --compose-file /nonexistent $bad 2>&1)"
  rc=$?
  if [[ $rc -eq 2 && "$out" == *"Invalid value for ${bad%% *}"* ]]; then
    note "$bad refused (rc 2)"
  else
    error "$bad: rc $rc, want 2 with 'Invalid value for ${bad%% *}'; output: $out"
  fi
done

# 8. Text the plugin chose runs no GitHub workflow command. docker is a
#    stand-in for compose and wp-cli: every call prints the output of
#    tests/fixtures/hostile_tool.sh (every shape of command, a CR-split line,
#    a CRLF line, a line on stderr, no final newline), and `wp plugin check`
#    also prints the report in $STUB_REPORT on stdout.
#    commands: what a runner would run from $out (see
#    tests/fixtures/workflow_commands.awk). "BLOCKS: <n>" alone means none.
commands() { tr '\r' '\n' <<<"$out" | awk -f "$ROOT_DIR/tests/fixtures/workflow_commands.awk"; }
expect_line() {   # <ERE> <label>
  if grep -E -- "$1" <<<"$out" >/dev/null; then note "ok: $2"; else error "$2: no line matches [$1] in:"$'\n'"$out"; fi
}
hostile="$ROOT_DIR/tests/fixtures/hostile_tool.sh"
h="$(mktemp -d)"
mkdir -p "$h/bin" "$h/proj"
printf 'services:\n  wpcli:\n    image: wordpress:cli\n' > "$h/compose.yml"
cat > "$h/bin/docker" <<EOF
#!/usr/bin/env bash
case "\$*" in
  "compose version") exit 0 ;;
  *--format=json*) bash "$hostile" >&2; cat "\$STUB_REPORT"; exit "\${STUB_CHECK_RC:-0}" ;;
  *eval-file*) bash "$hostile" >&2; printf '{"checks":{}}\n' ;;
  *) bash "$hostile" ;;
esac
EOF
chmod +x "$h/bin/docker"
extra=()
hostile_run() {   # reads the extra array -> sets out, rc
  out="$(PATH="$h/bin:$PATH" bash "$SCRIPT" \
    --compose-file "$h/compose.yml" --plugin-slug "p/p.php" \
    --plugin-src "$h/proj" --out-dir "$h/out" --db-wait-seconds 1 \
    --meta-check-script /tmp/meta.php --fail-on-findings true ${extra[@]+"${extra[@]}"} 2>&1)"; rc=$?
}

# A report whose FILE header is a hostile name and whose section is not a
# list: the parse error quotes the name.
printf 'FILE: ##[error]f.php\n{"not":"a list"}\n' > "$h/report"
export STUB_REPORT="$h/report"
extra=(--php-lint-command "bash '$hostile'" --phpcs-warning-command "HOSTILE_RC=1 bash '$hostile'" --phpunit-command "bash '$hostile'")
GITHUB_ACTIONS=true hostile_run
[[ $rc -eq 5 ]] && note "ok: hostile run, CI: an unreadable report exits 5" || error "hostile run, CI: exit $rc, want 5:"$'\n'"$out"
for prefix in php-lint phpcs phpunit compose wp; do
  expect_line "^$prefix: ::error::pwned\$" "hostile run, CI: $prefix output has the prefix"
done
expect_line '^plugin-check: .*the section for ##\?error\]f\.php is not a list of entries$' "hostile run, CI: a file name in a parse error is inert"
got="$(commands)"
if [[ "$got" =~ ^BLOCKS:\ [1-9][0-9]*$ ]]; then
  note "ok: hostile run, CI: every block is closed and no command is outside one ($got)"
else
  error "hostile run, CI: want only BLOCKS: <n>, got [$got] from:"$'\n'"$out"
fi
if [[ "$(cat "$h/out/plugin-check.json")" == "$(cat "$h/report")" ]]; then
  note "ok: the report on stdout of wp reaches plugin-check.json unchanged"
else
  error "plugin-check.json is not what wp printed: $(cat "$h/out/plugin-check.json" 2>&1)"
fi
if [[ "$(cat "$h/out/meta-check.json")" == '{"checks":{}}' ]]; then
  note "ok: the meta-check JSON reaches meta-check.json unchanged"
else
  error "meta-check.json is not what wp printed: $(cat "$h/out/meta-check.json" 2>&1)"
fi
extra=(--php-lint-command "bash '$hostile'" --phpunit-command "bash '$hostile'")
# In a subshell, so GITHUB_ACTIONS of the CI running this test stays set after.
( unset GITHUB_ACTIONS; hostile_run; printf '%s\n' "$out" > "$h/plain.out" )
out="$(cat "$h/plain.out")"
got="$(commands)"
[[ "$got" == "BLOCKS: 0" ]] && note "ok: hostile run, no GITHUB_ACTIONS: no line is a command" \
  || error "hostile run, no GITHUB_ACTIONS: want [BLOCKS: 0], got [$got] from:"$'\n'"$out"
expect_line '^wp: ##\?error\]x$' "hostile run: ##[ is broken"

# Exit codes survive the filter: a failing lint command, findings, a clean run.
extra=(--php-lint-command "HOSTILE_RC=6 bash '$hostile'")
GITHUB_ACTIONS=true hostile_run
extra=()
[[ $rc -eq 6 ]] && note "ok: a failing lint command exits with its own code 6" || error "failing lint: exit $rc, want 6:"$'\n'"$out"
printf 'FILE: a.php\n[{"line":1,"type":"ERROR","code":"X","message":"::error::m"}]\n' > "$h/report"
GITHUB_ACTIONS=true hostile_run
[[ $rc -eq 4 ]] && note "ok: findings exit 4" || error "findings: exit $rc, want 4:"$'\n'"$out"
expect_line '^plugin-check: Plugin checks reported 1 error\(s\), 0 warning\(s\) across 1 file\(s\)$' "findings: the verdict line is printed"
printf 'FILE: a.php\n[{"line":1,"type":"WARNING","code":"X","message":"m"}]\n' > "$h/report"
GITHUB_ACTIONS=true hostile_run
[[ $rc -eq 0 ]] && note "ok: warnings alone exit 0" || error "warnings alone: exit $rc, want 0:"$'\n'"$out"
expect_line '^plugin-check: No plugin-check errors detected' "warnings alone: the verdict line is printed"
unset STUB_REPORT
rm -rf -- "$h"

if [[ $failures -gt 0 ]]; then
  echo "[ci_wp_plugin_check_test] FAILED ($failures)" >&2
  exit 1
fi
echo "[ci_wp_plugin_check_test] OK"
