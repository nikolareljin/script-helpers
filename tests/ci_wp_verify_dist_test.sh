#!/usr/bin/env bash
# SCRIPT: ci_wp_verify_dist_test.sh
# DESCRIPTION: Tests every rule of scripts/ci_wp_verify_dist.sh against the clean fixture and broken copies of it.
# USAGE: bash tests/ci_wp_verify_dist_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_wp_verify_dist_test.sh
# ----------------------------------------------------
#
# tests/fixtures/wp-plugin-clean must pass. Each failing case is a copy of it
# with one thing broken, made here: dotfiles, symlinks and secret-like values
# are not committed, so the repository's own gates never see them. The
# secret-like value is assembled at run time for the same reason.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

SCRIPT="$ROOT_DIR/scripts/ci_wp_verify_dist.sh"
CLEAN="$ROOT_DIR/tests/fixtures/wp-plugin-clean"
failures=0
note()  { echo "[ci_wp_verify_dist_test] $*"; }
# A failure prints the output under test, hostile lines included. Shown so
# that none runs as a workflow command in the log of the CI running this test.
error() {
  printf '%s\n' "[ci_wp_verify_dist_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}

if [[ ! -f "$SCRIPT" ]]; then
  error "$SCRIPT is missing"
  exit 1
fi

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf "$tmp"; fi' EXIT

# The checks must not depend on the CI that runs this test, nor on a
# .wp-guards.yml in this repository.
unset CI GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_WORKSPACE WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
cd "$tmp" || exit 1

# A gitleaks stand-in: a finding for each file holding the marker, reported
# the way gitleaks writes its JSON report.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gitleaks" <<'EOF'
#!/usr/bin/env bash
src=""; rep=""
for a in "$@"; do [[ "$a" == --help ]] && { echo "  --max-archive-depth int"; exit 0; }; done
while [[ $# -gt 0 ]]; do
  case "$1" in
    dir|--source) src="${2:-}"; shift 2 ;;
    --report-path) rep="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$rep" && -d "$src" ]] || exit 0
hits="$(grep -rl STUB_SECRET_MARKER "$src")" || { echo '[]' > "$rep"; exit 0; }
{ echo '['
  while IFS= read -r f; do printf '{\n "RuleID": "stub-rule",\n "Secret": "REDACTED",\n "File": "%s"\n},\n' "$f"; done <<<"$hits"
  echo ']'; } > "$rep"
exit 1
EOF
chmod +x "$tmp/bin/gitleaks"
# An old gitleaks: no --max-archive-depth.
printf '#!/usr/bin/env bash\necho "  --redact"\nexit 0\n' > "$tmp/bin/old-gitleaks"
chmod +x "$tmp/bin/old-gitleaks"
export GITLEAKS_BIN="$tmp/bin/gitleaks"

copy_clean() {   # a copy of the clean fixture at <new dir>/wp-plugin-clean
  local c
  c="$(mktemp -d "$tmp/case.XXXXXX")" || return 1
  cp -R "$CLEAN" "$c/wp-plugin-clean"
  printf '%s' "$c/wp-plugin-clean"
}

make_zip() {     # <zip> <path>: zip a directory (as one top-level entry) or a file
  local z="$1" d="$2"
  if command -v zip >/dev/null 2>&1; then
    ( cd "$(dirname "$d")" && zip -qry "$z" "$(basename "$d")" )
  else
    python3 - "$z" "$d" <<'EOF'
import os, sys, zipfile
z, d = sys.argv[1], sys.argv[2]
base = os.path.dirname(d)
with zipfile.ZipFile(z, "w") as zf:
    if os.path.isfile(d):
        zf.write(d, os.path.basename(d))
    for root, dirs, files in os.walk(d):
        for n in files:
            p = os.path.join(root, n)
            zf.write(p, os.path.relpath(p, base))
EOF
  fi
}

# run <args...>: sets out and rc.
run() { out="$("$SCRIPT" "$@" 2>&1)"; rc=$?; }

expect() {       # <rc> <grep -E pattern> <label>
  if [[ "$rc" -eq "$1" ]] && grep -Eq -- "$2" <<<"$out"; then
    note "ok: $3"
  else
    error "$3: want exit $1 and /$2/, got exit $rc:"$'\n'"$out"
  fi
}

refute() {       # <grep -E pattern> <label>
  if grep -Eq -- "$1" <<<"$out"; then error "$2: unexpected /$1/ in:"$'\n'"$out"; else note "ok: $2"; fi
}

