#!/usr/bin/env bash
# SCRIPT: ci_wp_smoke_test.sh
# DESCRIPTION: Tests scripts/ci_wp_smoke.sh with docker, wp and curl stand-ins, and against a real WordPress stack when the pinned images are at hand.
# USAGE: bash tests/ci_wp_smoke_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_wp_smoke_test.sh
# ----------------------------------------------------
#
# The docker stand-in takes the docker compose calls of the script and hands
# "exec <service> wp ..." and "exec <service> curl ..." to the wp and curl
# stand-ins, which keep the state of a WordPress (active, multisite, a
# debug.log) in a directory. The real cases start the stack from the images
# pinned in lib/ci_defaults.sh with generated fixture plugins. They run only
# when docker compose works and every image is already pulled (no network in
# tests); otherwise they say SKIP. WP_SMOKE_TEST_SKIP_REAL=1 skips them too.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

SCRIPT="$ROOT_DIR/scripts/ci_wp_smoke.sh"
PHP_FILE="$ROOT_DIR/scripts/wp_smoke.php"
failures=0
note()  { echo "[ci_wp_smoke_test] $*"; }
error() { echo "[ci_wp_smoke_test][ERROR] $*" >&2; failures=$((failures+1)); }

for f in "$SCRIPT" "$PHP_FILE"; do
  if [[ ! -f "$f" ]]; then
    error "$f is missing"
    exit 1
  fi
done

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf -- "$tmp"; fi' EXIT

unset CI GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_OUTPUT WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES
cd "$tmp" || exit 1

# shellcheck source=/dev/null
source "$ROOT_DIR/lib/ci_defaults.sh"
WP_IMAGE="$CI_DEFAULT_WP_IMAGE"; DB_IMAGE="$CI_DEFAULT_WP_DB_IMAGE"; CLI_IMAGE="$CI_DEFAULT_WP_CLI_IMAGE"

# ---------------------------------------------------------- the stand-ins
# STUB_REC: what was called. STUB_STATE: the WordPress (active, multisite,
# debug.log). What a stand-in does is set with STUB_* variables:
#   STUB_UP_FAIL STUB_NO_COMPOSE STUB_INSTALL_FAIL STUB_CONVERT_FAIL
#   STUB_ACTIVATE_FAIL STUB_NOT_ACTIVE STUB_NET_ACTIVATE_FAIL
#   STUB_DEACTIVATE_FAIL STUB_UNINSTALL_FAIL STUB_LOGIN_FAIL STUB_HANG
#   STUB_WP_STDERR      text wp prints on stderr while activating (printf %b)
#   STUB_BASE_PAGES     admin pages without the plugin, one per line
#   STUB_PAGES          admin pages the plugin adds, one per line
#   STUB_REPORT_BROKEN  the pages answer is no report once the plugin is active
#   STUB_LEFTOVERS      option names left after uninstall, one per line
#   STUB_BASE_CODES     "<url ending>=<status>" lines, always
#   STUB_CODES          the same, while the plugin is active
#   STUB_LOG_ALWAYS     debug.log lines every page load writes (printf %b)
#   STUB_LOG_ACTIVE     the same, while the plugin is active
#   STUB_LOG_MS         the same, while it is active on multisite
mkdir -p "$tmp/bin" "$tmp/dockerbin"
cat > "$tmp/dockerbin/docker" <<'EOF'
#!/usr/bin/env bash
rec="$STUB_REC"
printf '%s\n' "$*" >> "$rec/docker.log"
printf '%s|%s|%s\n' "${COMPOSE_FILE-unset}" "${COMPOSE_PROJECT_NAME-unset}" "${COMPOSE_PROFILES-unset}" >> "$rec/compose.env"
[[ "${1:-}" == compose ]] || exit 0
shift
if [[ "${1:-}" == version ]]; then [[ -z "${STUB_NO_COMPOSE:-}" ]]; exit $?; fi
project=""; file=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -p) project="$2"; shift 2 ;;
    --project-directory) shift 2 ;;
    -f) file="$2"; shift 2 ;;
    *) break ;;
  esac
done
sub="${1:-}"; shift
case "$sub" in
  up)
    cp "$file" "$rec/compose.yml"
    printf '%s\n' "$project" >> "$rec/projects"
    if [[ -n "${STUB_UP_FAIL:-}" ]]; then echo "pull access denied" >&2; exit 1; fi ;;
  down) printf '%s down %s\n' "$project" "$*" >> "$rec/down" ;;
  exec)
    opts=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -T) opts="$opts -T"; shift ;;
        -w|-e) opts="$opts $1 $2"; shift 2 ;;
        *) break ;;
      esac
    done
    service="$1"; cmd="$2"; shift 2
    case "$cmd" in
      wp)
        printf '%s|%s|%s\n' "$service" "$opts" "$*" >> "$rec/wp.log"
        [[ "$service" == wpcli ]] || exit 9
        exec "$STUB_BIN/wp" "$@" ;;
      curl)
        [[ "$service" == wordpress ]] || exit 9
        exec "$STUB_BIN/curl" "$@" ;;
      sh)
        case "${2:-}" in
          *"cat > "*) cat > "$rec/mu-plugin.php" ;;
          *debug.log*) cat "$STUB_STATE/debug.log" 2>/dev/null ;;
        esac ;;
      *) exit 9 ;;
    esac ;;
esac
exit 0
EOF
cat > "$tmp/bin/wp" <<'EOF'
#!/usr/bin/env bash
st="$STUB_STATE"
[[ "${1:-}" == --path=/var/www/html ]] || { echo "wp stand-in: no --path" >&2; exit 9; }
shift
boom() { echo "Error: $1" >&2; exit 1; }
case "${1:-} ${2:-}" in
  "core install") [[ -z "${STUB_INSTALL_FAIL:-}" ]] || boom "Error establishing a database connection" ;;
  "core version") echo "7.1.3" ;;
  "rewrite structure") ;;
  "plugin activate")
    if [[ "${4:-}" == --network ]]; then
      [[ -z "${STUB_NET_ACTIVATE_FAIL:-}" ]] || boom "network activation failed"
    else
      if [[ -n "${STUB_HANG:-}" ]]; then echo "$$" > "$st/hanging"; exec sleep 30; fi
      [[ -z "${STUB_ACTIVATE_FAIL:-}" ]] || boom "Plugin could not be activated"
    fi
    [[ -z "${STUB_WP_STDERR:-}" ]] || printf '%b' "$STUB_WP_STDERR" >&2
    : > "$st/active"
    echo "Plugin '$3' activated." ;;
  "plugin is-active") [[ -e "$st/active" && -z "${STUB_NOT_ACTIVE:-}" ]]; exit $? ;;
  "plugin deactivate")
    [[ -z "${STUB_DEACTIVATE_FAIL:-}" ]] || boom "deactivation failed"
    rm -f -- "$st/active" ;;
  "plugin uninstall")
    [[ "${4:-}" == --skip-delete ]] || { echo "wp stand-in: uninstall without --skip-delete" >&2; exit 9; }
    [[ -z "${STUB_UNINSTALL_FAIL:-}" ]] || boom "uninstall failed"
    : > "$st/uninstalled" ;;
  "core multisite-convert")
    [[ -z "${STUB_CONVERT_FAIL:-}" ]] || boom "conversion failed"
    rm -f -- "$st/session"
    : > "$st/multisite" ;;
  "option get") echo "Smoke" ;;
  *) echo "wp stand-in: unexpected: $*" >&2; exit 9 ;;
esac
exit 0
EOF
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
st="$STUB_STATE"; rec="$STUB_REC"
url=""; report=""; prefixes=""; cookie=false; prev=""
for a in "$@"; do
  [[ "$prev" != -b || "$a" != /tmp/wp-smoke-cookies ]] || cookie=true
  prev="$a"
  case "$a" in
    http://*) url="$a" ;;
    wp_smoke=*) report="${a#wp_smoke=}" ;;
    prefixes=*) prefixes="${a#prefixes=}" ;;
  esac
