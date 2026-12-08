#!/usr/bin/env bash
# SCRIPT: ci_wp_block_asset_deps_test.sh
# DESCRIPTION: Tests scripts/ci_wp_block_asset_deps.sh with wp and docker stand-ins, and against real WordPress 6.5 and 6.6 when the pinned images are at hand.
# USAGE: bash tests/ci_wp_block_asset_deps_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_wp_block_asset_deps_test.sh
# ----------------------------------------------------
#
# The stand-ins print the report scripts/wp_block_asset_deps.php prints. The
# real cases start MariaDB, WordPress and wp-cli containers from the images
# pinned in lib/ci_defaults.sh, install generated fixture plugins and run the
# script with --container. They run only when docker works and every image is
# already pulled (no network in tests); otherwise they say so.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

SCRIPT="$ROOT_DIR/scripts/ci_wp_block_asset_deps.sh"
PHP_FILE="$ROOT_DIR/scripts/wp_block_asset_deps.php"
failures=0
note()  { echo "[ci_wp_block_asset_deps_test] $*"; }
error() { echo "[ci_wp_block_asset_deps_test][ERROR] $*" >&2; failures=$((failures+1)); }

for f in "$SCRIPT" "$PHP_FILE"; do
  if [[ ! -f "$f" ]]; then
    error "$f is missing"
    exit 1
  fi
done