# ---------------------------------------------------------------------------
# 1. Clean payloads pass.
# ---------------------------------------------------------------------------
run --dir "$CLEAN" --min-pot-strings 1
expect 0 'dist.secrets +error +pass' "the clean fixture passes"
refute 'ERROR|WARN' "the clean fixture reports nothing"

d="$(copy_clean)"
printf x > "$d/assets/"$'a\nb.css'
run --dir "$d"
expect 1 'ERROR \[dist.forbidden\] assets/a\?b.css: control character' "dist.forbidden: a newline in a file name"
d="$(copy_clean)"; c="$(dirname "$d")"
make_zip "$c/wp-plugin-clean-1.2.3.zip" "$d"
run --zip "$c/wp-plugin-clean-1.2.3.zip"
expect 0 'slug: wp-plugin-clean' "a clean zip passes, slug from its top-level directory"
if [[ -f "$c/wp-plugin-clean-1.2.3.manifest.txt" ]] \
   && grep -qx 'includes/class-clean.php' "$c/wp-plugin-clean-1.2.3.manifest.txt"; then
  note "ok: the manifest is written next to the zip"
else
  error "no manifest next to the zip"
fi

# A real plugin as it ships: vendor/ allowed, a block plugin's build/,
# uppercase README.txt, a path with spaces, an empty directory, no
# .distignore, a one-number version.
d="$(copy_clean)"
mkdir -p "$d/vendor/acme/lib" "$d/assets/img/empty dir" "$d/assets/my fonts" "$d/build"
printf '<?php\n' > "$d/vendor/acme/lib/autoload.php"
printf 'x\n' > "$d/build/index.js"
sed 's/^ \* Version: .*/ * Version: 2/' "$CLEAN/wp-plugin-clean.php" > "$d/wp-plugin-clean.php"
sed 's/^Stable tag: .*/Stable tag: 2/' "$CLEAN/readme.txt" > "$d/readme.txt"
printf 'x\n' > "$d/assets/my fonts/font file.woff2"
mv "$d/readme.txt" "$d/README.txt"
run --dir "$d" --allow-entry vendor
expect 0 'dist.required +error +pass' "vendor/ allowed, README.txt, spaces and empty dirs pass"

# ---------------------------------------------------------------------------
# 2. One failing case per rule.
# ---------------------------------------------------------------------------
d="$(copy_clean)"
mkdir -p "$d/vendor" "$d/node_modules/x"; : > "$d/composer.lock"
run --dir "$d"
expect 1 'ERROR \[dist.forbidden\] vendor: ' "dist.forbidden: vendor/"
expect 1 'ERROR \[dist.forbidden\] composer.lock: ' "dist.forbidden: a lockfile"
mkdir -p "$d/Tests"
run --dir "$d"
expect 1 'ERROR \[dist.forbidden\] Tests: forbidden top-level entry \(tests\)' "dist.forbidden: case-insensitive"
rmdir "$d/Tests"
run --dir "$d" --extra-forbidden 'notes*' --allow-entry vendor --allow-entry node_modules --allow-entry composer.lock
expect 0 'dist.forbidden +error +pass' "dist.forbidden: --allow-entry removes defaults"
: > "$d/notes.md"
run --dir "$d" --extra-forbidden 'notes*' --allow-entry vendor --allow-entry node_modules --allow-entry composer.lock
expect 1 'ERROR \[dist.forbidden\] notes.md: forbidden top-level entry \(notes\*\)' "dist.forbidden: --extra-forbidden glob"

d="$(copy_clean)"
mkdir -p "$d/assets/css/.cache/deep"; : > "$d/assets/css/.cache/deep/a"; : > "$d/assets/.keep"
run --dir "$d"
expect 1 'ERROR \[dist.dotfiles\] assets/.keep: ' "dist.dotfiles: a nested dotfile"
expect 1 'ERROR \[dist.dotfiles\] assets/css/.cache: ' "dist.dotfiles: a nested dot-directory"
refute 'deep/a' "dist.dotfiles: a dot-directory is reported once"
run --dir "$d" --level warn
expect 0 'WARN \[dist.dotfiles\]' "--level warn reports without failing"
run --dir "$d" --rule-level dist.dotfiles=off
expect 0 'dist.dotfiles +off +off' "--rule-level off silences a rule"