done
printf '%s\n' "$*" >> "$rec/curl.log"
active=false; [[ ! -e "$st/active" ]] || active=true
ms=false; [[ ! -e "$st/multisite" ]] || ms=true
# print_report <name> <element> <values, one per line>
print_report() {
  local n=0 v
  printf '\nwp_smoke %s begin\n' "$1"
  while IFS= read -r v; do
    [[ -n "$v" ]] || continue
    printf '%s\t%s\n' "$2" "$v"; n=$((n + 1))
  done <<< "$3"
  printf 'wp_smoke %s end %s\n' "$1" "$n"
}
# log <text>: each line of the text into debug.log, with a time stamp that
# differs from one line to the next.
log() {
  local line n
  [[ -n "$1" ]] || return 0
  while IFS= read -r line; do
    n="$(wc -l < "$st/debug.log" 2>/dev/null | tr -d ' ')"
    printf '[07-Dec-2026 10:00:%s UTC] %b\n' "${n:-0}" "$line" >> "$st/debug.log"
  done <<< "$1"
}
# An admin request without the session of a login: the login form.
admin=false
[[ "$cookie" != true || ! -e "$st/session" ]] || admin=true
case "$report" in
  pages|leftovers) [[ "$admin" == true ]] || { printf '<html>login form</html>\n'; exit 0; } ;;
esac
case "$report" in
  pages)
    if [[ "$active" == true && -n "${STUB_REPORT_BROKEN:-}" ]]; then
      printf '<html>There has been a critical error\r::error::from the answer</html>\n'; exit 0
    fi
    list="${STUB_BASE_PAGES-options-general.php?page=other}"
    [[ "$active" != true ]] || list="$list"$'\n'"${STUB_PAGES-admin.php?page=fixture}"
    print_report pages page "$list"; exit 0 ;;
  leftovers)
    printf '%s\n' "$prefixes" > "$rec/prefixes"
    print_report leftovers leftover "${STUB_LEFTOVERS:-}"; exit 0 ;;
esac
code=200
case "$url" in
  */wp-login.php)
    if [[ -z "${STUB_LOGIN_FAIL:-}" ]]; then code=302; : > "$st/session"; else rm -f -- "$st/session"; fi ;;
  */wp-admin/*)
    if [[ "$admin" != true ]]; then code=302
    elif [[ "$url" == */wp-admin/network/ && "$ms" != true ]]; then code=500
    fi ;;
esac
maps="${STUB_BASE_CODES:-}"
[[ "$active" != true ]] || maps="$maps"$'\n'"${STUB_CODES:-}"
while IFS= read -r m; do
  [[ -n "$m" ]] || continue
  case "$url" in *"${m%=*}") code="${m##*=}" ;; esac
done <<< "$maps"
case "$url" in
  */wp-login.php) ;;
  *)
    log "${STUB_LOG_ALWAYS:-}"
    [[ "$active" != true ]] || log "${STUB_LOG_ACTIVE:-}"
    [[ "$active" != true || "$ms" != true ]] || log "${STUB_LOG_MS:-}" ;;
esac
printf '%s' "$code"
EOF
chmod +x "$tmp/dockerbin/docker" "$tmp/bin/wp" "$tmp/bin/curl"

# A PATH with every system tool except docker and wp.
mkdir -p "$tmp/sys"
IFS=: read -r -a path_dirs <<<"$PATH"
for d in "${path_dirs[@]}"; do
  [[ -d "$d" ]] || continue
  for f in "$d"/*; do
    b="${f##*/}"
    case "$b" in wp|docker) continue ;; esac
    [[ -x "$f" && ! -e "$tmp/sys/$b" ]] && ln -s "$f" "$tmp/sys/$b"
  done
done
BASE_PATH="$tmp/sys"
BASH_BIN="$(command -v bash)"

# ------------------------------------------------------------- the plugin
plugin="$tmp/my dir/fixture"
mkdir -p "$plugin"
printf '<?php\n/**\n * Plugin Name: Fixture\n */\n' > "$plugin/fixture.php"
ARGS=(--dir "$plugin")

# run <arguments>: the script with the stand-ins and a new WordPress.
run() {
  rm -rf -- "$tmp/rec" "$tmp/state"
  mkdir -p "$tmp/rec" "$tmp/state"
  out="$(PATH="$tmp/dockerbin:$BASE_PATH" STUB_REC="$tmp/rec" STUB_STATE="$tmp/state" STUB_BIN="$tmp/bin" \
    "$BASH_BIN" "$SCRIPT" "$@" 2>&1)"; rc=$?
}

expect() {       # <rc> <grep -E pattern> <label>
  if [[ "$rc" -eq "$1" ]] && grep -E -- "$2" <<<"$out" >/dev/null; then
    note "ok: $3"
  else
    error "$3: want exit $1 and /$2/, got exit $rc:"$'\n'"$out"
  fi
}
lacks() {        # <grep -E pattern> <label>
  if grep -E -- "$1" <<<"$out" >/dev/null; then error "$2: /$1/ in the output:"$'\n'"$out"; else note "ok: $2"; fi
}
file_has()   { if grep -E -- "$2" < "$1" >/dev/null 2>&1; then note "ok: $3"; else error "$3: /$2/ not in $1:"$'\n'"$(< "$1")"; fi; }
file_lacks() { if grep -E -- "$2" < "$1" >/dev/null 2>&1; then error "$3: /$2/ in $1:"$'\n'"$(< "$1")"; else note "ok: $3"; fi; }
# torn_down <label>: docker compose down -v ran for the project that was started.
torn_down() {
  local p
  p="$(head -n 1 "$tmp/rec/projects" 2>/dev/null)"
  if [[ -n "$p" ]] && grep -F -x -- "$p down -v --remove-orphans --timeout 5" < "$tmp/rec/down" >/dev/null 2>&1; then
    note "ok: $1"
  else
    error "$1: no 'down -v' for project '$p': $(cat "$tmp/rec/down" 2>&1)"
  fi
}

NOTICE='PHP Notice:  fixture notice marker in /var/www/html/wp-content/plugins/fixture/fixture.php on line 9'
DEPRECATED='PHP Deprecated:  Function fixture_old is deprecated since version 1.0.0 in /var/www/html/wp-includes/functions.php on line 6131'

# ---------------------------------------------------------------------------
# 1. Pass: the stack, the order of the steps, the summary.
# ---------------------------------------------------------------------------
run "${ARGS[@]}"
expect 0 '^Admin pages registered by fixture: 1$' "pass: the plugin's admin page is found"
expect 0 '^  200 wp-admin/admin\.php\?page=fixture$' "pass: the plugin's admin page is loaded"
lacks 'page=other' "pass: a page that was there without the plugin is not the plugin's"
for r in smoke.activate smoke.pages smoke.php-notices smoke.php-deprecated smoke.uninstall smoke.multisite; do
  expect 0 "^${r//./\\.} +(error|warn) +pass\$" "pass: $r passes"
done
expect 0 '^smoke\.php-deprecated +warn ' "pass: smoke.php-deprecated is warn by default"
expect 0 '^smoke\.rest +error +not run$' "pass: no --rest-namespace: smoke.rest not run"
expect 0 '^smoke\.assert +error +not run$' "pass: no --assert: smoke.assert not run"
lacks 'ERROR|WARN' "pass: nothing reported"
torn_down "pass: containers and volumes removed"

