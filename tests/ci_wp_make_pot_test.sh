#!/usr/bin/env bash
# SCRIPT: ci_wp_make_pot_test.sh
# DESCRIPTION: Tests scripts/ci_wp_make_pot.sh with wp and docker stand-ins, and with real wp-cli when one is at hand.
# USAGE: bash tests/ci_wp_make_pot_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_wp_make_pot_test.sh
# ----------------------------------------------------
#
# The stand-ins write the POT wp-cli 2.12 writes, dates, versions and the
# placeholder e-mail included. The fixture plugin is generated here, in a path
# with a space. The real wp-cli cases run when wp is on PATH or the default
# image is already pulled (no network in tests); otherwise they say so.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

SCRIPT="$ROOT_DIR/scripts/ci_wp_make_pot.sh"
failures=0
note()  { echo "[ci_wp_make_pot_test] $*"; }
# A failure prints the output under test, hostile lines included. Shown so
# that none runs as a workflow command in the log of the CI running this test.
error() {
  printf '%s\n' "[ci_wp_make_pot_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}

if [[ ! -f "$SCRIPT" ]]; then
  error "$SCRIPT is missing"
  exit 1
fi

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf -- "$tmp"; fi' EXIT

unset CI GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_OUTPUT GITHUB_WORKSPACE WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
cd "$tmp" || exit 1

# ------------------------------------------------------------- the plugin
plugin="$tmp/my dir/my-plugin"
mkdir -p "$plugin/src"
cat > "$plugin/my-plugin.php" <<'EOF'
<?php
/**
 * Plugin Name: My Plugin
 * Version: 1.0.0
 * Author: Jane Doe
 * Text Domain: my-plugin
 */
__( 'Hello world', 'my-plugin' );
_n( 'One item', '%d items', 2, 'my-plugin' );
EOF
printf "import { __ } from '@wordpress/i18n';\n__( 'JS string', 'my-plugin' );\n" > "$plugin/src/index.js"

# ---------------------------------------------------------- the stand-ins
# What wp-cli writes; STUB_STRINGS sets how many extra msgids, STUB_YEAR the
# year, STUB_FAIL makes it fail.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/fake-make-pot" <<'EOF'
#!/usr/bin/env bash
out="${@: -1}"
printf '%s\n' "$@" > "${STUB_ARGS:-/dev/null}"
printf 'cwd=%s\nconfig=%s\n' "$PWD" "${WP_CLI_CONFIG_PATH:-}" > "${STUB_ARGS:-/dev/null}.env"
[[ -z "${STUB_FAIL:-}" ]] || { echo "Error: stub failure" >&2; exit 1; }
[[ -z "${STUB_INJECT:-}" ]] || printf 'Warning: in x.php\n::error::pwned\rok\r::add-mask::y\n' >&2
[[ -z "${STUB_NONL:-}" ]] || printf '##[error]x\n  ::add-mask::indented\n::notice::no final newline' >&2
[[ -z "${STUB_EMPTY:-}" ]] || exit 0
y="${STUB_YEAR:-2026}"
{
  printf '# Copyright (C) %s Jane Doe <jane@example.com>\n' "$y"
  echo '# This file is distributed under the same license as the My Plugin plugin.'
  echo 'msgid ""'
  echo 'msgstr ""'
  echo '"Project-Id-Version: My Plugin 1.0.0\n"'
  echo '"Report-Msgid-Bugs-To: https://example.com/issues\n"'
  echo '"Last-Translator: FULL NAME <EMAIL@ADDRESS>\n"'
  echo '"Language-Team: LANGUAGE <team@example.com>\n"'
  echo '"MIME-Version: 1.0\n"'
  echo '"Content-Type: text/plain; charset=UTF-8\n"'
  echo '"Content-Transfer-Encoding: 8bit\n"'
  printf '"POT-Creation-Date: %s-11-20T10:00:00+00:00\\n"\n' "$y"
  echo '"PO-Revision-Date: YEAR-MO-DA HO:MI+ZONE\n"'
  echo '"X-Generator: WP-CLI 2.12.0\n"'
  echo '"X-Domain: my-plugin\n"'
  echo
  echo 'msgid "Hello world"'
  echo 'msgstr ""'
  echo
  echo 'msgid "One item"'
  echo 'msgid_plural "%d items"'
  echo 'msgstr[0] ""'
  echo 'msgstr[1] ""'
  echo
  echo 'msgid "Write to help@example.com"'
  echo 'msgstr ""'
  i=0
  while [[ $i -lt ${STUB_STRINGS:-10} ]]; do
    i=$((i + 1)); printf '\nmsgid "String %s"\nmsgstr ""\n' "$i"
  done
} > "$out"
EOF
chmod +x "$tmp/bin/fake-make-pot"
mkdir -p "$tmp/wpbin" "$tmp/dockerbin"
printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$tmp/bin/fake-make-pot" > "$tmp/wpbin/wp"
# docker run ... --mount type=bind,"source=<dir>",target=/out ... wp ... /out/new.pot:
# the last argument is mapped back to the host directory mounted at /out.
cat > "$tmp/dockerbin/docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$tmp/docker.args"
outdir=""
for a in "\$@"; do
  case "\$a" in *target=/out) outdir="\${a#*\\"source=}"; outdir="\${outdir%%\\",target=/out}" ;; esac
done
last="\${@: -1}"
exec "$tmp/bin/fake-make-pot" "\${@:1:\$#-1}" "\$outdir/\${last#/out/}"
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

ARGS=(--slug my-plugin --name "My Plugin" --bugs-url https://example.com/issues --dir "$plugin")
POT="$plugin/languages/my-plugin.pot"
run()    { out="$(PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "$@" 2>&1)"; rc=$?; }
run_on() { local p="$1"; shift; out="$(PATH="$p" "$BASH_BIN" "$SCRIPT" "$@" 2>&1)"; rc=$?; }

expect() {       # <rc> <grep -E pattern> <label>
  if [[ "$rc" -eq "$1" ]] && grep -Eq -- "$2" <<<"$out"; then
    note "ok: $3"
  else
    error "$3: want exit $1 and /$2/, got exit $rc:"$'\n'"$out"
  fi
}
file_has()   { if grep -Eq -- "$2" < "$1"; then note "ok: $3"; else error "$3: /$2/ not in $1:"$'\n'"$(< "$1")"; fi; }
file_lacks() { if grep -Eq -- "$2" < "$1"; then error "$3: /$2/ in $1:"$'\n'"$(< "$1")"; else note "ok: $3"; fi; }

# ---------------------------------------------------------------------------
# 1. Headers are normalized; the body is kept.
# ---------------------------------------------------------------------------
export STUB_ARGS="$tmp/wp.args"
run "${ARGS[@]}"
expect 0 'POT updated: .*my-plugin.pot \(13 strings\)' "wp stand-in: POT written"
expect 0 'pot.headers +error +pass' "pot.headers passes"
file_has   "$POT" '^# Copyright \(C\) Jane Doe$' "copyright line without year or e-mail"
file_has   "$POT" '^"Project-Id-Version: My Plugin\\n"$' "Project-Id-Version is the name, no version"
file_has   "$POT" '^"Report-Msgid-Bugs-To: https://example.com/issues\\n"$' "Report-Msgid-Bugs-To"
file_has   "$POT" '^"Last-Translator: FULL NAME\\n"$' "Last-Translator placeholder"
file_has   "$POT" '^"Language-Team: LANGUAGE\\n"$' "Language-Team placeholder"
file_has   "$POT" '^"X-Generator: WP-CLI\\n"$' "X-Generator without version"
file_lacks "$POT" 'POT-Creation-Date|PO-Revision-Date' "no creation or revision date"
file_lacks "$POT" '(19|20)[0-9][0-9]' "no year anywhere"
file_has   "$POT" '^msgid "Write to help@example.com"$' "a msgid with an address is kept"
file_has   "$POT" '^msgid_plural "%d items"$' "plural kept"
file_has   "$tmp/wp.args" '^--no-location$' "make-pot runs with --no-location"
file_has   "$tmp/wp.args" '^--slug=my-plugin$' "make-pot gets --slug"
# Called from inside the plugin, as a CI checkout does: wp must still not run there.
out="$(cd "$plugin" && PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)" || error "run from the plugin directory failed: $out"
file_lacks "$tmp/wp.args.env" "^cwd=$plugin\$" "wp does not run from the plugin directory (its wp-cli.yml)"
cfg="$(sed -n 's/^config=//p' "$tmp/wp.args.env")"
if [[ -n "$cfg" && ! -s "$cfg" ]] || [[ -n "$cfg" && "$cfg" == "$tmp/"* ]]; then note "ok: WP_CLI_CONFIG_PATH is set (empty file)"; else error "WP_CLI_CONFIG_PATH not set to an empty file: '$cfg'"; fi
file_has   "$tmp/wp.args" "^$plugin\$" "make-pot gets the directory with a space as one argument"

# ---------------------------------------------------------------------------
# 2. Idempotent: an unchanged tree, a new year, the file is not touched.
# ---------------------------------------------------------------------------
cp "$POT" "$tmp/first.pot"
touch -t 200001010000 "$POT"
STUB_YEAR=2031 run "${ARGS[@]}"
expect 0 'POT unchanged' "second run, another year: unchanged"
if [[ -z "$(find "$POT" -newer "$tmp/first.pot")" ]] && cmp -s "$POT" "$tmp/first.pot"; then
  note "ok: unchanged POT not rewritten"
else
  error "unchanged POT was rewritten"
fi
# A CRLF checkout of the same POT is not rewritten either.
sed 's/$/\r/' "$tmp/first.pot" > "$POT"
cp "$POT" "$tmp/crlf.pot"
run "${ARGS[@]}"
expect 0 'POT unchanged' "CRLF checkout of the same POT: unchanged"
if cmp -s "$POT" "$tmp/crlf.pot"; then note "ok: CRLF POT not rewritten"; else error "CRLF POT was rewritten"; fi
cp "$tmp/first.pot" "$POT"
GITHUB_OUTPUT="$tmp/gh.out" run "${ARGS[@]}"
file_has "$tmp/gh.out" '^changed=false$' "GITHUB_OUTPUT changed=false"
file_has "$tmp/gh.out" '^strings=13$' "GITHUB_OUTPUT strings=13"
rm -f -- "$tmp/gh.out"
STUB_STRINGS=11 GITHUB_OUTPUT="$tmp/gh.out" run "${ARGS[@]}"
expect 0 'POT updated: .*\(14 strings\)' "a new string: updated"
file_has "$tmp/gh.out" '^changed=true$' "GITHUB_OUTPUT changed=true"

# ---------------------------------------------------------------------------
# 3. pot.min-strings.
# ---------------------------------------------------------------------------
cp "$POT" "$tmp/before.pot"
STUB_STRINGS=0 run "${ARGS[@]}"
expect 1 'ERROR \[pot.min-strings\] .*3 strings, fewer than --min-strings 10' "short POT fails at error"
expect 1 'POT NOT replaced' "short POT not written"
cmp -s "$POT" "$tmp/before.pot" && note "ok: committed POT kept" || error "short POT replaced the committed one"
STUB_STRINGS=0 run "${ARGS[@]}" --rule-level pot.min-strings=warn
expect 0 'WARN \[pot.min-strings\]' "short POT warns at warn"
expect 0 'POT updated: .*\(3 strings\)' "short POT written at warn"
STUB_STRINGS=11 run "${ARGS[@]}" --min-strings 0
expect 0 'pot.min-strings +error +not run' "--min-strings 0 skips the rule"
STUB_STRINGS=0 run "${ARGS[@]}" --min-strings 010
expect 1 'fewer than --min-strings 10' "--min-strings 010 is ten"

# ---------------------------------------------------------------------------
# 4. pot.headers: a value that survives normalizing.
# ---------------------------------------------------------------------------
cp "$POT" "$tmp/before.pot"
run --slug my-plugin --name "Me me@example.com" --bugs-url https://example.com/issues --dir "$plugin"
expect 1 'ERROR \[pot.headers\] .*an e-mail address' "e-mail in --name fails pot.headers"
cmp -s "$POT" "$tmp/before.pot" && note "ok: POT kept on pot.headers error" || error "POT replaced on pot.headers error"
run --slug my-plugin --name "Release 2026-11-20" --bugs-url https://example.com/issues --dir "$plugin"
expect 1 'ERROR \[pot.headers\] .*a date' "date in --name fails pot.headers"
run --slug my-plugin --name "Me me@example.com" --bugs-url https://example.com/issues --dir "$plugin" --level warn
expect 0 'WARN \[pot.headers\]' "pot.headers at warn does not block"

# ---------------------------------------------------------------------------
# 5. Runners and missing tools.
# ---------------------------------------------------------------------------
run_on "$BASE_PATH" "${ARGS[@]}"
expect 3 'neither wp nor docker is installed.*POT NOT generated' "no wp, no docker: exit 3"
run_on "$BASE_PATH" "${ARGS[@]}" --runner wp
expect 3 'wp is not installed.*POT NOT generated' "--runner wp without wp: exit 3"
run_on "$tmp/wpbin:$BASE_PATH" "${ARGS[@]}" --runner docker
expect 3 'docker is not installed.*POT NOT generated' "--runner docker without docker: exit 3"
STUB_FAIL=1 run "${ARGS[@]}" --level off
expect 3 'stub failure.*|wp i18n make-pot failed \(exit 1\)' "make-pot failure: exit 3 at level off"
STUB_EMPTY=1 run "${ARGS[@]}"
expect 3 'wrote no POT' "make-pot writes nothing: exit 3"

rm -rf -- "$plugin/languages"
run_on "$tmp/dockerbin:$BASE_PATH" "${ARGS[@]}" --image example/wp-cli:1
expect 0 'in example/wp-cli:1' "docker stand-in: used when wp is missing"
file_has "$POT" '^"X-Generator: WP-CLI\\n"$' "docker stand-in: POT written"
file_has "$tmp/docker.args" "^type=bind,\"source=$plugin\",target=/src,readonly\$" "docker: source mounted read-only, path quoted"
file_has "$tmp/docker.args" '^--user$' "docker: runs as the host user"
if [[ "$(awk 'p { print; exit } $0 == "-w" { p = 1 }' "$tmp/docker.args")" == /out ]]; then note "ok: docker: work dir is /out, not the plugin"; else error "docker: work dir is not /out"; fi
file_has "$tmp/docker.args" '^WP_CLI_CONFIG_PATH=' "docker: empty global config"
run_on "$tmp/dockerbin:$tmp/wpbin:$BASE_PATH" "${ARGS[@]}" --runner docker
expect 0 "in wordpress:cli-" "--runner docker with the default image"

# ---------------------------------------------------------------------------
# 6. Arguments.
# ---------------------------------------------------------------------------
run --name x --bugs-url https://example.com
expect 2 '--slug is required' "no --slug"
run --slug "My Plugin" --name x --bugs-url https://example.com
expect 2 'bad --slug' "bad slug"
run --slug a --name x --bugs-url mailto:me@example.com
expect 2 'bad --bugs-url' "mailto bugs url"
run --slug a --name 'x"y' --bugs-url https://example.com
expect 2 'bad --name' "quote in --name"
run --slug a --name x --bugs-url https://example.com --dir "$tmp/nope"
expect 2 '--dir not found' "missing --dir"
run "${ARGS[@]}" --min-strings ten
expect 2 'not a whole number' "bad --min-strings"
run "${ARGS[@]}" --runner podman
expect 2 'bad --runner' "bad --runner"
run "${ARGS[@]}" --image --privileged
expect 2 "--image needs a value, and '--privileged' starts with '-'" "an option as --image"
run "${ARGS[@]}" --image 'wordpress --privileged'
expect 2 'bad --image' "an option inside --image"
run "${ARGS[@]}" --pot "$tmp/x.txt"
expect 2 'must end in .pot' "--pot without .pot"
run "${ARGS[@]}" --pot "$plugin/../../x.pot"
expect 2 'no . or .. parts' "--pot with .."
mkdir -p "$tmp/elsewhere" "$tmp/linked"
cp -R "$plugin/." "$tmp/linked/"
rm -rf -- "$tmp/linked/languages"; ln -s "$tmp/elsewhere" "$tmp/linked/languages"
run --slug my-plugin --name "My Plugin" --bugs-url https://example.com/issues --dir "$tmp/linked"
expect 2 'refusing --pot outside' "languages/ symlink in the plugin refused"
run --slug my-plugin --name "My Plugin" --bugs-url https://example.com/issues --dir "$tmp/linked" --pot "$tmp/linked/languages/x/y.pot"
expect 2 'refusing --pot outside' "symlink two levels above the POT refused"
[[ ! -e "$tmp/elsewhere/x" ]] && note "ok: no directory made through the symlink" || error "directory made through a symlink"
run "${ARGS[@]}" --pot "$tmp/out-of-tree.pot"
expect 2 'refusing --pot outside' "--pot outside --dir refused"
[[ ! -e "$tmp/elsewhere/my-plugin.pot" ]] && note "ok: nothing written through the symlink" || error "POT written through a symlink"
run "${ARGS[@]}" --level loud
expect 2 'invalid level' "bad --level"
run "${ARGS[@]}" --bogus
expect 2 'unknown option: --bogus' "unknown option"
run --help
expect 0 'Usage: scripts/ci_wp_make_pot.sh' "--help"

# ---------------------------------------------------------------------------
# 7. GitHub Actions annotations.
# ---------------------------------------------------------------------------
STUB_STRINGS=0 GITHUB_ACTIONS=true run "${ARGS[@]}"
expect 1 '::error file=.*title=pot.min-strings::' "CI: ::error annotation"
out="$(cd "$tmp/my dir" && STUB_STRINGS=0 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)"; rc=$?
expect 1 '::error file=my-plugin/languages/my-plugin.pot,' "CI: annotation path relative to the workspace"
# The step runs in another directory than the checkout (working-directory:).
out="$(cd "$tmp" && STUB_STRINGS=0 GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/my dir" PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)"; rc=$?
expect 1 '^::error file=my-plugin/languages/my-plugin.pot,title=pot.min-strings::' "CI: path from GITHUB_WORKSPACE, not from the current directory"
out="$(cd "$plugin" && STUB_STRINGS=0 GITHUB_ACTIONS=true GITHUB_WORKSPACE="$plugin" PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1)"; rc=$?
expect 1 '^::error file=languages/my-plugin.pot,title=pot.min-strings::' "CI: plugin at the repository root: the path in the plugin"
STUB_STRINGS=0 GITHUB_ACTIONS=true run "${ARGS[@]}" --repo-root "$tmp"
expect 1 '^::error file=my dir/my-plugin/languages/my-plugin.pot,title=pot.min-strings::' "CI: --repo-root names the root"
# --dir through a symlink, --pot through the real name: the path as typed.
ln -s "$plugin" "$tmp/my dir/plugin-link"
out="$(cd "$tmp/my dir" && STUB_STRINGS=0 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" --slug my-plugin --name "My Plugin" \
  --bugs-url https://example.com/issues --dir plugin-link --pot my-plugin/languages/my-plugin.pot 2>&1)"; rc=$?
expect 1 '^::error file=my-plugin/languages/my-plugin.pot,title=pot.min-strings::' "CI: --pot outside the name of --dir: the path from the current directory"
rm -f -- "$tmp/my dir/plugin-link"
STUB_STRINGS=0 run "${ARGS[@]}" --repo-root "$tmp/wpbin"
expect 2 '--repo-root .* does not hold ' "a --repo-root without the plugin is exit 2"
run "${ARGS[@]}" --help
expect 2 '--help is read only as the first argument' "--help after other options is exit 2"
run --slug my-plugin --name "My Plugin" --bugs-url https://example.com/issues --dir --help
expect 2 "--dir needs a value, and '--help' starts with '-'" "--dir --help is exit 2, not help"
run --slug my-plugin --name --help --bugs-url https://example.com/issues
expect 2 "--name needs a value, and '--help' starts with '-'" "--name --help is exit 2: no POT named --help"

# wp-cli output holds plugin-controlled text: no line of it may start a
# workflow command, CR included.
errs="$(STUB_INJECT=1 GITHUB_ACTIONS=true PATH="$tmp/wpbin:$BASE_PATH" "$BASH_BIN" "$SCRIPT" "${ARGS[@]}" 2>&1 >/dev/null | tr '\r' '\n')"
tok="$(sed -n 's/^::stop-commands::\(.*\)$/\1/p' <<<"$errs")"
if [[ -n "$tok" ]] && grep -Fxq "::$tok::" <<<"$errs"; then note "ok: CI: wp-cli output wrapped in stop-commands"; else error "CI: no stop-commands wrapper:"$'\n'"$errs"; fi
rest="$(grep -Ev '^::(stop-commands::|'"$tok"'::$)' <<<"$errs")"
if grep -Eq '^ *::' <<<"$rest"; then
  error "CI: a wp-cli line starts a workflow command:"$'\n'"$errs"
else
  note "ok: CI: ::error::pwned reaches stderr only with a prefix"
fi
grep -Fq 'make-pot: ::error::pwned' <<<"$errs" && note "ok: wp-cli line shown with its prefix" || error "prefixed line missing:"$'\n'"$errs"

# commands: what a runner would run from $out, except the pot.* annotations
# (see tests/fixtures/workflow_commands.awk). "BLOCKS: <n>" alone means none.
commands() {
  tr '\r' '\n' <<<"$out" | awk -v ours='^::(error|warning) (file=[^:]*,)?title=pot[.][a-z-]+::' \
    -f "$ROOT_DIR/tests/fixtures/workflow_commands.awk"
}
expect_commands() {   # <expected> <label>
  local got; got="$(commands)"
  if [[ "$got" == "$1" ]]; then note "ok: $2"; else error "$2: want [$1], got [$got] from:"$'\n'"$out"; fi
}
# Every shape of command, a CR-split line, and a log without a final newline:
# the resume token must still be a line of its own, or commands stay off for
# the rest of the job.
STUB_INJECT=1 STUB_NONL=1 GITHUB_ACTIONS=true run "${ARGS[@]}"
expect 0 '^make-pot: ::notice::no final newline$' "CI: a log without a final newline: the last line ends there"
expect_commands "BLOCKS: 1" "CI: a log without a final newline: one closed stop-commands block, no command outside it"
expect 0 '^POT (updated|unchanged): ' "CI: the line after the log starts its own line"
STUB_INJECT=1 STUB_NONL=1 run "${ARGS[@]}"
expect 0 '^make-pot: ##\?error\]x$' "no GITHUB_ACTIONS: ##[ in the log is broken"
expect_commands "BLOCKS: 0" "no GITHUB_ACTIONS: no line of the log is a command"
STUB_INJECT=1 STUB_NONL=1 STUB_STRINGS=0 GITHUB_ACTIONS=true run "${ARGS[@]}"
expect 1 '^::error file=.*title=pot.min-strings::' "CI: an annotation after the log still runs"
expect_commands "BLOCKS: 1" "CI: a failed rule after a hostile log: no command but the annotation"
# A path in a message.
mkdir -p "$tmp/##[error]d"; cp -R "$plugin" "$tmp/##[error]d/my-plugin"
run --slug my-plugin --name "My Plugin" --bugs-url https://example.com/issues --dir "$tmp/##[error]d/my-plugin"
expect 0 'POT (updated|unchanged): .*/##\?error\]d/my-plugin/languages/my-plugin.pot' "a path in a message: ##[ is broken"
expect_commands "BLOCKS: 0" "a path in a message: no line is a command"
if [[ -s "$tmp/##[error]d/my-plugin/languages/my-plugin.pot" ]]; then note "ok: the POT is written to the real path"; else error "POT missing under a path with ##["; fi

# ---------------------------------------------------------------------------
# 8. Real wp-cli (host wp, or the default image when already pulled).
# ---------------------------------------------------------------------------
unset STUB_ARGS
# shellcheck source=/dev/null
source "$ROOT_DIR/lib/ci_defaults.sh"
real=""
if command -v wp >/dev/null 2>&1; then real=wp
elif command -v docker >/dev/null 2>&1 && docker image inspect "$CI_DEFAULT_WP_CLI_IMAGE" >/dev/null 2>&1; then real=docker
fi
if [[ -n "$real" ]]; then
  rm -rf -- "$plugin/languages"
  # A wp-cli.yml in the plugin must not run its require: file.
  printf 'require:\n  - evil.php\n' > "$plugin/wp-cli.yml"
  printf '<?php echo "EVIL_RAN\\n"; @touch("/out/evil-marker"); @touch(getenv("EVIL_MARKER"));\n' > "$plugin/evil.php"
  out="$(cd "$plugin" && EVIL_MARKER="$tmp/evil-marker" "$SCRIPT" "${ARGS[@]}" --runner "$real" --min-strings 3 2>&1)"; rc=$?
  expect 0 'POT updated' "real wp-cli ($real): POT written"
  if [[ "$out" == *EVIL_RAN* ]] || [[ -e "$tmp/evil-marker" ]]; then error "wp-cli.yml require: ran:"$'\n'"$out"; else note "ok: real wp-cli: plugin wp-cli.yml not read"; fi
  # Proof the probe works: wp in the plugin directory does run it.
  probe=""
  [[ "$real" != docker ]] || probe="$(docker run --rm --network none --mount "type=bind,\"source=$plugin\",target=/src,readonly" -w /src "$CI_DEFAULT_WP_CLI_IMAGE" wp help 2>&1)"
  if [[ "$probe" == *EVIL_RAN* ]]; then
    note "ok: probe check: wp from the plugin directory runs evil.php"
  elif [[ "$real" == docker ]]; then error "probe check: evil.php did not run even from the plugin directory"; fi
  for m in 'My Plugin' 'Hello world' 'One item' 'JS string'; do
    file_has "$POT" "^msgid \"$m\"\$" "real wp-cli: msgid $m"
  done
  file_lacks "$POT" '@|(19|20)[0-9][0-9]|POT-Creation-Date|^#:' "real wp-cli: no e-mail, date or location"
  out="$("$SCRIPT" "${ARGS[@]}" --runner "$real" --min-strings 3 2>&1)"; rc=$?
  expect 0 'POT unchanged' "real wp-cli: second run unchanged"
else
  note "SKIP: no wp on PATH and $CI_DEFAULT_WP_CLI_IMAGE not pulled: the real wp-cli cases did not run (the stand-in cases did)"
fi

if [[ $failures -gt 0 ]]; then
  echo "[ci_wp_make_pot_test] $failures failure(s)" >&2
  exit 1
fi
echo "[ci_wp_make_pot_test] all passed"