d="$(copy_clean)"; c="$(dirname "$d")"
ln -s includes/class-clean.php "$d/link.php"
run --dir "$d"
expect 1 'ERROR \[dist.symlinks\] link.php: ' "dist.symlinks"
make_zip "$c/s.zip" "$d"
run --zip "$c/s.zip"
expect 1 'ERROR \[dist.symlinks\] link.php: ' "dist.symlinks: a symlink inside a zip"

d="$(copy_clean)"
: > "$d/debug.log"; : > "$d/includes/class-clean.php.orig"; : > "$d/assets/x.test.js"
run --dir "$d"
expect 1 'ERROR \[dist.strays\] debug.log: ' "dist.strays: *.log"
expect 1 'ERROR \[dist.strays\] includes/class-clean.php.orig: ' "dist.strays: nested *.orig"

d="$(copy_clean)"
rm "$d/readme.txt"
run --dir "$d" --required 'includes/missing file.php'
expect 1 'ERROR \[dist.required\] readme.txt missing' "dist.required: readme.txt"
expect 1 'ERROR \[dist.required\] includes/missing file.php: required file missing' "dist.required: --required path"
d="$(copy_clean)"
rm "$d/wp-plugin-clean.php"
run --dir "$d"
expect 1 'ERROR \[dist.required\] main plugin file missing' "dist.required: main file"

d="$(copy_clean)"
sed 's/^Stable tag: .*/Stable tag: 1.2.4/' "$CLEAN/readme.txt" > "$d/readme.txt"
run --dir "$d"
expect 1 'ERROR \[dist.version\] readme.txt: Stable tag: 1.2.4 does not match Version: 1.2.3' "dist.version: mismatch"
sed 's/^Stable tag: .*/Stable tag: trunk/' "$CLEAN/readme.txt" > "$d/readme.txt"
run --dir "$d"
expect 1 'Stable tag: trunk \(pass --allow-trunk' "dist.version: trunk refused by default"
run --dir "$d" --allow-trunk
expect 0 'dist.version +error +pass' "dist.version: --allow-trunk"

d="$(copy_clean)"
run --dir "$d" --min-pot-strings 2
expect 1 'ERROR \[dist.pot\] languages/wp-plugin-clean.pot: 1 strings, fewer than --min-pot-strings 2' "dist.pot: too few strings"
rm "$d/languages/wp-plugin-clean.pot"
run --dir "$d" --min-pot-strings 1
expect 1 'ERROR \[dist.pot\] languages/wp-plugin-clean.pot: translation template missing' "dist.pot: missing template"

d="$(copy_clean)"; c="$(dirname "$d")"
run --dir "$d" --manifest "$d/manifest.txt"
expect 1 'ERROR \[dist.manifest\] .*manifest path is inside the payload' "dist.manifest: a manifest inside the payload"
make_zip "$c/m.zip" "$d"
run --dir "$d" --zip "$c/m.zip" --manifest "$d/m2.txt"
expect 1 'ERROR \[dist.manifest\] .*m2.txt: manifest path is inside the payload' "dist.manifest: a manifest inside --dir when --zip is checked"
: > "$d/includes/extra.php"
run --dir "$d" --zip "$c/m.zip"
expect 1 'ERROR \[dist.manifest\] includes/extra.php: in --dir, not in the zip' "dist.manifest: --dir and --zip differ"