C="$tmp/rec/compose.yml"
file_has "$C" "^    image: \"${WP_IMAGE//./\\.}\"\$" "stack: the pinned WordPress image"
file_has "$C" "^    image: \"${DB_IMAGE//./\\.}\"\$" "stack: the pinned database image"
file_has "$C" "^    image: \"${CLI_IMAGE//./\\.}\"\$" "stack: the pinned wp-cli image"
file_lacks "$C" 'ports:|network_mode|privileged|pid:|cap_add|devices:' "stack: no published port, no host network, no privilege"
file_has "$C" "WP_DEBUG_LOG', true" "stack: debug.log is on"
if [[ "$(grep -c '^      - type: bind$' < "$C")" == 2 && "$(grep -c '^        read_only: true$' < "$C")" == 2 \
   && "$(grep -c "^        source: \"$plugin\"\$" < "$C")" == 2 \
   && "$(grep -c '^        target: "/var/www/html/wp-content/plugins/fixture"$' < "$C")" == 2 ]]; then
  note "ok: stack: the plugin is mounted read-only in wordpress and wpcli"
else
  error "stack: plugin mount: $(cat "$C")"
fi
# Every volume entry is a named volume or the plugin mount.
if grep -E '^      - ' < "$C" | grep -v -E '^      - (db:/var/lib/mysql|wp:/var/www/html|type: bind)$' >/dev/null; then
  error "stack: a mount other than the plugin: $(cat "$C")"
else
  note "ok: stack: no host mount other than the plugin"
fi
if [[ "$(grep -c '^        source: ' < "$C")" == 2 ]]; then note "ok: stack: two bind sources, both the plugin"; else error "stack: bind sources: $(cat "$C")"; fi
file_has "$tmp/rec/projects" '^wpsmoke-[0-9]+-[0-9a-f]{12}$' "stack: project name with a random part"
first_project="$(< "$tmp/rec/projects")"
if cmp -s "$tmp/rec/mu-plugin.php" "$PHP_FILE"; then note "ok: stack: wp_smoke.php copied in through docker exec"; else error "stack: wp_smoke.php was not copied into the stack"; fi

# wp: from /, with an empty config, in the wpcli service, in this order.
if grep -v -E '^wpcli\| -T -w / -e WP_CLI_CONFIG_PATH=/dev/null\|--path=/var/www/html ' < "$tmp/rec/wp.log" >/dev/null; then
  error "wp: a call not from / with an empty WP_CLI_CONFIG_PATH: $(cat "$tmp/rec/wp.log")"
else
  note "ok: wp: every call runs from / with an empty WP_CLI_CONFIG_PATH (no wp-cli.yml is read)"
fi
steps="$(sed -e 's/^.*|--path=[^ ]* //' -e 's/ --admin_password=[0-9a-f]*//' < "$tmp/rec/wp.log" | tr '\n' ';')"
want="core install --url=http://localhost --title=Smoke --admin_user=admin --admin_email=admin@example.com --skip-email;"
want="${want}rewrite structure /%postname%/;core version;plugin activate fixture;plugin is-active fixture;"
want="${want}plugin deactivate fixture;plugin uninstall fixture --skip-delete;core multisite-convert;"
want="${want}plugin activate fixture --network;plugin is-active fixture --network;"
if [[ "$steps" == "$want" ]]; then note "ok: wp: install, permalinks, activate, uninstall, multisite, in order"; else error "wp steps: got $steps"; fi
file_has "$tmp/rec/curl.log" 'http://localhost/wp-admin/network/$' "multisite: the network admin is loaded"
# The baseline loads come before activation: the first three page loads.
if [[ "$(grep -c -- '-w %{http_code}' < "$tmp/rec/curl.log")" -ge 12 ]]; then note "ok: pages are loaded before and after activation"; else error "curl calls: $(cat "$tmp/rec/curl.log")"; fi

run "${ARGS[@]}"
if [[ "$(< "$tmp/rec/projects")" != "$first_project" ]]; then note "ok: stack: another project name on the next run"; else error "stack: the project name repeats: $first_project"; fi

run "${ARGS[@]}" --wp-image wordpress:6.5.5-php8.3-apache --db-image mysql:8.0 --cli-image wordpress:cli-2.11
file_has "$tmp/rec/compose.yml" '^    image: "wordpress:6\.5\.5-php8\.3-apache"$' "--wp-image is used"
file_has "$tmp/rec/compose.yml" '^    image: "mysql:8\.0"$' "--db-image is used"
file_has "$tmp/rec/compose.yml" '^    image: "wordpress:cli-2\.11"$' "--cli-image is used"
run --dir "$plugin" --slug other-slug
expect 0 'Smoke test of plugin other-slug ' "--slug is used"
file_has "$tmp/rec/compose.yml" '^        target: "/var/www/html/wp-content/plugins/other-slug"$' "--slug names the mount"

# ---------------------------------------------------------------------------
# 2. Each rule at error, warn and off.
# ---------------------------------------------------------------------------
cat > "$tmp/assert-fail.sh" <<'EOF'
#!/usr/bin/env bash
echo "assertion: expected 3 rows, got 2"
exit 3
EOF
# scenario <rule>: sets SC_ARGS and exports the STUB_* that make only this
# rule fail.
scenario() {
  unset STUB_ACTIVATE_FAIL STUB_CODES STUB_LOG_ACTIVE STUB_LEFTOVERS STUB_NET_ACTIVATE_FAIL STUB_BASE_CODES
  SC_ARGS=("${ARGS[@]}")
  # One failing rule per run: the single-site scenarios leave multisite out.
  case "$1" in smoke.multisite|none) ;; *) SC_ARGS+=(--rule-level smoke.multisite=off) ;; esac
  case "$1" in
    smoke.activate) export STUB_ACTIVATE_FAIL=1 ;;
    smoke.pages) export STUB_CODES='admin.php?page=fixture=500' ;;
    smoke.php-notices) export STUB_LOG_ACTIVE="$NOTICE" ;;
    smoke.php-deprecated) export STUB_LOG_ACTIVE="$DEPRECATED" ;;
    smoke.rest) export STUB_BASE_CODES='/wp-json/fixture/v1=404'; SC_ARGS+=(--rest-namespace fixture/v1) ;;
    smoke.assert) SC_ARGS+=(--assert "$tmp/assert-fail.sh") ;;
    smoke.uninstall) export STUB_LEFTOVERS='fixture_settings'; SC_ARGS+=(--option-prefix fixture_) ;;
    smoke.multisite) export STUB_NET_ACTIVATE_FAIL=1 ;;
  esac
}
ALL_RULES="smoke.activate smoke.pages smoke.php-notices smoke.php-deprecated smoke.rest smoke.assert smoke.uninstall smoke.multisite"
for r in $ALL_RULES; do
  re="${r//./\\.}"
  scenario "$r"
  run "${SC_ARGS[@]}" --rule-level "$r=error"
  expect 1 "^ERROR \\[$re\\] " "$r at error: reported, exit 1"
  expect 1 "^$re +error +fail\$" "$r at error: fail in the summary"
  if [[ "$(grep -c '^ERROR ' <<<"$out")" == 1 ]]; then note "ok: $r at error: no other rule fails"; else error "$r at error: other failures:"$'\n'"$out"; fi
  torn_down "$r at error: containers and volumes removed"
  run "${SC_ARGS[@]}" --rule-level "$r=warn"
  expect 0 "^WARN \\[$re\\] " "$r at warn: reported, exit 0"
  expect 0 "^$re +warn +fail\$" "$r at warn: fail in the summary"
  run "${SC_ARGS[@]}" --rule-level "$r=off"
  expect 0 "^$re +off +off\$" "$r off: off in the summary, exit 0"
  lacks "\\[$re\\]|^ERROR|^WARN" "$r off: nothing reported"
done
scenario none

# Default levels: a deprecation warns, anything else blocks.
STUB_LOG_ACTIVE="$DEPRECATED" run "${ARGS[@]}"
expect 0 '^WARN \[smoke\.php-deprecated\] debug\.log: PHP Deprecated:  Function fixture_old is deprecated' "a deprecation warns by default, with the log line"
STUB_LOG_ACTIVE="$NOTICE" run "${ARGS[@]}" --level warn
expect 0 '^WARN \[smoke\.php-notices\] ' "--level warn lowers every rule"
STUB_LOG_ACTIVE="$NOTICE" WP_GUARDS_RULE_LEVELS="smoke.php-notices=warn,smoke.multisite=off" run "${ARGS[@]}"
expect 0 '^smoke\.multisite +off +off$' "WP_GUARDS_RULE_LEVELS sets rule levels"

# What an off rule skips.
run "${ARGS[@]}" --rule-level smoke.multisite=off
file_lacks "$tmp/rec/wp.log" 'multisite-convert|--network' "smoke.multisite off: no multisite part"
run "${ARGS[@]}" --rule-level smoke.uninstall=off --option-prefix fixture_
file_has "$tmp/rec/wp.log" 'plugin deactivate fixture$' "smoke.uninstall off: the plugin is still deactivated"
file_lacks "$tmp/rec/wp.log" 'plugin uninstall' "smoke.uninstall off: no uninstall"
file_lacks "$tmp/rec/curl.log" 'wp_smoke=leftovers' "smoke.uninstall off: the options table is not read"
run "${ARGS[@]}" --rule-level smoke.rest=off --rest-namespace fixture/v1
file_lacks "$tmp/rec/curl.log" 'wp-json/fixture' "smoke.rest off: the namespace is not asked"
: > "$tmp/assert-ran"
printf '#!/usr/bin/env bash\necho ran >> "%s"\n' "$tmp/assert-ran" > "$tmp/assert-mark.sh"
run "${ARGS[@]}" --rule-level smoke.assert=off --assert "$tmp/assert-mark.sh"
if [[ ! -s "$tmp/assert-ran" ]]; then note "ok: smoke.assert off: the script does not run"; else error "smoke.assert off: the script ran"; fi