tmp="$(mktemp -d)"
real_containers=()
real_net=""
cleanup() {
  if [[ ${#real_containers[@]} -gt 0 ]]; then docker rm -f -v "${real_containers[@]}" >/dev/null 2>&1; fi
  if [[ -n "$real_net" ]]; then docker network rm "$real_net" >/dev/null 2>&1; fi
  rm -rf -- "$tmp"
}
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then cleanup; fi' EXIT

unset CI GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_OUTPUT WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
cd "$tmp" || exit 1

# ---------------------------------------------------------- the stand-ins
# wp: records its arguments, directory, config and stdin per run (base: with
# --skip-plugins; check: without) and prints the report in STUB_BASE or
# STUB_CHECK. STUB_FAIL=<run> fails that run, STUB_INJECT adds hostile lines,
# STUB_NONL ends stderr without a newline.
mkdir -p "$tmp/bin" "$tmp/wpbin" "$tmp/dockerbin" "$tmp/rec"
cat > "$tmp/bin/fake-wp" <<EOF
#!/usr/bin/env bash
rec="$tmp/rec"
EOF
cat >> "$tmp/bin/fake-wp" <<'EOF'
run=check
for a in "$@"; do case "$a" in --skip-plugins=*) run=base ;; esac; done
printf '%s\n' "$@" > "$rec/$run.args"
printf 'cwd=%s\nconfig=%s\n' "$PWD" "${WP_CLI_CONFIG_PATH:-}" > "$rec/$run.env"
ls -A . > "$rec/$run.ls" 2>/dev/null
cat > "$rec/$run.stdin"
if [[ -n "${STUB_INJECT:-}" ]]; then
  printf 'Warning: in x.php\n::error::pwned\rok\r::add-mask::y\n' >&2
  printf '::warning::from stdout\n'
fi
if [[ "${STUB_FAIL:-}" == "$run" ]]; then echo "Error: stub failure" >&2; exit 1; fi
[[ -z "${STUB_NONL:-}" ]] || printf 'Warning: no newline at the end' >&2
if [[ "$run" == base ]]; then cat "$STUB_BASE"; else cat "$STUB_CHECK"; fi
EOF
chmod +x "$tmp/bin/fake-wp"
printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$tmp/bin/fake-wp" > "$tmp/wpbin/wp"
# docker exec ... <container> id -u, or ... <container> wp ...: the arguments
# are recorded, then everything from "wp" on goes to the wp stand-in.
cat > "$tmp/dockerbin/docker" <<EOF
#!/usr/bin/env bash
rec="$tmp/rec"
fake="$tmp/bin/fake-wp"
EOF
cat >> "$tmp/dockerbin/docker" <<'EOF'
[[ -z "${STUB_DOCKER_DOWN:-}" ]] || { echo "Error: No such container" >&2; exit 1; }
n=0
for a in "$@"; do
  n=$((n + 1))
  if [[ "$a" == id ]]; then printf '%s\n' "$@" > "$rec/docker-id.args"; echo "${STUB_UID:-82}"; exit 0; fi
  if [[ "$a" == wp || "$a" == other-wp ]]; then
    printf '%s\n' "$@" > "$rec/docker.args"
    shift "$n"; exec "$fake" "$@"
  fi
done
exit 64
EOF
chmod +x "$tmp/wpbin/wp" "$tmp/dockerbin/docker"

# A PATH with every system tool except wp and docker.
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

# report <file> <state> <version> <modules> "<block> <block>..." [finding]...
# <modules>: the script module count of every fixture/* block.
# <state>: on (active and loaded), skipped (active, not loaded: what
# --skip-plugins gives) or inactive.
report() {
  local file="$1" state="$2" ver="$3" modules="$4" blocks="$5" b m sep="" n=0 active=true loaded=true
  shift 5
  case "$state" in skipped) loaded=false ;; inactive) active=false; loaded=false ;; esac
  {
    printf '\n{"tool":"wp_block_asset_deps","wp_version":"%s","plugin":"fixture-block","active":%s,"loaded":%s,\n"blocks":[\n' "$ver" "$active" "$loaded"
    for b in $blocks; do
      case "$b" in fixture/*) m="$modules" ;; *) m=0 ;; esac
      printf '%s{"block":"%s","script_modules":%s}' "$sep" "$b" "$m"; sep=$',\n'; n=$((n + 1))
    done
    [[ $n -eq 0 ]] || echo
    printf '],\n"findings":[\n'
    sep=""
    for b in "$@"; do printf '%s%s' "$sep" "$b"; sep=$',\n'; done
    [[ $# -eq 0 ]] || echo
    printf '],\n"block_count":%s,"finding_count":%s}\n' "$n" "$#"
  } > "$file"
}
# finding <problem> <block> <field> <handle> <missing> <via>
finding() { printf '{"problem":"%s","block":"%s","field":"%s","handle":"%s","missing":"%s","via":"%s"}' "$@"; }

CORE="core/image core/paragraph"
H=fixture-jsx-editor-script
report "$tmp/base.json" skipped 6.5.5 0 "$CORE"
export STUB_BASE="$tmp/base.json" STUB_CHECK="$tmp/check.json"

ARGS=(--plugin fixture-block --path /srv/wp)
run()    { out="$(PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "$@" 2>&1)"; rc=$?; }
run_on() { local p="$1"; shift; out="$(PATH="$p" "$BASH_BIN" "$SCRIPT" "$@" 2>&1)"; rc=$?; }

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
file_has()   { if grep -E -- "$2" < "$1" >/dev/null; then note "ok: $3"; else error "$3: /$2/ not in $1:"$'\n'"$(< "$1")"; fi; }
file_lacks() { if grep -E -- "$2" < "$1" >/dev/null; then error "$3: /$2/ in $1:"$'\n'"$(< "$1")"; else note "ok: $3"; fi; }

# ---------------------------------------------------------------------------
# 1. Pass: every handle and dependency registered.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.6.2 0 "$CORE fixture/jsx"
run "${ARGS[@]}"
expect 0 'WordPress 6\.6\.2: 1 block type\(s\) registered by fixture-block: fixture/jsx$' "pass: the plugin's block is named"
expect 0 'block\.asset-deps +error +pass' "pass: rule passes"
file_has   "$tmp/rec/base.args" '^--skip-plugins=fixture-block$' "first run skips the plugin"
file_lacks "$tmp/rec/check.args" 'skip-plugins' "second run loads the plugin"
for r in base check; do
  file_has "$tmp/rec/$r.args" '^--path=/srv/wp$' "$r run: --path as one argument"
  if [[ "$(tail -n 3 "$tmp/rec/$r.args" | tr '\n' ' ')" == "eval-file - fixture-block " ]]; then
    note "ok: $r run: eval-file - <slug>"
  else
    error "$r run: arguments do not end in eval-file - fixture-block:"$'\n'"$(< "$tmp/rec/$r.args")"
  fi
  if cmp -s "$tmp/rec/$r.stdin" "$PHP_FILE"; then note "ok: $r run: the PHP file on stdin"; else error "$r run: stdin is not $PHP_FILE"; fi
done
# Called from a checkout with a wp-cli.yml: wp must not run there.
mkdir -p "$tmp/checkout"
printf 'require:\n  - evil.php\n' > "$tmp/checkout/wp-cli.yml"
out="$(cd "$tmp/checkout" && PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" --plugin fixture-block 2>&1)" || error "run from a checkout failed: $out"
file_lacks "$tmp/rec/check.env" "^cwd=$tmp/checkout\$" "wp does not run from the caller's directory (its wp-cli.yml)"
if [[ ! -s "$tmp/rec/check.ls" ]]; then note "ok: wp runs from an empty directory"; else error "wp's directory is not empty: $(< "$tmp/rec/check.ls")"; fi
cfg="$(sed -n 's/^config=//p' "$tmp/rec/check.env")"
if [[ -n "$cfg" && "$cfg" != "$tmp/checkout"* ]]; then note "ok: WP_CLI_CONFIG_PATH is set, outside the checkout"; else error "WP_CLI_CONFIG_PATH not set: '$cfg'"; fi
file_has "$tmp/rec/check.args" "^--path=$tmp/checkout\$" "--path defaults to the current directory"

# ---------------------------------------------------------------------------
# 2. A missing dependency: block, handle and dependency are named.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding dependency fixture/jsx editorScript "$H" react-jsx-runtime "$H")"
run "${ARGS[@]}"
expect 1 "^ERROR \\[block\\.asset-deps\\] block fixture/jsx: editorScript handle '$H' depends on 'react-jsx-runtime', which is not registered on WordPress 6\\.5\\.5" "missing dependency: block, field, handle, dependency, version"
expect 1 'core registers it from WordPress 6\.6: register a fallback handle, or raise Requires at least' "missing react-jsx-runtime: the remedy"
expect 1 'block\.asset-deps +error +fail' "missing dependency: rule fails"
lacks 'through' "a direct dependency has no chain"
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding dependency fixture/jsx viewScript top-h deep-dep "top-h > mid-h")" \
  "$(finding dependency fixture/jsx style style-h style-dep style-h)"
run "${ARGS[@]}"
expect 1 "viewScript handle 'top-h' depends on 'deep-dep', which is not registered on WordPress 6\\.5\\.5 \\(through top-h > mid-h\\)\$" "transitive dependency: the chain"
expect 1 "style handle 'style-h' depends on 'style-dep'" "every finding is reported"
lacks 'react-jsx-runtime|fallback' "no react-jsx-runtime remedy for another handle"

# ---------------------------------------------------------------------------
# 3. A handle nothing registered.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding handle fixture/jsx editorStyle nope-style nope-style "")"
run "${ARGS[@]}"
expect 1 "^ERROR \\[block\\.asset-deps\\] block fixture/jsx: editorStyle handle 'nope-style' is not registered on WordPress 6\\.5\\.5\$" "missing handle"

# ---------------------------------------------------------------------------
# 4. Only the plugin's blocks: core's and other plugins' findings are left out.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding dependency core/image editorScript core-h core-dep core-h)" \
  "$(finding handle core/paragraph style core-style core-style "")"
run "${ARGS[@]}"
expect 0 'block\.asset-deps +error +pass' "a finding on a block of the first run does not fail"
lacks 'core-dep|core-style' "a finding on a block of the first run is not printed"
# A block name is matched whole, not as a prefix or pattern.
report "$tmp/base.json" skipped 6.5.5 0 "$CORE fixture/jsx-old other/x"
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx fixture/jsx-old other/x" \
  "$(finding handle fixture/jsx script a a "")" "$(finding handle fixture/jsx-old script b b "")"
run "${ARGS[@]}"
expect 1 "1 block type\\(s\\) registered by fixture-block: fixture/jsx\$" "block names compared whole"
expect 1 "handle 'a' is not registered" "the plugin's block still reported"
lacks "handle 'b'" "the other plugin's block is not reported"
report "$tmp/base.json" skipped 6.5.5 0 "$CORE"

# ---------------------------------------------------------------------------
# 5. Levels.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding dependency fixture/jsx editorScript "$H" react-jsx-runtime "$H")"
run "${ARGS[@]}" --rule-level block.asset-deps=warn
expect 0 "^WARN \\[block\\.asset-deps\\] block fixture/jsx: editorScript handle '$H' depends on 'react-jsx-runtime'" "warn: reported, exit 0"
expect 0 'block\.asset-deps +warn +fail' "warn: summary"
run "${ARGS[@]}" --level warn
expect 0 '^WARN \[block\.asset-deps\]' "--level warn"
rm -f -- "$tmp/rec/"*
run "${ARGS[@]}" --rule-level block.asset-deps=off
expect 0 'block\.asset-deps +off +off' "off: exit 0"
lacks 'ERROR|WARN' "off: nothing reported"
if [[ -z "$(ls -A "$tmp/rec")" ]]; then note "ok: off: wp is not run"; else error "off: wp was run"; fi
out="$(WP_GUARDS_RULE_LEVELS=block.asset-deps=warn PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)"; rc=$?
expect 0 '^WARN \[block\.asset-deps\]' "WP_GUARDS_RULE_LEVELS"
printf 'rules:\n  block.asset-deps: warn\n' > "$tmp/guards.yml"
run "${ARGS[@]}" --config "$tmp/guards.yml"
expect 0 '^WARN \[block\.asset-deps\]' "--config"
run "${ARGS[@]}"
expect 1 '^ERROR \[block\.asset-deps\]' "default level is error"

# ---------------------------------------------------------------------------
# 6. A plugin with no block type.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.5.5 0 "$CORE"
run "${ARGS[@]}"
expect 1 '^ERROR \[block\.asset-deps\] plugin fixture-block registers no block type on WordPress 6\.5\.5' "no block type fails"
run "${ARGS[@]}" --allow-no-blocks
expect 0 '0 block type\(s\) registered by fixture-block$' "--allow-no-blocks passes"
lacks 'Not checked' "no script module note for a block without one"
report "$tmp/check.json" on 6.6.2 2 "$CORE fixture/jsx fixture/view"
run "${ARGS[@]}"
expect 0 '^Not checked: the script modules \(viewScriptModule\) of fixture/jsx, fixture/view$' "script modules: said to be unchecked, by block"
# Another plugin's block with a script module is not named.
report "$tmp/check.json" on 6.6.2 0 "$CORE fixture/jsx"
sed 's/{"block":"core\/image","script_modules":0}/{"block":"core\/image","script_modules":4}/' "$tmp/check.json" > "$tmp/mod.json"
STUB_CHECK="$tmp/mod.json" run "${ARGS[@]}"
expect 0 'block\.asset-deps +error +pass' "a core block with a script module"
lacks 'Not checked' "no script module note for a core block"

# ---------------------------------------------------------------------------
# 7. The check could not run: exit 3 at any level.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx"
for r in base check; do
  STUB_FAIL=$r run "${ARGS[@]}" --level warn
  expect 3 'wp: Error: stub failure' "wp fails in the $r run: its output is shown"
  expect 3 'wp eval-file failed \(exit 1\): block assets NOT checked' "wp fails in the $r run: exit 3 at warn"
done
report "$tmp/check.json" inactive 6.5.5 0 "$CORE"
run "${ARGS[@]}" --allow-no-blocks
expect 3 'plugin fixture-block is not active' "inactive plugin: exit 3, not a pass"
report "$tmp/check.json" skipped 6.5.5 0 "$CORE"
run "${ARGS[@]}" --allow-no-blocks
expect 3 'plugin fixture-block is active, and WordPress did not load it' "active plugin that was not loaded: exit 3"
report "$tmp/base.json" on 6.5.5 0 "$CORE"
run "${ARGS[@]}"
expect 3 'still loads fixture-block with --skip-plugins' "plugin loaded in the first run: exit 3"
report "$tmp/base.json" skipped 6.5.5 0 "$CORE"
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" "$(finding handle fixture/jsx script a a "")"
sed '$d' "$tmp/check.json" > "$tmp/cut.json"
STUB_CHECK="$tmp/cut.json" run "${ARGS[@]}"
expect 3 'did not print one complete report \(run with the plugin\)' "report without its last line: exit 3"
grep -v '"problem"' "$tmp/check.json" > "$tmp/dropped.json"
STUB_CHECK="$tmp/dropped.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "a finding line lost: exit 3, not a pass"
cat "$tmp/check.json" "$tmp/check.json" > "$tmp/twice.json"
STUB_CHECK="$tmp/twice.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "two reports: exit 3"
: > "$tmp/empty.json"
STUB_CHECK="$tmp/empty.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "no report: exit 3"
# A count is compared as text: nothing in the report reaches bash arithmetic.
sed 's/"finding_count":1}/"finding_count":01}/' "$tmp/check.json" > "$tmp/octal.json"
STUB_CHECK="$tmp/octal.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "finding_count 01 is not 1"
sed 's/"block_count":3,/"block_count":03,/' "$tmp/check.json" > "$tmp/octal.json"
STUB_CHECK="$tmp/octal.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "block_count 03 is not 3"
# A second header line (text the plugin printed) must not replace the first.
{ cat "$tmp/check.json"; head -n 2 "$tmp/base.json"; } > "$tmp/forged.json"
STUB_CHECK="$tmp/forged.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "a second header line: exit 3"
{ cat "$tmp/check.json"; tail -n 1 "$tmp/check.json"; } > "$tmp/forged.json"
STUB_CHECK="$tmp/forged.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "a second footer line: exit 3"
sed 's/"block_count":3,/"block_count":a[$(touch '"${tmp//\//\\/}"'\/arith-ran)],/' "$tmp/check.json" > "$tmp/arith.json"
STUB_CHECK="$tmp/arith.json" run "${ARGS[@]}"
expect 3 'did not print one complete report' "a count that is no number: exit 3"
if [[ ! -e "$tmp/arith-ran" ]]; then note "ok: a count is never evaluated"; else error "a count was evaluated as arithmetic"; fi
# Lines around the report (a PHP notice) are ignored.
{ echo "Notice: something in /srv/wp/x.php on line 3"; cat "$tmp/check.json"; echo "Deprecated: more"; } > "$tmp/noise.json"
STUB_CHECK="$tmp/noise.json" run "${ARGS[@]}"
expect 1 "handle 'a' is not registered" "notices around the report are ignored"
sed 's/$/\r/' "$tmp/check.json" > "$tmp/crlf.json"
STUB_CHECK="$tmp/crlf.json" run "${ARGS[@]}"
expect 1 "handle 'a' is not registered" "a report with CRLF line ends is read"
run_on "$BASE_PATH" "${ARGS[@]}"
expect 3 'wp is not installed' "no wp: exit 3"
run_on "$BASE_PATH" "${ARGS[@]}" --container some-cli
expect 3 'docker is not installed' "--container without docker: exit 3"
STUB_DOCKER_DOWN=1 run_on "$tmp/dockerbin:$BASE_PATH" "${ARGS[@]}" --container some-cli
expect 3 'docker exec failed in container some-cli' "--container not running: exit 3"

# ---------------------------------------------------------------------------
# 8. --wp and --container.
# ---------------------------------------------------------------------------
mkdir -p "$tmp/alt dir"
cp "$tmp/wpbin/wp" "$tmp/alt dir/my-wp"
report "$tmp/check.json" on 6.6.2 0 "$CORE fixture/jsx"
run_on "$BASE_PATH" "${ARGS[@]}" --wp "$tmp/alt dir/my-wp"
expect 0 'block\.asset-deps +error +pass' "--wp: a command with a space in its path"
out="$(cd "$tmp/alt dir" && PATH="$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" --wp ./my-wp 2>&1)"; rc=$?
expect 0 'block\.asset-deps +error +pass' "--wp: a relative command still runs from the empty directory"
run "${ARGS[@]}" --url example.test/site
file_has "$tmp/rec/check.args" '^--url=example\.test/site$' "--url reaches wp"
file_has "$tmp/rec/base.args" '^--url=example\.test/site$' "--url reaches wp in both runs"
# wp-cli refuses root without --allow-root (the bash 3.2 image runs as root).
if [[ "$(id -u)" == 0 ]]; then
  file_has "$tmp/rec/check.args" '^--allow-root$' "--allow-root as root"
else
  file_lacks "$tmp/rec/check.args" 'allow-root' "no --allow-root for a normal user"
fi

rm -f -- "$tmp/rec/"*
run_on "$tmp/dockerbin:$BASE_PATH" --plugin fixture-block --container some-cli
expect 0 'in container some-cli \(WordPress at /var/www/html\)' "--container: default path"
want="exec -i -w / -e WP_CLI_CONFIG_PATH=/dev/null some-cli wp --path=/var/www/html eval-file - fixture-block "
if [[ "$(tr '\n' ' ' < "$tmp/rec/docker.args")" == "$want" ]]; then
  note "ok: --container: docker exec from /, empty wp-cli config"
else
  error "--container: docker arguments: $(tr '\n' ' ' < "$tmp/rec/docker.args")"
fi
if cmp -s "$tmp/rec/check.stdin" "$PHP_FILE"; then note "ok: --container: the PHP file on stdin"; else error "--container: stdin is not the PHP file"; fi
STUB_UID=0 run_on "$tmp/dockerbin:$BASE_PATH" --plugin fixture-block --container some-cli --container-user 33:33 --wp other-wp --path /srv/site
want="exec -i -w / -e WP_CLI_CONFIG_PATH=/dev/null --user 33:33 some-cli other-wp --path=/srv/site --allow-root eval-file - fixture-block "
if [[ "$rc" -eq 0 && "$(tr '\n' ' ' < "$tmp/rec/docker.args")" == "$want" ]]; then
  note "ok: --container: user, wp command, path, --allow-root for uid 0"
else
  error "--container with a user: exit $rc, docker arguments: $(tr '\n' ' ' < "$tmp/rec/docker.args")"$'\n'"$out"
fi

# ---------------------------------------------------------------------------
# 9. Arguments.
# ---------------------------------------------------------------------------
run --path /srv/wp
expect 2 '--plugin is required' "no --plugin"
run --plugin
expect 2 'needs a value' "--plugin without a value"
run --plugin "my plugin"
expect 2 'bad --plugin' "space in --plugin"
run --plugin --skip-themes
expect 2 "--plugin needs a value, and .* starts with '-'" "an option as --plugin"
run --plugin ../x
expect 2 'bad --plugin' "a path as --plugin"
run "${ARGS[@]}" --container --privileged
expect 2 "--container needs a value, and .* starts with '-'" "an option as --container"
run "${ARGS[@]}" --container "a b"
expect 2 'bad --container' "space in --container"
run "${ARGS[@]}" --container c --container-user --privileged
expect 2 "--container-user needs a value, and .* starts with '-'" "an option as --container-user"
run "${ARGS[@]}" --container-user 33
expect 2 '--container-user needs --container' "--container-user alone"
run "${ARGS[@]}" --wp --info
expect 2 "--wp needs a value, and .* starts with '-'" "an option as --wp"
run "${ARGS[@]}" --wp ""
expect 2 'bad --wp' "empty --wp"
run --plugin fixture-block --path relative/dir
expect 2 'bad --path' "relative --path"
run --plugin fixture-block --path --require=/x.php
expect 2 "--path needs a value, and .* starts with '-'" "an option as --path"
run "${ARGS[@]}" --url --exec=x
expect 2 "--url needs a value, and .* starts with '-'" "an option as --url"
run "${ARGS[@]}" --url "a b"
expect 2 'bad --url' "space in --url"
run --plugin "x"$'\n'"y"
expect 2 'control character in an argument' "newline in --plugin"
run "${ARGS[@]}" --level loud
expect 2 'invalid level' "bad --level"
run "${ARGS[@]}" --rule-level block.asset-deps=loud
expect 2 'invalid level' "bad --rule-level"
run "${ARGS[@]}" --bogus
expect 2 'unknown option: --bogus' "unknown option"
run --help
expect 0 'Usage: scripts/ci_wp_block_asset_deps.sh' "--help"

# ---------------------------------------------------------------------------
# 10. GitHub Actions: annotations, and no workflow command from wp's output
#     or from a report value.
# ---------------------------------------------------------------------------
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding dependency fixture/jsx editorScript "$H" react-jsx-runtime "$H")"
GITHUB_ACTIONS=true run "${ARGS[@]}"
expect 1 "^::error title=block\\.asset-deps::block fixture/jsx: editorScript handle '$H' depends on 'react-jsx-runtime'" "CI: ::error annotation"
GITHUB_ACTIONS=true run "${ARGS[@]}" --level warn
expect 0 '^::warning title=block\.asset-deps::' "CI: ::warning annotation at warn"

# Hostile values: an escape sequence, a tab, a workflow command, an encoded
# newline, a non-ASCII byte. The report format has no quote or backslash.
esc="$(printf '\033')"; tab="$(printf '\t')"; hi="$(printf '\303\251')"
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding dependency fixture/jsx editorScript "h${tab}1${esc}[2J" "%0A::error::dep${hi}" "::add-mask::x")" \
  "$(finding handle fixture/jsx "::notice::f" "##[error]h" "##[error]h" "")"
all="$(STUB_INJECT=1 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)"; rc=$?
out="$all"
expect 1 "handle 'h\\?1\\?\\[2J' depends on '%250A:\\?error:\\?dep\\?\\?', which is not registered on WordPress 6\\.5\\.5 \\(through :\\?add-mask:\\?x\\)" "CI: report values printed without control or non-ASCII bytes, :: broken"
expect 1 "block fixture/jsx: :\\?notice:\\?f handle '##\\?error\\]h' is not registered" "CI: ##[ and :: in a value are broken"
# No workflow command anywhere but the start of the rule's own annotation.
if sed -e 's/^::error title=block\.asset-deps:://' -e '/^::stop-commands::[0-9a-f]*$/d' -e '/^::[0-9a-f]*::$/d' <<<"$all" | grep -E '::|##\[' | grep -v '^wp: ' >/dev/null; then
  error "CI: :: or ##[ from a report value reached the log:"$'\n'"$all"
else
  note "ok: CI: no :: or ##[ from a report value in the log"
fi
run "${ARGS[@]}"
lacks '::|##\[' "plain output: no :: or ##[ from a report value"
# A block name or version WordPress would not produce is not printed at all.
for bad in '##[error]x/y' '::warning::x/y' 'Fixture/Jsx' 'noslash'; do
  report "$tmp/check.json" on 6.5.5 0 "$CORE"
  sed "s|{\"block\":\"core/image\"|{\"block\":\"$bad\"|" "$tmp/check.json" > "$tmp/badname.json"
  STUB_CHECK="$tmp/badname.json" GITHUB_ACTIONS=true run "${ARGS[@]}"
  expect 3 'names 1 block type\(s\) with a name WordPress does not accept' "block name $bad: exit 3"
  if grep -F -- "$bad" <<<"$out" | grep -v '^wp: ' >/dev/null; then error "block name $bad was printed:"$'\n'"$out"; else note "ok: block name $bad is not printed"; fi
done
for bad in '::warning::v' '##[error]v' "6.5${esc}[31m" '6.5 x' ''; do
  report "$tmp/check.json" on "$bad" 0 "$CORE fixture/jsx"
  GITHUB_ACTIONS=true run "${ARGS[@]}"
  expect 3 'the report holds no valid WordPress version' "version '$(printf '%s' "$bad" | LC_ALL=C tr -c ' -~' '?')': exit 3"
  lacks '^::warning|^##\[|^WordPress ' "a bad version is not printed"
done
report "$tmp/check.json" on 6.7-RC1 0 "$CORE fixture/jsx"
run "${ARGS[@]}"
expect 0 '^WordPress 6\.7-RC1: 1 block type' "a pre-release version is accepted"
report "$tmp/check.json" on 6.5.5 0 "$CORE fixture/jsx" \
  "$(finding dependency fixture/jsx editorScript "h${tab}1${esc}[2J" "%0A::error::dep${hi}" "::add-mask::x")"
all="$(STUB_INJECT=1 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)"; rc=$?
if LC_ALL=C grep "[^ -~]" <<<"$all" >/dev/null; then error "CI: a control or non-ASCII byte reached the log:"$'\n'"$all"; else note "ok: CI: only printable ASCII in the log"; fi
errs="$(STUB_INJECT=1 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1 >/dev/null | tr '\r' '\n')"
toks="$(sed -n 's/^::stop-commands::\(.*\)$/\1/p' <<<"$errs")"
ntok=0; rest="$errs"
while IFS= read -r tok; do
  [[ -n "$tok" ]] || continue
  ntok=$((ntok + 1))
  if grep -Fx "::$tok::" <<<"$errs" >/dev/null; then :; else error "CI: stop-commands token never closed:"$'\n'"$errs"; fi
  rest="$(grep -Fxv -e "::stop-commands::$tok" -e "::$tok::" <<<"$rest")"
done <<<"$toks"
if [[ $ntok -eq 2 ]]; then note "ok: CI: wp output of both runs wrapped in stop-commands"; else error "CI: want 2 stop-commands blocks, got $ntok:"$'\n'"$errs"; fi
if [[ "$(sort -u <<<"$toks" | wc -l | tr -d ' ')" == 2 ]]; then note "ok: CI: a new token per block"; else error "CI: stop-commands token reused"; fi
if grep -E '^ *::' <<<"$rest" >/dev/null; then
  error "CI: a wp line starts a workflow command:"$'\n'"$errs"
else
  note "ok: CI: ::error::pwned reaches stderr only with a prefix"
fi
if grep -F 'wp: ::error::pwned' <<<"$errs" >/dev/null && grep -F 'wp: ::add-mask::y' <<<"$errs" >/dev/null; then
  note "ok: CI: wp lines shown with their prefix, CR split"
else
  error "CI: prefixed lines missing:"$'\n'"$errs"
fi
# A wp log with no final newline: the token that turns commands back on must
# still be a line of its own, or they stay off for the rest of the job.
errs="$(STUB_NONL=1 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1 >/dev/null)"
toks="$(sed -n 's/^::stop-commands::\(.*\)$/\1/p' <<<"$errs")"
ntok=0; closed=0
while IFS= read -r tok; do
  [[ -n "$tok" ]] || continue
  ntok=$((ntok + 1))
  if grep -Fx "::$tok::" <<<"$errs" >/dev/null; then closed=$((closed + 1)); fi
done <<<"$toks"
if [[ $ntok -eq 2 && $closed -eq 2 ]]; then
  note "ok: CI: a log without a final newline: commands are turned back on"
else
  error "CI: log without a final newline: $closed of $ntok stop-commands blocks closed:"$'\n'"$errs"
fi
if grep -F 'wp: Warning: no newline at the end' <<<"$errs" >/dev/null; then note "ok: CI: the unterminated line is shown"; else error "CI: unterminated line missing:"$'\n'"$errs"; fi
# stdout carries only this script's own lines: the report is not echoed.
outs="$(STUB_INJECT=1 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>/dev/null)"
if grep -E '^::' <<<"$outs" | grep -Ev '^::error title=block\.asset-deps::block fixture/jsx: ' >/dev/null; then
  error "CI: a workflow command other than the rule's annotation on stdout:"$'\n'"$outs"
else
  note "ok: CI: the only workflow command on stdout is the rule's annotation"
fi
# When wp fails its stdout is shown too, wrapped the same way.
errs="$(STUB_FAIL=check STUB_INJECT=1 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1 >/dev/null | tr '\r' '\n')"
if grep -F 'wp: ::warning::from stdout' <<<"$errs" >/dev/null && ! grep -E '^::warning' <<<"$errs" >/dev/null; then
  note "ok: CI: wp stdout of a failed run shown with a prefix"
else
  error "CI: wp stdout of a failed run:"$'\n'"$errs"
fi

# ---------------------------------------------------------------------------
# 11. Real WordPress: the fixture block fails on 6.5 and passes on 6.6.
# ---------------------------------------------------------------------------
unset STUB_BASE STUB_CHECK
# shellcheck source=/dev/null
source "$ROOT_DIR/lib/ci_defaults.sh"
OLD_IMAGE="$CI_DEFAULT_WP_TEST_FLOOR_IMAGE"; NEW_IMAGE="$CI_DEFAULT_WP_TEST_IMAGE"
DB_IMAGE="$CI_DEFAULT_WP_TEST_DB_IMAGE"; CLI_IMAGE="$CI_DEFAULT_WP_CLI_IMAGE"

real_skip=""
if ! command -v docker >/dev/null 2>&1; then
  real_skip="docker is not installed"
elif ! docker info >/dev/null 2>&1; then
  real_skip="the docker daemon does not answer"
else
  for img in "$OLD_IMAGE" "$NEW_IMAGE" "$DB_IMAGE" "$CLI_IMAGE"; do
    docker image inspect "$img" >/dev/null 2>&1 || real_skip="${real_skip:+$real_skip, }$img is not pulled"
  done
fi

# The fixture plugins. fixture-block is what the issue describes: a block
# built with a current @wordpress/scripts, whose editor script depends on
# react-jsx-runtime. fixture-probe holds the other shapes. fixture-fallback is
# the documented remedy.
make_fixtures() {
  local d="$tmp/plugins"
  mkdir -p "$d/fixture-block/build/jsx" "$d/fixture-probe" "$d/fixture-fallback"
  cat > "$d/fixture-block/fixture-block.php" <<'EOF'
<?php
/**
 * Plugin Name: Fixture Block
 * Version: 1.0.0
 */
add_action( 'init', function () {
	register_block_type( __DIR__ . '/build/jsx' );
} );
EOF
  cat > "$d/fixture-block/build/jsx/block.json" <<'EOF'
{
	"apiVersion": 3,
	"name": "fixture/jsx",
	"title": "Fixture JSX",
	"category": "widgets",
	"editorScript": "file:./index.js",
	"style": "file:./style.css"
}
EOF
  printf '/* fixture */\n' > "$d/fixture-block/build/jsx/index.js"
  printf '.wp-block-fixture-jsx { color: inherit; }\n' > "$d/fixture-block/build/jsx/style.css"
  cat > "$d/fixture-block/build/jsx/index.asset.php" <<'EOF'
<?php return array( 'dependencies' => array( 'react-jsx-runtime', 'wp-blocks', 'wp-element' ), 'version' => '1' );
EOF
  # A wp-cli.yml in the container's working directory must not be read.
  printf 'require:\n  - /var/www/html/evil.php\n' > "$d/wp-cli.yml"
  printf '<?php echo "EVIL_RAN\\n";\n' > "$d/evil.php"
  cat > "$d/fixture-probe/fixture-probe.php" <<'EOF'
<?php
/**
 * Plugin Name: Fixture Probe
 * Version: 1.0.0
 */
add_action( 'init', function () {
	// top -> mid -> leaf -> nowhere (not registered), with a mid <-> leaf cycle.
	wp_register_script( 'fixture-probe-leaf', plugins_url( 'a.js', __FILE__ ), array( 'fixture-probe-nowhere', 'fixture-probe-mid' ), '1', true );
	wp_register_script( 'fixture-probe-mid', plugins_url( 'b.js', __FILE__ ), array( 'fixture-probe-leaf', 'wp-element' ), '1', true );
	wp_register_script( 'fixture-probe-top', plugins_url( 'c.js', __FILE__ ), array( 'fixture-probe-mid', 'wp-blocks' ), '1', true );
	wp_register_style( 'fixture-probe-style', plugins_url( 'c.css', __FILE__ ), array( 'fixture-probe-nostyle' ), '1' );
	register_block_type( 'fixture-probe/chain', array(
		'editor_script_handles' => array( 'fixture-probe-top' ),
		'style_handles'         => array( 'fixture-probe-style' ),
	) );
	register_block_type( 'fixture-probe/nohandle', array(
		'view_script_handles' => array( 'fixture-probe-unregistered' ),
	) );
	// Only handles core registers: no finding.
	register_block_type( 'fixture-probe/clean', array(
		'editor_script_handles' => array( 'wp-blocks' ),
		'editor_style_handles'  => array( 'wp-edit-blocks' ),
		'script_handles'        => array( 'wp-i18n' ),
	) );
} );
EOF
  cat > "$d/fixture-fallback/fixture-fallback.php" <<'EOF'
<?php
/**
 * Plugin Name: Fixture Fallback
 * Version: 1.0.0
 */
add_action( 'init', function () {
	if ( ! wp_script_is( 'react-jsx-runtime', 'registered' ) ) {
		wp_register_script( 'react-jsx-runtime', plugins_url( 'react-jsx-runtime.js', __FILE__ ), array( 'react' ), '18.3.1', true );
	}
}, 1 );
EOF
  printf '/* fixture */\n' > "$d/fixture-fallback/react-jsx-runtime.js"
}

# real_site <tag> <image>: WordPress from <image> with the fixtures; sets cli
# to a running wp-cli container that shares its files. Returns 1 when the
# site did not come up.
real_site() {
  local tag="$1" image="$2" wpc="$real_net-wp-$1" i ok=""
  cli="$real_net-cli-$1"
  local env=(-e "WORDPRESS_DB_HOST=$real_net-db" -e WORDPRESS_DB_USER=wp -e "WORDPRESS_DB_PASSWORD=$db_pw"
    -e WORDPRESS_DB_NAME=wp -e "WORDPRESS_TABLE_PREFIX=t${tag}_")
  real_containers+=("$wpc" "$cli")
  docker run -d --name "$wpc" --network "$real_net" "${env[@]}" "$image" >/dev/null || return 1
  docker run -d --name "$cli" --network "$real_net" --volumes-from "$wpc" "${env[@]}" "$CLI_IMAGE" tail -f /dev/null >/dev/null || return 1
  # The files are copied and the database starts in the background: retried.
  for ((i = 0; i < 120; i++)); do
    if docker exec "$cli" wp --path=/var/www/html core install --url=http://localhost --title=Fixture \
         --admin_user=admin --admin_password="$db_pw" --admin_email=admin@example.com --skip-email >/dev/null 2>&1 \
       && docker exec "$cli" wp --path=/var/www/html core is-installed >/dev/null 2>&1; then
      ok=1; break
    fi
    sleep 1
  done
  [[ -n "$ok" ]] || return 1
  for p in fixture-block fixture-probe fixture-fallback; do
    docker cp "$tmp/plugins/$p" "$wpc:/var/www/html/wp-content/plugins/$p" >/dev/null || return 1
  done
  docker exec "$cli" wp --path=/var/www/html plugin activate fixture-block fixture-probe >/dev/null 2>&1 || return 1
  docker cp "$tmp/plugins/wp-cli.yml" "$wpc:/var/www/html/wp-cli.yml" >/dev/null || return 1
  docker cp "$tmp/plugins/evil.php" "$wpc:/var/www/html/evil.php" >/dev/null || return 1
}
real() { out="$("$BASH_BIN" "$SCRIPT" --container "$cli" "$@" 2>&1)"; rc=$?; }
# From / with no config, as the script runs wp: the wp-cli.yml is not read.
wp_real() { docker exec -w / -e WP_CLI_CONFIG_PATH=/dev/null "$cli" wp --path=/var/www/html "$@" >/dev/null 2>&1; }

if [[ -n "$real_skip" ]]; then
  note "SKIP: $real_skip: the real WordPress cases did not run (the stand-in cases did). To run them, docker pull each of: $OLD_IMAGE $NEW_IMAGE $DB_IMAGE $CLI_IMAGE"
else
  make_fixtures
  real_net="shwpdeps-$$-$RANDOM"
  db_pw="$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
  docker network create "$real_net" >/dev/null || error "real: docker network create failed"
  real_containers+=("$real_net-db")
  docker run -d --name "$real_net-db" --network "$real_net" -e MARIADB_RANDOM_ROOT_PASSWORD=1 \
    -e MARIADB_DATABASE=wp -e MARIADB_USER=wp -e "MARIADB_PASSWORD=$db_pw" "$DB_IMAGE" >/dev/null \
    || error "real: the database container did not start"

  # ------------------------------------------------------------ the floor
  if real_site old "$OLD_IMAGE"; then
    real --plugin fixture-block
    expect 1 "^ERROR \\[block\\.asset-deps\\] block fixture/jsx: editorScript handle 'fixture-jsx-editor-script' depends on 'react-jsx-runtime', which is not registered on WordPress 6\\.5\\.[0-9]+; core registers it" "real 6.5: the fixture block fails, naming block, handle and dependency"
    expect 1 'WordPress 6\.5\.[0-9]+: 1 block type\(s\) registered by fixture-block: fixture/jsx$' "real 6.5: only the plugin's block is checked"
    if [[ "$(grep -c '^ERROR ' <<<"$out")" == 1 ]]; then note "ok: real 6.5: one finding, none on core blocks or the other plugin"; else error "real 6.5: want one ERROR line:"$'\n'"$out"; fi
    lacks 'EVIL_RAN' "real 6.5: the wp-cli.yml in the container's working directory is not read"
    # Proof the probe works: wp from that directory does run evil.php.
    if [[ "$(docker exec "$cli" wp core version 2>&1)" == *EVIL_RAN* ]]; then
      note "ok: probe check: wp from the working directory runs evil.php"
    else
      error "probe check: evil.php did not run even from the working directory"
    fi
    # --wp: a command around docker exec, as a compose wrapper would be.
    printf '#!/usr/bin/env bash\nexec docker exec -i "%s" wp "$@"\n' "$cli" > "$tmp/wp-wrapper"
    chmod +x "$tmp/wp-wrapper"
    out="$("$BASH_BIN" "$SCRIPT" --plugin fixture-block --wp "$tmp/wp-wrapper" --path /var/www/html 2>&1)"; rc=$?
    expect 1 "^ERROR \\[block\\.asset-deps\\] block fixture/jsx: editorScript handle 'fixture-jsx-editor-script' depends on 'react-jsx-runtime'" "real 6.5: --wp with a wrapper command"
    real --plugin fixture-block --container-user 33:33 --rule-level block.asset-deps=warn
    expect 0 "^WARN \\[block\\.asset-deps\\] block fixture/jsx: editorScript handle 'fixture-jsx-editor-script' depends on 'react-jsx-runtime'" "real 6.5: --container-user, warn"
    # The remedy the stacks guide gives: a fallback handle registered on init.
    wp_real plugin activate fixture-fallback || error "real 6.5: could not activate fixture-fallback"
    real --plugin fixture-block
    expect 0 'block\.asset-deps +error +pass' "real 6.5: passes with a fallback react-jsx-runtime handle"
    wp_real plugin deactivate fixture-fallback
    # The other shapes: a chain with a cycle, a style dependency, a missing handle.
    real --plugin fixture-probe
    expect 1 "block fixture-probe/chain: editorScript handle 'fixture-probe-top' depends on 'fixture-probe-nowhere', which is not registered on WordPress 6\\.5\\.[0-9]+ \\(through fixture-probe-top > fixture-probe-mid > fixture-probe-leaf\\)\$" "real 6.5: a dependency three handles down, through a cycle"
    expect 1 "block fixture-probe/chain: style handle 'fixture-probe-style' depends on 'fixture-probe-nostyle'" "real 6.5: a style dependency"
    expect 1 "block fixture-probe/nohandle: viewScript handle 'fixture-probe-unregistered' is not registered on WordPress" "real 6.5: a handle nothing registered"
    expect 1 '3 block type\(s\) registered by fixture-probe: fixture-probe/chain, fixture-probe/clean, fixture-probe/nohandle$' "real 6.5: the probe's three blocks"
    if [[ "$(grep -c '^ERROR ' <<<"$out")" == 3 ]]; then note "ok: real 6.5: no finding for handles core registers"; else error "real 6.5: want three ERROR lines:"$'\n'"$out"; fi
    wp_real plugin deactivate fixture-block
    real --plugin fixture-block
    expect 3 'plugin fixture-block is not active' "real 6.5: an inactive plugin is exit 3"
    real --plugin no-such-plugin --allow-no-blocks
    expect 3 'plugin no-such-plugin is not active' "real 6.5: an unknown plugin is exit 3"
  else
    error "real: WordPress from $OLD_IMAGE did not come up"
  fi

  # ---------------------------------------------------------- 6.6 or later
  if real_site new "$NEW_IMAGE"; then
    real --plugin fixture-block
    expect 0 'WordPress 6\.[6-9][0-9.]*: 1 block type\(s\) registered by fixture-block: fixture/jsx$' "real 6.6: the fixture block is found"
    expect 0 'block\.asset-deps +error +pass' "real 6.6: the fixture block passes"
    lacks 'ERROR|WARN|EVIL_RAN' "real 6.6: nothing reported"
    real --plugin fixture-probe
    if [[ "$rc" -eq 1 && "$(grep -c '^ERROR ' <<<"$out")" == 3 ]]; then note "ok: real 6.6: the probe's three findings"; else error "real 6.6: want exit 1 and three ERROR lines, got exit $rc:"$'\n'"$out"; fi
  else
    error "real: WordPress from $NEW_IMAGE did not come up"
  fi
fi

if [[ $failures -gt 0 ]]; then
  echo "[ci_wp_block_asset_deps_test] $failures failure(s)" >&2
  exit 1
fi
echo "[ci_wp_block_asset_deps_test] all passed"