# ---------------------------------------------------------------------------
# 3. dist.size: a hard stop no level lowers.
# ---------------------------------------------------------------------------
d="$(copy_clean)"
dd if=/dev/zero of="$d/assets/blob.bin" bs=1024 count=3 2>/dev/null
run --dir "$d" --max-size-kb 2 --warn-size-kb 1
expect 1 'ERROR \[dist.size\] payload is [0-9]+ KB, above the hard limit of 2 KB' "dist.size: above the limit fails"
run --dir "$d" --max-size-kb 2 --warn-size-kb 1 --level off
expect 1 'No level setting lowers this limit' "dist.size: --level off does not lower the limit"
run --dir "$d" --max-size-kb 2 --warn-size-kb 1 --rule-level dist.size=off
expect 1 'level off ignored' "dist.size: --rule-level dist.size=off does not lower the limit"
run --dir "$d" --max-size-kb 2 --warn-size-kb 1 --rule-level dist.size=warn
expect 1 'FAIL: dist.size hard limit' "dist.size: --rule-level dist.size=warn does not lower the limit"
expect 1 'dist.size +warn +fail' "dist.size: the summary shows the failure at warn"
printf 'rules:\n  dist.size: off\n' > "$tmp/.wp-guards.yml"
run --dir "$d" --max-size-kb 2 --warn-size-kb 1
expect 1 'FAIL: dist.size hard limit' "dist.size: .wp-guards.yml off does not lower the limit"
rm -f "$tmp/.wp-guards.yml"
WP_GUARDS_LEVEL=off run --dir "$d" --max-size-kb 2 --warn-size-kb 1
expect 1 'FAIL: dist.size hard limit' "dist.size: WP_GUARDS_LEVEL=off does not lower the limit"
run --dir "$d" --max-size-kb 100 --warn-size-kb 1
expect 0 'WARN \[dist.size\] payload is [0-9]+ KB, above --warn-size-kb 1 KB' "dist.size: above the warning only warns"
run --dir "$d" --max-size-kb 30000
expect 2 'above 25600: pass --allow-oversize' "dist.size: above 25600 needs --allow-oversize"
run --dir "$d" --max-size-kb 30000 --allow-oversize
expect 0 'dist.size +error +pass' "dist.size: --allow-oversize"
run --dir "$d" --max-size-kb 010 --warn-size-kb 002
expect 0 'WARN \[dist.size\] .*above --warn-size-kb 2 KB \(limit 10 KB\)' "dist.size: leading zeros are decimal"
run --dir "$d" --max-size-kb 10 --warn-size-kb 20
expect 2 'is above --max-size-kb' "dist.size: a warning above the limit is refused"

# ---------------------------------------------------------------------------
# 4. dist.secrets: file and rule only, never the value; fail closed.
# ---------------------------------------------------------------------------
d="$(copy_clean)"; secrets_d="$d"
printf '<?php // STUB_SECRET_MARKER\n' > "$d/includes/leak file.php"
run --dir "$d"
expect 1 'ERROR \[dist.secrets\] includes/leak file.php: credential \(gitleaks rule stub-rule\)' "dist.secrets: a gitleaks finding names file and rule"
GITHUB_ACTIONS=true run --dir "$d"
expect 1 '::error title=dist.secrets::credentials or sensitive data found in the payload \(details are not printed in CI\)' "dist.secrets: CI output names no file"
refute 'leak file|stub-rule' "dist.secrets: CI output has no file or rule"
if [[ "$(grep -c 'title=dist.secrets' <<<"$out")" -eq 1 ]]; then note "ok: dist.secrets: one CI line, no count"; else error "dist.secrets: more than one CI line: $out"; fi
expect 1 'Leak-Lock' "dist.secrets: CI output points to the local scan"
GITLEAKS_BIN="$tmp/bin/not-there" run --dir "$CLEAN"
expect 1 'ERROR \[dist.secrets\] gitleaks is not available: credentials NOT checked' "dist.secrets: no gitleaks fails closed"
GITLEAKS_BIN="$tmp/bin/not-there" run --dir "$CLEAN" --rule-level dist.secrets=off
expect 0 'dist.secrets +off +off' "dist.secrets: off skips gitleaks"

d="$(copy_clean)"
{ printf '\211PNG\r\n\032\n\000\001\002'; printf 'STUB_SECRET_MARKER'; printf '\000\377\376'; } > "$d/assets/logo.png"
run --dir "$d"
expect 1 'ERROR \[dist.secrets\] assets/logo.png: credential \(gitleaks rule stub-rule\)' "dist.secrets: a binary file's strings are scanned"
if [[ "$(grep -c 'leak file.php' <<<"$(GITLEAKS_BIN="$GITLEAKS_BIN" bash "$SCRIPT" --dir "$secrets_d" 2>&1)")" -eq 1 ]]; then
  note "ok: dist.secrets: a hit in both scans is reported once"
else
  error "dist.secrets: a text file hit is not deduplicated"
fi
if [[ "$(id -u)" -ne 0 ]]; then
  d="$(copy_clean)"
  printf 'x\n' > "$d/assets/locked.css"; chmod 000 "$d/assets/locked.css"
  run --dir "$d" --rule-level dist.manifest=off
  chmod 644 "$d/assets/locked.css"
  expect 1 'ERROR \[dist.secrets\] assets/locked.css: could not extract strings: credentials NOT checked' "dist.secrets: a file that cannot be read fails closed"
else
  note "running as root: the unreadable-file case did not run"