# ---------------------------------------------------------------------------
# 3. The collector: every failure of one run is reported, and the run goes on
#    to the end.
# ---------------------------------------------------------------------------
export STUB_CODES='admin.php?page=fixture=403' STUB_LOG_ACTIVE="$NOTICE"$'\n'"$DEPRECATED" STUB_LEFTOVERS='fixture_settings
_transient_fixture_cache' STUB_BASE_CODES='/wp-json/fixture/v1=404' STUB_LOG_MS='PHP Warning:  Undefined variable $ms in /var/www/html/wp-content/plugins/fixture/ms.php on line 2'
run "${ARGS[@]}" --rest-namespace fixture/v1 --option-prefix fixture_ --assert "$tmp/assert-fail.sh"
expect 1 '^ERROR \[smoke\.pages\] wp-admin/admin\.php\?page=fixture answered HTTP 403, not 200$' "collector: the page status"
expect 1 "^ERROR \\[smoke\\.php-notices\\] debug\\.log: PHP Notice:  fixture notice marker in /var/www/html/wp-content/plugins/fixture/fixture\\.php on line 9\$" "collector: the notice, with the log line"
expect 1 '^WARN \[smoke\.php-deprecated\] debug\.log: PHP Deprecated:' "collector: the deprecation"
expect 1 '^ERROR \[smoke\.rest\] REST namespace /wp-json/fixture/v1 answered HTTP 404, not 200$' "collector: the REST namespace"
expect 1 '^ERROR \[smoke\.assert\] .*assert-fail\.sh exited 3$' "collector: the assertion script"
expect 1 '^assert: assertion: expected 3 rows, got 2$' "collector: the assertion script output is shown"
expect 1 "^ERROR \\[smoke\\.uninstall\\] left after uninstall: option 'fixture_settings'\$" "collector: the option left behind"
expect 1 "^ERROR \\[smoke\\.uninstall\\] left after uninstall: option '_transient_fixture_cache'\$" "collector: the transient left behind"
expect 1 '^ERROR \[smoke\.multisite\] wp-admin/admin\.php\?page=fixture \(multisite\) answered HTTP 403' "collector: the page status on multisite"
expect 1 '^ERROR \[smoke\.multisite\] debug\.log \(multisite\): PHP Warning:  Undefined variable \$ms ' "collector: the multisite-only warning"
expect 1 '^ERROR \[smoke\.multisite\] debug\.log \(multisite\): PHP Notice:  fixture notice marker' "collector: a notice seen on the single site counts again on multisite"
expect 1 '^debug\.log: \[07-Dec-2026 10:00:[0-9]+ UTC\] PHP Notice:  fixture notice marker' "collector: that part of debug.log is printed"
for r in smoke.pages smoke.php-notices smoke.php-deprecated smoke.rest smoke.assert smoke.uninstall smoke.multisite; do
  expect 1 "^${r//./\\.} +(error|warn) +fail\$" "collector: $r fails in the summary"
done
expect 1 '^smoke\.activate +error +pass$' "collector: smoke.activate still passes"
if [[ "$(grep -c 'PHP Notice:  fixture notice marker' <<<"$(grep '^ERROR \[smoke\.php-notices\]' <<<"$out")")" == 1 ]]; then
  note "ok: collector: a line written by every page is reported once"
else
  error "collector: the notice is reported more than once:"$'\n'"$out"
fi
file_has "$tmp/rec/prefixes" '^fixture_$' "uninstall: the prefix reaches the report"
torn_down "collector: containers and volumes removed"
scenario none
unset STUB_LOG_MS

# The other ways a rule fails.
STUB_NOT_ACTIVE=1 run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.activate\] wp plugin activate fixture reported success, and the plugin is not active$' "activate: success reported, plugin not active"
STUB_ACTIVATE_FAIL=1 run "${ARGS[@]}"
expect 1 '^wp: Error: Plugin could not be activated$' "activate: wp's message is shown"
STUB_REPORT_BROKEN=1 run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.pages\] the admin pages of fixture could not be listed$' "pages: no complete report"
expect 1 '^ERROR \[smoke\.multisite\] the admin pages of fixture could not be listed on multisite$' "pages: no complete report on multisite"
expect 1 '^answer: <html>There has been a critical error$' "pages: the answer is shown"
STUB_CODES='/=500' run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.pages\] the front page answered HTTP 500, not 200$' "pages: the front page"
STUB_CODES='/wp-admin/=302' run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.pages\] wp-admin/ answered HTTP 302, not 200$' "pages: wp-admin/"
STUB_PAGES='admin.php?page=a
options-general.php?page=b%2Fc.php
edit.php?post_type=book&page=d' run "${ARGS[@]}"
expect 0 '^Admin pages registered by fixture: 3$' "pages: every registered page is loaded"
file_has "$tmp/rec/curl.log" 'http://localhost/wp-admin/edit\.php\?post_type=book&page=d$' "pages: a page below a core menu"
STUB_DEACTIVATE_FAIL=1 run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.uninstall\] wp plugin deactivate fixture failed$' "uninstall: deactivation fails"
file_lacks "$tmp/rec/wp.log" 'plugin uninstall' "uninstall: not uninstalled while active"
STUB_UNINSTALL_FAIL=1 run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.uninstall\] wp plugin uninstall fixture failed$' "uninstall: wp plugin uninstall fails"
run "${ARGS[@]}" --option-prefix fixture_ --option-prefix fx-
expect 0 '^smoke\.uninstall +error +pass$' "uninstall: nothing left passes"
file_has "$tmp/rec/prefixes" '^fixture_,fx-$' "uninstall: every prefix reaches the report"
STUB_BASE_CODES='/wp-json/b/v2=500' run "${ARGS[@]}" --rest-namespace a/v1 --rest-namespace b/v2
expect 1 '^  200 REST namespace /wp-json/a/v1$' "rest: the good namespace"
expect 1 '^ERROR \[smoke\.rest\] REST namespace /wp-json/b/v2 answered HTTP 500, not 200$' "rest: the bad namespace"
STUB_CODES='/wp-admin/network/=500' run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.multisite\] wp-admin/network/ answered HTTP 500, not 200$' "multisite: the network admin with the plugin"
expect 1 '^smoke\.pages +error +pass$' "multisite: the single site rule is not touched"

# ---------------------------------------------------------------------------
# 4. Whose line is it: debug.log lines that are not the plugin's.
# ---------------------------------------------------------------------------
CORE_DEP='PHP Deprecated:  Creation of dynamic property WP_Thing::$x is deprecated in /var/www/html/wp-includes/class-wp-thing.php on line 12'
CORE_WARN='PHP Warning:  Undefined array key "x" in /var/www/html/wp-admin/includes/thing.php on line 3'
STUB_LOG_ALWAYS="$CORE_DEP"$'\n'"$CORE_WARN" run "${ARGS[@]}"
expect 0 '^smoke\.php-notices +error +pass$' "baseline: a core warning seen without the plugin is not reported"
expect 0 '^smoke\.php-deprecated +warn +pass$' "baseline: a core deprecation seen without the plugin is not reported"
expect 0 '^smoke\.multisite +error +pass$' "baseline: nor on multisite"
lacks 'ERROR|WARN|debug\.log' "baseline: nothing printed for core's lines"
STUB_LOG_ALWAYS="$CORE_DEP" STUB_LOG_ACTIVE="$NOTICE" run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.php-notices\] debug\.log: PHP Notice:  fixture notice marker' "baseline: the plugin's notice next to core's deprecation is reported"
lacks 'WARN \[smoke\.php-deprecated\]' "baseline: core's deprecation still is not"
WPORG='PHP Warning:  An unexpected error occurred. Something may be wrong with WordPress.org or this server&#8217;s configuration. in /var/www/html/wp-includes/update.php on line 462'
STUB_LOG_ACTIVE="$WPORG" run "${ARGS[@]}"
expect 0 '^smoke\.php-notices +error +pass$' "core's WordPress.org warning after activation is not the plugin's"
STUB_LOG_ACTIVE='PHP Warning:  Something may be wrong with WordPress.org in /var/www/html/wp-content/plugins/fixture/fixture.php on line 4' run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.php-notices\] ' "the same words from a plugin file are reported"
STUB_LOG_ACTIVE='WordPress database error Table '"'"'wordpress.wp_fixture'"'"' doesn'"'"'t exist for query SELECT 1 made by x' run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.php-notices\] debug\.log: WordPress database error Table' "a database error is reported"
STUB_LOG_ACTIVE='PHP Fatal error:  Uncaught Error: Call to undefined function fixture_x() in /var/www/html/wp-content/plugins/fixture/fixture.php:3
Stack trace:
#0 {main}
  thrown in /var/www/html/wp-content/plugins/fixture/fixture.php on line 3' run "${ARGS[@]}"