fi
GITLEAKS_BIN="$tmp/bin/old-gitleaks" run --dir "$CLEAN"
expect 1 "no 'dir --max-archive-depth'.*credentials NOT checked" "dist.secrets: a gitleaks without archive scanning fails closed"

d="$(copy_clean)"
printf '<?php // built in %s\n' "/ho""me/alice/src/plugin" > "$d/includes/built.php"
run --dir "$d"
expect 1 'ERROR \[dist.secrets\] includes/built.php: sensitive data' "dist.secrets: a home path"
refute 'alice' "dist.secrets: the value is not printed"

# The real gitleaks, when this machine has it.
if command -v gitleaks >/dev/null 2>&1; then
  d="$(copy_clean)"
  key="AK""IA""QZ7RW4M2XK5TBN3L"
  printf '<?php\n$aws_access_key_id = "%s";\n' "$key" > "$d/includes/aws.php"
  GITLEAKS_BIN="$(command -v gitleaks)" run --dir "$d"
  expect 1 'ERROR \[dist.secrets\] includes/aws.php: credential \(gitleaks rule ' "dist.secrets: real gitleaks finds a key"
  refute "$key" "dist.secrets: the key is not printed"
  d="$(copy_clean)"; c="$(dirname "$d")"
  mkdir -p "$c/inner"
  printf '<?php\n$aws_access_key_id = "%s";\n' "$key" > "$c/inner/conf.php"
  make_zip "$c/lib.zip" "$c/inner"
  make_zip "$d/assets/bundle.zip" "$c/lib.zip"
  GITLEAKS_BIN="$(command -v gitleaks)" run --dir "$d"
  expect 1 'ERROR \[dist.secrets\] assets/bundle.zip!.*conf.php: credential \(gitleaks rule ' "dist.secrets: a key in a zip inside a zip"
  d="$(copy_clean)"
  { head -c 64 /dev/urandom; printf '\000aws_access_key_id = "%s"\000' "$key"; head -c 64 /dev/urandom; } > "$d/assets/data.bin"
  GITLEAKS_BIN="$(command -v gitleaks)" run --dir "$d"
  expect 1 "ERROR \\[dist.secrets\\] assets/data.bin: credential \\(gitleaks rule " "dist.secrets: real gitleaks, a key in a binary file"
  refute "$key" "dist.secrets: the key is not printed (binary)"
  d="$(copy_clean)"
  { printf '%%PDF-1.7\n%%\342\343\317\323\n'; head -c 64 /dev/urandom; printf '\naws_access_key_id = "%s"\n' "$key"; } > "$d/assets/guide.pdf"
  GITLEAKS_BIN="$(command -v gitleaks)" run --dir "$d"
  expect 1 'ERROR \[dist.secrets\] assets/guide.pdf: credential' "dist.secrets: a key in a file starting %PDF-1.7"
  d="$(copy_clean)"
  mkdir -p "$d/assets/js"
  printf 'var c={aws_access_key_id:"%s"};\n' "$key" > "$d/assets/js/app.min.js"
  printf '<svg><desc>aws_access_key_id = "%s"</desc></svg>\n' "$key" > "$d/assets/icon.svg"
  GITLEAKS_BIN="$(command -v gitleaks)" run --dir "$d"
  expect 1 'ERROR \[dist.secrets\] assets/js/app.min.js: credential' "dist.secrets: a key in a *.min.js gitleaks skips by path"
  expect 1 'ERROR \[dist.secrets\] assets/icon.svg: credential' "dist.secrets: a key in a *.svg gitleaks skips by path"
  d="$(copy_clean)"
  { head -c 32 /dev/urandom; printf '\000api_key\t=\t"%s%s"\000' "Zq8vT3nLx0Pw" "Rk7sYb2HcJm4"; head -c 32 /dev/urandom; } > "$d/assets/blob.bin"
  GITLEAKS_BIN="$(command -v gitleaks)" run --dir "$d"
  expect 1 'ERROR \[dist.secrets\] assets/blob.bin: credential' "dist.secrets: an api_key = value split by tabs in a binary"
  d="$(copy_clean)"
  make_zip "$c/cm.zip" "$d"
  printf 'aws_access_key_id = "%s"\n' "$key" | zip -qz "$c/cm.zip"
  GITLEAKS_BIN="$(command -v gitleaks)" run --zip "$c/cm.zip"
  expect 1 'ERROR \[dist.secrets\] cm.zip \(archive\): credential' "dist.secrets: a key in the ZIP comment"
  GITLEAKS_BIN="$(command -v gitleaks)" run --dir "$CLEAN"
  expect 0 'dist.secrets +error +pass' "dist.secrets: real gitleaks passes the clean fixture"
else
  note "gitleaks not on PATH: the real-gitleaks cases did not run (the stand-in cases did)"
fi

# ---------------------------------------------------------------------------
# 5. Arguments.
# ---------------------------------------------------------------------------
run
expect 2 '--dir or --zip is required' "no --dir or --zip"
run --dir "$tmp/nope"
expect 2 '--dir not found' "a missing --dir"
run --dir "$CLEAN" --bogus
expect 2 'unknown option: --bogus' "an unknown option"
run --dir "$CLEAN" --level loud
expect 2 'invalid level' "a bad --level"
run --dir "$CLEAN" --max-size-kb 12k
expect 2 'not a whole number' "a bad number"
run --help
expect 0 'Usage: scripts/ci_wp_verify_dist.sh' "--help"
run --dir "$CLEAN" --help
expect 2 '--help is read only as the first argument' "--help after another option is exit 2"
run --dir "$CLEAN" --main-file --help
expect 2 "--main-file needs a value, and '--help' starts with '-'" "--main-file --help is exit 2, not help"
run --dir "$CLEAN" --config -x.yml
expect 2 "--config needs a value, and '-x.yml' starts with '-'" "--config with a value that starts with '-'"
run --dir "$CLEAN" --config=-x.yml
expect 2 'config not found: -x.yml' "--config=FILE takes a name that starts with '-'"

# ---------------------------------------------------------------------------
# 6. Payload text in the log runs no GitHub workflow command.
# ---------------------------------------------------------------------------
# commands: what a runner would run from $out, except the dist.* annotations
# (see tests/fixtures/workflow_commands.awk). "BLOCKS: <n>" alone means none.
commands() {
  tr '\r' '\n' <<<"$out" | awk -v ours='^::(error|warning) (file=[^:]*,)?title=dist[.][a-z]+::' \
    -f "$ROOT_DIR/tests/fixtures/workflow_commands.awk"
}
expect_commands() {   # <expected> <label>
  local got; got="$(commands)"
  if [[ "$got" == "$1" ]]; then note "ok: $2"; else error "$2: want [$1], got [$got] from:"$'\n'"$out"; fi
}

# An unzip stand-in that fails the way unzip does on a bad archive, naming
# members: every shape of command, a CR-split line and no final newline.
mkdir -p "$tmp/hostile/bin"
cat > "$tmp/hostile/bin/unzip" <<'EOF'
#!/usr/bin/env bash
printf '::error::pwned\n##[error]x\n  ::add-mask::indented\nok\r::warning::after a CR\n::notice::no final newline'
exit 9
EOF
chmod +x "$tmp/hostile/bin/unzip"
: > "$tmp/hostile/bad.zip"
out="$(PATH="$tmp/hostile/bin:$PATH" GITHUB_ACTIONS=true "$SCRIPT" --zip "$tmp/hostile/bad.zip" 2>&1)"; rc=$?
expect 2 '^unzip: ::error::pwned$' "unzip log, CI: every line has the prefix"
expect_commands "BLOCKS: 1" "unzip log, CI: one closed stop-commands block, no command outside it"
expect 2 '^ci_wp_verify_dist: could not unpack ' "unzip log, CI: the next message starts its own line"
out="$(PATH="$tmp/hostile/bin:$PATH" "$SCRIPT" --zip "$tmp/hostile/bad.zip" 2>&1)"; rc=$?
expect_commands "BLOCKS: 0" "unzip log, no GITHUB_ACTIONS: no line is a command"
expect 2 '^unzip: ##\?error\]x$' "unzip log: ##[ is broken"
expect 2 '^ci_wp_verify_dist: could not unpack ' "unzip log: the next message starts its own line"