expect 1 '^ERROR \[smoke\.php-notices\] debug\.log: PHP Fatal error:  Uncaught Error: Call to undefined function fixture_x\(\)' "a fatal error is reported"
if [[ "$(grep -c '^ERROR \[smoke\.php-notices\]' <<<"$out")" == 1 ]]; then note "ok: the stack trace lines are not counted"; else error "stack trace lines counted:"$'\n'"$out"; fi
expect 1 '^debug\.log: .*#0 \{main\}$' "the stack trace is in the printed log"
STUB_LOG_ACTIVE='fixture: cache warmed in 3 ms' run "${ARGS[@]}"
expect 0 '^smoke\.php-notices +error +pass$' "a line the plugin logs itself is no PHP error"
many=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23; do many="${many}PHP Notice:  n$i in /x.php on line $i"$'\n'; done
STUB_LOG_ACTIVE="$many" run "${ARGS[@]}" --rule-level smoke.multisite=off
if [[ "$(grep -c '^ERROR \[smoke\.php-notices\] debug\.log: PHP Notice' <<<"$out")" == 20 ]]; then note "ok: at most 20 lines per rule"; else error "want 20 notice lines:"$'\n'"$out"; fi
expect 1 '^ERROR \[smoke\.php-notices\] debug\.log: 3 more PHP error lines$' "the rest is counted"

# ---------------------------------------------------------------------------
# 5. The assertion script.
# ---------------------------------------------------------------------------
cat > "$tmp/assert-ok.sh" <<EOF
#!/usr/bin/env bash
{
  echo "wp=\$WP_SMOKE_WP"; echo "curl=\$WP_SMOKE_CURL"; echo "url=\$WP_SMOKE_URL"; echo "cookies=\$WP_SMOKE_COOKIES"
  echo "slug=\$WP_SMOKE_SLUG"; echo "project=\$WP_SMOKE_PROJECT"; echo "file=\$WP_SMOKE_COMPOSE_FILE"
  echo "active=\$([[ -e "\$STUB_STATE/active" ]] && echo yes)"; echo "multisite=\$([[ -e "\$STUB_STATE/multisite" ]] && echo yes)"
  echo "blogname=\$("\$WP_SMOKE_WP" option get blogname)"
  echo "front=\$("\$WP_SMOKE_CURL" -s -o /dev/null -w '%{http_code}' "\$WP_SMOKE_URL/")"
} > "$tmp/assert.env"
echo "assertions passed"
EOF
chmod +x "$tmp/assert-ok.sh"
run "${ARGS[@]}" --assert "$tmp/assert-ok.sh"
expect 0 '^smoke\.assert +error +pass$' "assert: a script that exits 0 passes"
expect 0 '^assert: assertions passed$' "assert: its output is shown with a prefix"
E="$tmp/assert.env"
file_has "$E" '^url=http://localhost$' "assert: WP_SMOKE_URL"
file_has "$E" '^slug=fixture$' "assert: WP_SMOKE_SLUG"
file_has "$E" '^cookies=/tmp/wp-smoke-cookies$' "assert: WP_SMOKE_COOKIES"
file_has "$E" "^project=$(< "$tmp/rec/projects")\$" "assert: WP_SMOKE_PROJECT is the project of the stack"
file_has "$E" '^file=/.*/stack/compose\.yml$' "assert: WP_SMOKE_COMPOSE_FILE"
file_has "$E" '^active=yes$' "assert: runs while the plugin is active"
file_has "$E" '^multisite=$' "assert: runs on the single site"
file_has "$E" '^blogname=Smoke$' "assert: WP_SMOKE_WP runs wp in the stack"
file_has "$E" '^front=200$' "assert: WP_SMOKE_CURL runs curl in the stack"
file_has "$tmp/rec/wp.log" '^wpcli\| -T -w / -e WP_CLI_CONFIG_PATH=/dev/null\|--path=/var/www/html option get blogname$' "assert: WP_SMOKE_WP also runs from / with an empty config"
# Not executable: run with bash.
run "${ARGS[@]}" --assert "$tmp/assert-fail.sh"
expect 1 '^ERROR \[smoke\.assert\] .*assert-fail\.sh exited 3$' "assert: a script without the x bit runs with bash"
run "${ARGS[@]}" --assert assert-ok.sh
expect 0 '^smoke\.assert +error +pass$' "assert: a relative path"

# ---------------------------------------------------------------------------
# 6. Bad input: exit 2, and docker is never called.
# ---------------------------------------------------------------------------
bad() {          # <pattern> <label> <arguments...>
  local pat="$1" label="$2"; shift 2
  run "$@"
  expect 2 "$pat" "$label"
  if [[ -e "$tmp/rec/docker.log" ]]; then error "$label: docker was called: $(cat "$tmp/rec/docker.log")"; fi
}
# dash_or <value> <pattern>: the message for a bad value. One that starts with
# '-' is refused as no value, before the option's own check sees it.
dash_or() { case "$1" in -*) printf '%s' "needs a value, and .* starts with '-'" ;; *) printf '%s' "$2" ;; esac; }
bad 'unknown option: --bogus' "unknown option" "${ARGS[@]}" --bogus
bad 'unknown option: --x:\?error:\?y$' "a workflow command in an argument is broken in the message" "${ARGS[@]}" --x::error::y
bad '--dir not found: /no:\?add-mask:\?where$' "a workflow command in --dir is broken in the message" --dir /no::add-mask::where
bad 'needs a value' "an option without its value" "${ARGS[@]}" --wp-image
bad 'invalid level' "bad --level" "${ARGS[@]}" --level loud
bad 'invalid level' "bad --rule-level" "${ARGS[@]}" --rule-level smoke.rest=loud
bad '--dir not found' "missing --dir" --dir "$tmp/nowhere"
bad '--assert not found' "missing --assert" "${ARGS[@]}" --assert "$tmp/nowhere.sh"
bad '--assert not found' "--assert is a directory" "${ARGS[@]}" --assert "$tmp"
bad "not a whole number: 'soon'" "bad --wait-seconds" "${ARGS[@]}" --wait-seconds soon
bad "--wait-seconds needs a value, and '-1' starts with '-'" "negative --wait-seconds" "${ARGS[@]}" --wait-seconds -1
bad "not a whole number: '1.5'" "a fraction as --wait-seconds" "${ARGS[@]}" --wait-seconds 1.5
bad 'too large' "huge --wait-seconds" "${ARGS[@]}" --wait-seconds 99999999999999999999
bad 'control character in an argument' "newline in --slug" "${ARGS[@]}" --slug "x"$'\n'"y"
bad 'control character in an argument' "newline in an image" "${ARGS[@]}" --wp-image "wordpress"$'\n'"    privileged: true"
mkdir -p "$tmp/we\"ird/fixture"
bad 'docker cannot mount a path with a double quote' "double quote in --dir" --dir "$tmp/we\"ird/fixture"
WP_GUARDS_LEVEL=loud bad 'invalid level' "bad WP_GUARDS_LEVEL" "${ARGS[@]}"
run --help
expect 0 'Usage: scripts/ci_wp_smoke.sh' "--help"

# ---------------------------------------------------------------------------
# 7. Injection: no input becomes an option of docker, compose, wp or curl, or
#    YAML of the compose file.
# ---------------------------------------------------------------------------
for v in --privileged -v/:/host '--volume=/:/host' 'wordpress latest' 'wordpress"' "wordpress'x" 'wordpress#x' \
         'wordpress:{x}' 'wordpress$(id)' 'wordpress`id`' 'wordpress;id' 'wordpress\x' ''; do
  for opt in --wp-image --db-image --cli-image; do
    bad "$(dash_or "$v" 'bad image')" "$opt '$v' is refused" "${ARGS[@]}" "$opt" "$v"
  done
done
for v in --network -x ../x 'a/b' 'a b' 'a"b' 'a:b' '.hidden' 'a$b' 'a#b'; do
  bad "$(dash_or "$v" 'bad slug')" "--slug '$v' is refused" "${ARGS[@]}" --slug "$v"
done
mkdir -p "$tmp/-rf"
bad 'bad slug' "a directory name that is no slug needs --slug" --dir "$tmp/-rf"
for v in --insecure -o/etc/x ../../wp-login.php 'a/../b' '/a' 'a//b' 'a/' 'a b' 'a?x=1' 'a#x' 'a&b' 'a%2e' ''; do
  bad "$(dash_or "$v" 'bad --rest-namespace')" "--rest-namespace '$v' is refused" "${ARGS[@]}" --rest-namespace "$v"
done
for v in --exec=x -x 'a b' 'a%' 'a,b' "a'b" 'a"b' 'a;b' 'a&b' 'a/b' ''; do
  bad "$(dash_or "$v" 'bad --option-prefix')" "--option-prefix '$v' is refused" "${ARGS[@]}" --option-prefix "$v"
done
# A good value next to a bad one is still refused.
bad 'bad --rest-namespace' "the second --rest-namespace is checked too" "${ARGS[@]}" --rest-namespace a/v1 --rest-namespace ../x
bad 'bad --option-prefix' "the second --option-prefix is checked too" "${ARGS[@]}" --option-prefix a_ --option-prefix 'a b'

# A path with a space, '$', '#', ':' and a backslash is one quoted YAML string;
# '$' is doubled so compose reads no variable.
odd="$tmp/o dd \$HOME #x: y\\z/fixture"
mkdir -p "$odd"
run --dir "$odd"
expect 0 '^smoke\.activate +error +pass$' "a plugin path with a space, \$, #, : and a backslash"
want_src="        source: \"$tmp/o dd \$\$HOME #x: y\\\\z/fixture\""
if grep -F -x -- "$want_src" < "$tmp/rec/compose.yml" >/dev/null; then
  note "ok: the path is quoted, with \$ doubled and the backslash escaped"
else
  error "odd path in the compose file: want [$want_src], got: $(grep 'source:' < "$tmp/rec/compose.yml")"
fi

# The caller's compose settings do not reach the stack.
COMPOSE_FILE=/nonexistent.yml COMPOSE_PROJECT_NAME=theirs COMPOSE_PROFILES=x run "${ARGS[@]}"
expect 0 '^smoke\.activate +error +pass$' "COMPOSE_* of the caller are ignored"
file_has "$tmp/rec/projects" '^wpsmoke-' "the project name is the script's"
if [[ "$(sort -u < "$tmp/rec/compose.env")" == "unset|unset|unset" ]]; then note "ok: docker runs without the caller's COMPOSE_* variables"; else error "COMPOSE_* reached docker: $(sort -u < "$tmp/rec/compose.env")"; fi

# A page path from the plugin that is not a wp-admin page is never loaded.
STUB_PAGES='admin.php?page=ok
--output=/etc/passwd
../../etc/passwd
admin.php?page=x y
http://example.com/x.php
admin.php?page=::error::x' run "${ARGS[@]}"
expect 1 "^ERROR \\[smoke\\.pages\\] admin page with a path that cannot be loaded: '--output=/etc/passwd'\$" "an option as a page path is refused"
expect 1 "path that cannot be loaded: '\\.\\./\\.\\./etc/passwd'\$" "a path outside wp-admin is refused"
expect 1 "path that cannot be loaded: 'admin\\.php\\?page=:\\?error:\\?x'\$" "a workflow command in a page path is broken"
expect 1 '^Admin pages registered by fixture: 1$' "only the good page is loaded"
file_lacks "$tmp/rec/curl.log" 'etc/passwd|--output|example\.com|x y' "none of the bad paths reaches curl"

# ---------------------------------------------------------------------------
# 8. GitHub Actions: annotations, and no workflow command from the plugin.
# ---------------------------------------------------------------------------
STUB_LOG_ACTIVE="$NOTICE" GITHUB_ACTIONS=true run "${ARGS[@]}" --rule-level smoke.multisite=off
expect 1 '^::error title=smoke\.php-notices::debug\.log: PHP Notice:  fixture notice marker' "CI: ::error annotation with the log line"
STUB_LOG_ACTIVE="$DEPRECATED" GITHUB_ACTIONS=true run "${ARGS[@]}" --rule-level smoke.multisite=off
expect 0 '^::warning title=smoke\.php-deprecated::' "CI: ::warning annotation at warn"

cat > "$tmp/assert-inject.sh" <<'EOF'
#!/usr/bin/env bash
printf 'checking\n::error::from the assertion script\r::add-mask::secret\n##[group]x\nlast line without a newline'
exit 1
EOF
export STUB_LOG_ACTIVE='PHP Notice:  marker\r::error::from debug.log\r::stop-commands::x in /x.php on line 1
::set-output name=x::from debug.log
PHP Warning:  ##[error]boxed %0A::warning::encoded in /x.php on line 2'
export STUB_WP_STDERR='Warning: careful\n::error::from wp\r::add-mask::wp\n' STUB_LEFTOVERS='fixture_::error::x
fixture_##[error]y'
GITHUB_ACTIONS=true run "${ARGS[@]}" --option-prefix fixture_ --assert "$tmp/assert-inject.sh"
all="$out"
expect 1 "^::error title=smoke\\.uninstall::left after uninstall: option 'fixture_:\\?error:\\?x'\$" "CI: :: in an option name is broken"
expect 1 "^::error title=smoke\\.uninstall::left after uninstall: option 'fixture_##\\?error\\]y'\$" "CI: ##[ in an option name is broken"
expect 1 '^::error title=smoke\.php-notices::debug\.log: PHP Notice:  marker\?:\?error:\?from debug\.log\?:\?stop-commands:\?x in /x\.php on line 1$' "CI: CR and :: in a log line are broken in the annotation"
expect 1 '^::error title=smoke\.php-notices::debug\.log: PHP Warning:  ##\?error\]boxed %250A:\?warning:\?encoded' "CI: ##[ and an encoded newline in a log line are broken"
expect 1 '^wp: ::error::from wp$' "CI: wp output keeps its prefix"
expect 1 '^assert: ::error::from the assertion script$' "CI: assertion output keeps its prefix"
expect 1 '^debug\.log: ::error::from debug\.log$' "CI: a line debug.log starts after a CR keeps its prefix"
expect 1 '^debug\.log: \[[^]]*\] ::set-output name=x::from debug\.log$' "CI: a line that is no PHP error is printed with the rest"
# Outside the stop-commands blocks, the only workflow commands are the
# annotations of the rules. Inside, every line has a prefix.
inside=false; tok=""; bad_lines=""; blocks=0; toks=""
while IFS= read -r line || [[ -n "$line" ]]; do
  if [[ "$inside" == true ]]; then
    if [[ "$line" == "::$tok::" ]]; then inside=false; continue; fi
    case "$line" in
      "wp: "*|"assert: "*|"debug.log: "*|"answer: "*|"compose: "*|"") ;;
      *) bad_lines="${bad_lines}in a block without a prefix: $line"$'\n' ;;
    esac
    continue
  fi
  if [[ "$line" =~ ^::stop-commands::([0-9a-f]{32})$ ]]; then
    inside=true; tok="${BASH_REMATCH[1]}"; blocks=$((blocks + 1)); toks="${toks}${tok}"$'\n'; continue
  fi
  case "$line" in
    "::error title=smoke."*|"::warning title=smoke."*) line="${line#::*::}" ;;
  esac
  case "$line" in *::*|*"##["*|*$'\r'*) bad_lines="${bad_lines}outside a block: $line"$'\n' ;; esac
done <<< "$all"
if [[ -z "$bad_lines" && "$inside" == false ]]; then
  note "ok: CI: no workflow command from wp, the assertion script, debug.log or an option name"
else
  error "CI: a workflow command could run (still in a block: $inside):"$'\n'"$bad_lines"$'\n'"$all"