# File and directory names from the payload, in messages. '##[' is a command
# anywhere in a line; a newline in a name must not start a line.
d="$tmp/hostile/##[error]x"
mkdir -p "$tmp/hostile"; cp -R "$CLEAN" "$d"
: > "$d/includes/##[error]y.bak"
: > "$d/includes/a"$'\n'"::error::pwned.log"
: > "$d/includes/b"$'\r'"::warning::cr.orig"
run --dir "$d"
expect 1 'ERROR \[dist.strays\] includes/##\?error\]y.bak: stray file' "names in messages: ##[ is broken"
expect 1 'ERROR \[dist.strays\] includes/a\?::error::pwned.log: stray file' "names in messages: a newline is ?"
expect_commands "BLOCKS: 0" "names in messages, no GITHUB_ACTIONS: no line is a command"
GITHUB_ACTIONS=true run --dir "$d"
expect 1 '^::error file=includes/a%0A%3A%3Aerror%3A%3Apwned.log,title=dist.strays::stray file$' "names in messages, CI: escaped inside the annotation"
expect_commands "BLOCKS: 0" "names in messages, CI: no command but the annotations"
make_zip "$tmp/hostile/named.zip" "$d"
run --zip "$tmp/hostile/named.zip"
expect 1 '\(slug: ##\?error\]x\)' "zip: the slug from the top-level directory is cleaned"
expect_commands "BLOCKS: 0" "zip with hostile names: no line is a command"

# A header value.
d="$(copy_clean)"
sed 's/^\( \* Version:\).*/\1 1.0##[error]v/' "$d/wp-plugin-clean.php" > "$d/main.new" && mv "$d/main.new" "$d/wp-plugin-clean.php"
run --dir "$d"
expect 1 "ERROR \[dist.version\] wp-plugin-clean.php: Version: '1.0##\?error\]v' is not a version number" "a header value: ##[ is broken"
expect_commands "BLOCKS: 0" "a header value: no line is a command"

# ---------------------------------------------------------------------------
# 7. A payload in a subdirectory of the repository: file= is the path from the
#    repository root. The test runs in $tmp, which is no root unless named.
# ---------------------------------------------------------------------------
d="$(copy_clean)"; sub="${d#"$tmp"/}"
: > "$d/includes/old.bak"
GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp" run --dir "$d"
expect 1 "^::error file=$sub/includes/old\.bak,title=dist\.strays::stray file\$" "a payload in a subdirectory of GITHUB_WORKSPACE: file= from the repository root"
GITHUB_ACTIONS=true GITHUB_WORKSPACE="$d" run --dir "$d"
expect 1 '^::error file=includes/old\.bak,title=dist\.strays::stray file$' "a payload at the repository root: file= unchanged"
GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/bin" run --dir "$d"
expect 1 '^::error file=includes/old\.bak,title=dist\.strays::stray file$' "a payload outside GITHUB_WORKSPACE: the path in the payload"
run --dir "$d"
expect 1 '^ERROR \[dist\.strays\] includes/old\.bak: stray file$' "no root named: the current directory is not one"
run --dir "$d" --repo-root "$tmp"
expect 1 "^ERROR \[dist\.strays\] $sub/includes/old\.bak: stray file\$" "--repo-root, plain text"
GITHUB_ACTIONS=true GITHUB_WORKSPACE="$d" run --dir "$d" --repo-root "$tmp"
expect 1 "^::error file=$sub/includes/old\.bak,title=dist\.strays::" "--repo-root beats GITHUB_WORKSPACE"
run --dir "$d" --repo-root "$tmp/bin"
expect 2 '--repo-root .* does not hold ' "a --repo-root without the payload is exit 2"
run --dir "$d" --repo-root "$tmp/no-such-dir"
expect 2 '--repo-root is not a directory' "a missing --repo-root is exit 2"
# A newline at the end of a file name is kept, with and without a root.
: > "$d/includes/.t"$'\n'
GITHUB_ACTIONS=true run --dir "$d"
expect 1 '^::error file=includes/\.t%0A,title=dist\.dotfiles::' "a name that ends in a newline: kept"
GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp" run --dir "$d"
expect 1 "^::error file=$sub/includes/\.t%0A,title=dist\.dotfiles::" "a name that ends in a newline, from the repository root: kept"
rm -f -- "$d/includes/.t"$'\n'
# A zip is no part of the repository: the path in the zip, wherever it lies.
make_zip "$tmp/sub.zip" "$d"
GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp" run --zip "$tmp/sub.zip"
expect 1 '^::error file=includes/old\.bak,title=dist\.strays::stray file$' "a zip in GITHUB_WORKSPACE: the path in the zip"

if [[ $failures -gt 0 ]]; then
  echo "[ci_wp_verify_dist_test] $failures failure(s)" >&2
  exit 1
fi
echo "[ci_wp_verify_dist_test] all passed"