fi
# Blocks: wp at activation, the assertion script, debug.log, and wp and
# debug.log again on multisite.
if [[ $blocks -ge 4 ]]; then note "ok: CI: plugin text is wrapped in stop-commands ($blocks blocks)"; else error "CI: want at least 4 stop-commands blocks, got $blocks:"$'\n'"$all"; fi
if [[ "$(sort -u <<<"$toks" | grep -c .)" == "$blocks" ]]; then note "ok: CI: a new token per block"; else error "CI: a stop-commands token is reused"; fi
# The assertion output has no final newline: the token still closes on a line
# of its own.
if grep -E '^assert: last line without a newline$' <<<"$all" >/dev/null; then note "ok: CI: a log without a final newline does not hold the token"; else error "CI: the last log line swallowed the token:"$'\n'"$all"; fi
# The same log, read as the runner reads it by the checker the other guard
# tests use: nothing but the rule annotations is a command.
cmds="$(tr '\r' '\n' <<<"$all" | awk -v ours='^::(error|warning) title=smoke\.' -f "$ROOT_DIR/tests/fixtures/workflow_commands.awk")"
if [[ "$cmds" == "BLOCKS: $blocks" ]]; then note "ok: CI: the shared workflow command checker finds none"; else error "CI: the checker reports:"$'\n'"$cmds"; fi
# Plugin text and annotations share stdout: on two streams an annotation
# could land inside a stop-commands block.
rm -rf -- "$tmp/rec" "$tmp/state"; mkdir -p "$tmp/rec" "$tmp/state"
errs="$(GITHUB_ACTIONS=true PATH="$tmp/dockerbin:$BASE_PATH" STUB_REC="$tmp/rec" STUB_STATE="$tmp/state" STUB_BIN="$tmp/bin" \
  "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" --rule-level smoke.multisite=off 2>&1 >/dev/null)"
if [[ -z "$errs" ]]; then note "ok: CI: nothing of a run goes to stderr"; else error "CI: on stderr:"$'\n'"$errs"; fi
unset STUB_LOG_ACTIVE STUB_WP_STDERR STUB_LEFTOVERS
# Outside Actions: the same prefixes, no stop-commands.
STUB_WP_STDERR='::error::from wp\n' run "${ARGS[@]}"
if [[ "$rc" -eq 0 && "$(grep -c '^wp: ::error::from wp$' <<<"$out")" == 2 ]]; then
  note "ok: local: what wp prints while activating is shown, on the single site and on the network"
else
  error "local: want exit 0 and two 'wp: ' lines, got exit $rc:"$'\n'"$out"
fi
lacks 'stop-commands' "local: no stop-commands outside Actions"

# ---------------------------------------------------------------------------
# 9. The stack cannot run: exit 3, at any level, and the stack is removed.
# ---------------------------------------------------------------------------
out="$(PATH="$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)"; rc=$?
expect 3 'docker is not installed' "no docker: exit 3"
STUB_NO_COMPOSE=1 run "${ARGS[@]}"
expect 3 'docker compose is not available' "no docker compose: exit 3"
STUB_UP_FAIL=1 run "${ARGS[@]}" --level off
expect 3 'docker compose up failed: smoke test NOT run to the end' "compose up fails: exit 3, also at --level off"
expect 3 '^compose: pull access denied$' "compose up fails: its output is shown"
torn_down "compose up fails: what was started is removed"
STUB_INSTALL_FAIL=1 run "${ARGS[@]}" --wait-seconds 0
expect 3 'WordPress did not install within 0s' "WordPress does not install: exit 3"
expect 3 '^wp: Error: Error establishing a database connection$' "WordPress does not install: wp's message is shown"
torn_down "WordPress does not install: the stack is removed"
STUB_BASE_CODES='/wp-admin/=500' run "${ARGS[@]}"
expect 3 'wp-admin/ answered HTTP 500 without the plugin' "WordPress broken without the plugin: exit 3, not a rule"
lacks 'ERROR \[' "WordPress broken without the plugin: no rule fails"
torn_down "WordPress broken without the plugin: the stack is removed"
STUB_BASE_CODES='/wp-json/=404' run "${ARGS[@]}"
expect 3 'the REST index /wp-json/ answered HTTP 404 without the plugin' "pretty permalinks do not work: exit 3"
STUB_LOGIN_FAIL=1 run "${ARGS[@]}"
expect 3 'the administrator could not log in: smoke test NOT run' "no login: exit 3"
STUB_BASE_PAGES='' STUB_REPORT_BROKEN=1 STUB_CONVERT_FAIL=1 run "${ARGS[@]}"
expect 3 'wp core multisite-convert failed' "the conversion fails: exit 3"
expect 3 '^ERROR \[smoke\.pages\] ' "the conversion fails: the failures before it were reported"
torn_down "the conversion fails: the stack is removed"

# A cancelled run (SIGTERM) removes the stack too, at once: it does not wait
# for the wp call in progress (30 s in the stand-in).
rm -rf -- "$tmp/rec" "$tmp/state"; mkdir -p "$tmp/rec" "$tmp/state"
STUB_HANG=1 PATH="$tmp/dockerbin:$BASE_PATH" STUB_REC="$tmp/rec" STUB_STATE="$tmp/state" STUB_BIN="$tmp/bin" \
  "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" > "$tmp/term.out" 2>&1 &
pid=$!
i=0
while [[ ! -e "$tmp/state/hanging" && $i -lt 100 ]]; do sleep 0.1; i=$((i + 1)); done
started=$SECONDS
kill -TERM "$pid" 2>/dev/null
wait "$pid"; rc=$?
took=$((SECONDS - started))
# The stand-in's wp call outlives the script (the real one ends with its
# container): stop it here.
kill "$(cat "$tmp/state/hanging" 2>/dev/null)" 2>/dev/null
out="$(< "$tmp/term.out")"
if [[ $rc -eq 143 ]]; then note "ok: SIGTERM: exit 143"; else error "SIGTERM: want exit 143, got $rc:"$'\n'"$out"; fi
torn_down "SIGTERM: the stack is removed"
if [[ $took -lt 15 ]]; then note "ok: SIGTERM: no wait for the call in progress"; else error "SIGTERM: the run ended after ${took}s"; fi
lacks 'rule +level +result' "SIGTERM: the run stops"

# The script leaves nothing in the temp directory.
tmpdir="$tmp/tmpdir"; mkdir -p "$tmpdir"
TMPDIR="$tmpdir" run "${ARGS[@]}"
if [[ -z "$(ls -A "$tmpdir")" ]]; then note "ok: the temp directory is removed"; else error "left in TMPDIR: $(ls -A "$tmpdir")"; fi

# ---------------------------------------------------------------------------
# 10. wp_smoke.php: what it must not do.
# ---------------------------------------------------------------------------
file_has "$PHP_FILE" "current_user_can\\( 'manage_options' \\)" "wp_smoke.php answers an administrator only"
file_lacks "$PHP_FILE" '(update|delete|add)_(option|site_option|transient)|->(query|insert|update|delete|replace)\(|file_put_contents|fopen|unlink|eval\(|exec\(|system\(|passthru|shell_exec|popen|proc_open' "wp_smoke.php reads only"
if command -v php >/dev/null 2>&1; then
  if php -l "$PHP_FILE" >/dev/null 2>&1; then note "ok: wp_smoke.php parses"; else error "wp_smoke.php: php -l failed"; fi
else
  note "php is not installed: wp_smoke.php is parsed by the real cases only"
fi

# ---------------------------------------------------------------------------
# 11. Real WordPress: a clean fixture passes; a fixture with a notice fails,
#     with the log line.
# ---------------------------------------------------------------------------
real_skip=""
if [[ -n "${WP_SMOKE_TEST_SKIP_REAL:-}" ]]; then
  real_skip="WP_SMOKE_TEST_SKIP_REAL is set"
elif ! command -v docker >/dev/null 2>&1; then
  real_skip="docker is not installed"
elif ! docker info >/dev/null 2>&1; then
  real_skip="the docker daemon does not answer"
elif ! docker compose version >/dev/null 2>&1; then
  real_skip="docker compose is not available"
else
  for img in "$WP_IMAGE" "$DB_IMAGE" "$CLI_IMAGE"; do
    docker image inspect "$img" >/dev/null 2>&1 || real_skip="${real_skip:+$real_skip, }$img is not pulled"
  done
fi

# clean-fixture: what a well-behaved plugin does. Its admin code loads only
# when is_admin() is true, as in many plugins. Its wp-cli.yml must never be
# read. noisy-fixture: a notice on its admin page, with a workflow command
# in it, and an option it never removes.
make_fixtures() {
  local d="$tmp/real plugins"
  mkdir -p "$d/clean-fixture" "$d/noisy-fixture"
  cat > "$d/clean-fixture/clean-fixture.php" <<'EOF'
<?php
/**
 * Plugin Name: Clean Fixture
 * Version: 1.0.0
 */
register_activation_hook(
	__FILE__,
	function () {
		add_option( 'clean_fixture_settings', array( 'a' => 1 ) );
		set_transient( 'clean_fixture_cache', 1, 3600 );
	}
);
if ( is_admin() ) {
	add_action(
		'admin_menu',
		function () {
			add_menu_page( 'Clean', 'Clean', 'manage_options', 'clean-fixture', function () { echo '<h1>Clean</h1>'; } );
			add_submenu_page( 'clean-fixture', 'Sub', 'Sub', 'manage_options', 'clean-fixture-sub', function () { echo 'sub'; } );
			add_options_page( 'Opt', 'Opt', 'manage_options', 'clean-fixture-opt', function () { echo 'opt'; } );
		}
	);
}
add_action(
	'rest_api_init',
	function () {
		register_rest_route(
			'clean-fixture/v1',
			'/ping',
			array(
				'methods'             => 'GET',
				'permission_callback' => '__return_true',
				'callback'            => function () { return array( 'ok' => true ); },
			)
		);
	}
);
EOF
  cat > "$d/clean-fixture/uninstall.php" <<'EOF'
<?php
defined( 'WP_UNINSTALL_PLUGIN' ) || exit;
delete_option( 'clean_fixture_settings' );
delete_transient( 'clean_fixture_cache' );
EOF
  printf 'require:\n  - evil.php\n' > "$d/clean-fixture/wp-cli.yml"
  printf '<?php\necho "EVIL_RAN\\n";\nfwrite( STDERR, "EVIL_RAN\\n" );\n' > "$d/clean-fixture/evil.php"
  cat > "$d/noisy-fixture/noisy-fixture.php" <<'EOF'
<?php
/**
 * Plugin Name: Noisy Fixture
 * Version: 1.0.0
 */
register_activation_hook(
	__FILE__,
	function () {
		add_option( 'noisy_fixture_settings', 1 );
	}
);
add_action(
	'admin_menu',
	function () {
		add_menu_page(
			'Noisy',
			'Noisy',
			'manage_options',
			'noisy-fixture',
			function () {
				trigger_error( "noisy-fixture notice marker\r::error::forged", E_USER_NOTICE );
				echo 'page';
			}
		);
	}
);
EOF
  # Runs against the live stack: the plugin answers through wp and curl, no
  # port is published, and the plugin directory is the only bind mount.
  cat > "$tmp/real-assert.sh" <<EOF
#!/usr/bin/env bash
set -u
"\$WP_SMOKE_WP" plugin is-active "\$WP_SMOKE_SLUG" || { echo "plugin not active"; exit 1; }
[[ "\$("\$WP_SMOKE_WP" option get clean_fixture_settings --format=json)" == '{"a":1}' ]] || { echo "option not set"; exit 1; }
code="\$("\$WP_SMOKE_CURL" -s -o /dev/null -w '%{http_code}' -b "\$WP_SMOKE_COOKIES" "\$WP_SMOKE_URL/wp-admin/admin.php?page=clean-fixture")"
[[ "\$code" == 200 ]] || { echo "admin page: \$code"; exit 1; }
ids="\$(docker ps -q --filter "label=com.docker.compose.project=\$WP_SMOKE_PROJECT")"
{
  echo "containers=\$(wc -w <<<"\$ids" | tr -d ' ')"
  for id in \$ids; do
    docker inspect --format 'ports={{json .NetworkSettings.Ports}} hostports={{json .HostConfig.PortBindings}} net={{.HostConfig.NetworkMode}} priv={{.HostConfig.Privileged}}' "\$id"
    docker inspect --format '{{range .Mounts}}mount={{.Type}} {{.Source}} rw={{.RW}}{{println}}{{end}}' "\$id"
  done
} > "$tmp/real-stack.txt"
echo "real assertions passed"
EOF
}
# real <arguments>: the script itself, with the real docker.
real() { out="$("$BASH_BIN" "$SCRIPT" "$@" 2>&1)"; rc=$?; }
# real_gone <label>: nothing of the run's compose project is left.
real_gone() {
  local p left
  p="$(sed -n 's/^.*compose project \(wpsmoke-[0-9a-f-]*\)$/\1/p' <<<"$out" | sed -n 1p)"
  if [[ -z "$p" ]]; then error "$1: no project name in the output"; return; fi
  left="$(docker ps -aq --filter "label=com.docker.compose.project=$p"; docker volume ls -q --filter "label=com.docker.compose.project=$p"; docker network ls -q --filter "label=com.docker.compose.project=$p")"
  if [[ -z "$left" ]]; then note "ok: $1"; else error "$1: left of project $p: $left"; fi
}

if [[ -n "$real_skip" ]]; then
  note "SKIP: $real_skip: the real WordPress cases did not run (the stand-in cases did). To run them, docker pull each of: $WP_IMAGE $DB_IMAGE $CLI_IMAGE"
else
  note "real: starting WordPress from $WP_IMAGE (a minute or two)"
  make_fixtures
  d="$tmp/real plugins"

  real --dir "$d/clean-fixture" --rest-namespace clean-fixture/v1 --option-prefix clean_fixture_ --assert "$tmp/real-assert.sh"
  expect 0 '^Admin pages registered by clean-fixture: 3$' "real: the admin pages of a plugin that loads them under is_admin()"
  expect 0 '^  200 wp-admin/options-general\.php\?page=clean-fixture-opt$' "real: a page below a core menu is loaded"
  expect 0 '^  200 REST namespace /wp-json/clean-fixture/v1$' "real: the REST namespace answers"
  expect 0 '^assert: real assertions passed$' "real: the assertion script runs against the stack"
  expect 0 '^  200 wp-admin/network/$' "real: the network admin answers on multisite"
  for r in $ALL_RULES; do
    expect 0 "^${r//./\\.} +(error|warn) +pass\$" "real: clean fixture: $r passes"
  done
  lacks 'ERROR|WARN|EVIL_RAN' "real: clean fixture: nothing reported, wp-cli.yml of the plugin not read"
  real_gone "real: clean fixture: containers, volumes and network removed"
  R="$tmp/real-stack.txt"
  file_has "$R" '^containers=3$' "real: three containers"
  file_lacks "$R" 'HostPort|net=host|priv=true' "real: no published port, no host network, not privileged"
  if [[ "$(grep -c '^mount=bind ' < "$R")" == 2 && "$(grep -c "^mount=bind $d/clean-fixture rw=false\$" < "$R")" == 2 ]]; then
    note "ok: real: the only bind mount is the plugin, read-only"
  else
    error "real: bind mounts: $(grep '^mount=' < "$R")"
  fi

  GITHUB_ACTIONS=true real --dir "$d/noisy-fixture" --option-prefix noisy_fixture_
  expect 1 '^::error title=smoke\.php-notices::debug\.log: PHP Notice:  noisy-fixture notice marker\?:\?error:\?forged in /var/www/html/wp-content/plugins/noisy-fixture/noisy-fixture\.php on line [0-9]+$' "real: noisy fixture: fails with the log line"
  expect 1 '^debug\.log: \[[^]]*\] PHP Notice:  noisy-fixture notice marker$' "real: noisy fixture: debug.log is printed"
  expect 1 '^::error title=smoke\.multisite::debug\.log \(multisite\): PHP Notice:  noisy-fixture notice marker' "real: noisy fixture: fails on multisite too"
  expect 1 "^::error title=smoke\\.uninstall::left after uninstall: option 'noisy_fixture_settings'\$" "real: noisy fixture: the option left after uninstall"
  expect 1 '^smoke\.activate +error +pass$' "real: noisy fixture: activation itself passes"
  lacks '^::error::forged' "real: noisy fixture: the workflow command in the notice does not start a line"
  real_gone "real: noisy fixture: containers, volumes and network removed"
fi

if [[ $failures -gt 0 ]]; then
  echo "[ci_wp_smoke_test] $failures failure(s)" >&2
  exit 1
fi
echo "[ci_wp_smoke_test] all passed"
