#!/usr/bin/env bash
# SCRIPT: wp_version_bump_test.sh
# DESCRIPTION: Tests scripts/wp_version_bump.sh and scripts/ci_wp_release_gate.sh on generated plugin fixtures.
# USAGE: bash tests/wp_version_bump_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/wp_version_bump_test.sh
# ----------------------------------------------------
#
# Every fixture is written here, in a temp directory: a plugin at 1.2.3 with
# all the version sources, CRLF in the readme and no final newline in
# package.json, so a round trip shows that only the version bytes change.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUMP="$ROOT_DIR/scripts/wp_version_bump.sh"
GATE="$ROOT_DIR/scripts/ci_wp_release_gate.sh"
failures=0
note()  { echo "[wp_version_bump_test] $*"; }
# A failure prints the output under test, hostile lines included. Shown so
# that none runs as a workflow command in the log of the CI running this test.
error() {
  printf '%s\n' "[wp_version_bump_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}

for s in "$BUMP" "$GATE"; do
  [[ -f "$s" ]] || { error "$s is missing"; exit 1; }
done

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf -- "$tmp"; fi' EXIT
unset CI GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_WORKSPACE WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
cd "$tmp" || exit 1

# make_plugin <dir>: a plugin "my-plugin" at 1.2.3 in <dir>/my-plugin.
make_plugin() {
  local d="$1/my-plugin"
  mkdir -p "$d"
  cat > "$d/my-plugin.php" <<'EOF'
<?php
/**
 * Plugin Name: My Plugin
 * Version:     1.2.3
 * Requires PHP: 7.4
 */
define( 'MY_PLUGIN_VERSION', '1.2.3' );
EOF
  printf '%s\r\n' '=== My Plugin ===' 'Stable tag: 1.2.3' '' '== Changelog ==' '' '= 1.2.3 =' '* Fix.' \
    '' '== Upgrade Notice ==' '' '= 1.2.3 =' 'Upgrade.' > "$d/readme.txt"
  printf '{\n  "name": "my-plugin",\n  "version": "1.2.3",\n  "devDependencies": {}\n}' > "$d/package.json"
  printf '{\n    "name": "me/my-plugin"\n}\n' > "$d/composer.json"
  printf '# Changelog\n\n## [1.2.3] - 2026-01-01\n\n- Fix.\n' > "$d/CHANGELOG.md"
  printf '%s' "$d"
}
sums() { ( cd "$1" && cksum ./* ); }

run() { local s="$1"; shift; out="$("$s" "$@" 2>&1)"; rc=$?; }
expect() {       # <rc> <grep -E pattern> <label>
  if [[ "$rc" -eq "$1" ]] && grep -Eq -- "$2" <<<"$out"; then
    note "ok: $3"
  else
    error "$3: want exit $1 and /$2/, got exit $rc:"$'\n'"$out"
  fi
}
same() {         # <want> <got> <label>
  if [[ "$1" == "$2" ]]; then note "ok: $3"; else error "$3: want [$1], got [$2]"; fi
}

# ---------------------------------------------------------------------------
# wp_version_bump.sh
# ---------------------------------------------------------------------------
p="$(make_plugin "$tmp/a")"
run "$BUMP" --workdir "$p" --show --version-constant MY_PLUGIN_VERSION
expect 0 '^header	my-plugin.php	4	1.2.3$' "--show: header"
expect 0 '^stable-tag	readme.txt	2	1.2.3$' "--show: stable tag"
expect 0 '^constant	my-plugin.php	7	1.2.3$' "--show: constant"
expect 0 '^package	package.json	3	1.2.3$' "--show: package.json"
if grep -q composer <<<"$out"; then error "--show: composer.json without version is listed"; else note "ok: composer.json without version skipped"; fi

cp "$p/readme.txt" "$tmp/readme.before"
chmod 640 "$p/my-plugin.php"
run "$BUMP" --workdir "$p" --bump minor --version-constant MY_PLUGIN_VERSION
expect 0 'Version is now 1.3.0' "minor bump"
same " * Version:     1.3.0" "$(sed -n 4p "$p/my-plugin.php")" "header: alignment kept"
same "define( 'MY_PLUGIN_VERSION', '1.3.0' );" "$(sed -n 7p "$p/my-plugin.php")" "constant bumped"
same '  "version": "1.3.0",' "$(sed -n 3p "$p/package.json")" "package.json bumped"
same "}" "$(tail -c 1 "$p/package.json")" "package.json: still no final newline"
same "$(sed 's/1\.2\.3/1.3.0/' "$tmp/readme.before" | sed -n 2p)" "$(sed -n 2p "$p/readme.txt")" "readme: Stable tag bumped, CRLF kept"
same "$(sed -n '6p;11p' "$tmp/readme.before")" "$(sed -n '6p;11p' "$p/readme.txt")" "readme: changelog entries untouched"
same "$(wc -l < "$tmp/readme.before")" "$(wc -l < "$p/readme.txt")" "readme: line count kept"
perm="$(ls -l "$p/my-plugin.php" | cut -c1-10)"
same "-rw-r-----" "$perm" "mode kept"
if [[ -n "$(find "$p" -maxdepth 1 -name '.wp_version_bump*')" ]]; then error "temp file left behind"; else note "ok: no temp file left"; fi

run "$BUMP" --workdir "$p" --bump patch --version-constant MY_PLUGIN_VERSION
expect 0 'Version is now 1.3.1' "patch bump"
run "$BUMP" --workdir "$p" --bump major --version-constant MY_PLUGIN_VERSION
expect 0 'Version is now 2.0.0' "major bump"
run "$BUMP" --workdir "$p" --bump 1.2.3 --version-constant MY_PLUGIN_VERSION
expect 0 'Version is now 1.2.3' "explicit version"
same "$(cat "$tmp/readme.before")" "$(cat "$p/readme.txt")" "readme round-trips byte for byte"
run "$BUMP" --workdir "$p" --bump 1.2.3 --version-constant MY_PLUGIN_VERSION
expect 0 'Nothing to change' "same version: nothing written"

run "$BUMP" --workdir "$p" --bump 1.3.0-beta.1 --version-constant MY_PLUGIN_VERSION
expect 0 'Version is now 1.3.0-beta.1' "pre-release version"
before="$(sums "$p")"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'Version: 1.3.0-beta.1 is not X.Y.Z' "patch of a pre-release is refused"
same "$before" "$(sums "$p")" "refused bump writes nothing"
run "$BUMP" --workdir "$p" --bump 1.2.3 --version-constant MY_PLUGIN_VERSION --dry-run
expect 0 'Dry run: nothing written' "--dry-run"
same "$before" "$(sums "$p")" "--dry-run writes nothing"

# Drift: a relative bump refuses, an explicit version puts it right.
p="$(make_plugin "$tmp/drift")"
sed 's/"version": "1.2.3"/"version": "1.2.2"/' "$p/package.json" > "$tmp/x" && cat "$tmp/x" > "$p/package.json"
before="$(sums "$p")"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'package.json:3: "version" 1.2.2 does not match Version: 1.2.3' "drift: patch refused with file and both values"
same "$before" "$(sums "$p")" "drift: nothing written"
run "$BUMP" --workdir "$p" --bump 1.2.4
expect 0 'package.json:3: "version" 1.2.2 -> 1.2.4' "drift: explicit version fixes it"

# Ambiguous sources are refused, never guessed.
p="$(make_plugin "$tmp/two")"
printf '/*\n * Version: 9.9.9\n */\n' >> "$p/my-plugin.php"
before="$(sums "$p")"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'more than one Version: \(my-plugin.php:4 and line 9\)' "two Version: headers refused"
same "$before" "$(sums "$p")" "two headers: nothing written"
p="$(make_plugin "$tmp/two-const")"
echo "const MY_PLUGIN_VERSION = '1.2.3';" >> "$p/my-plugin.php"
run "$BUMP" --workdir "$p" --bump patch --version-constant MY_PLUGIN_VERSION
expect 1 'more than one MY_PLUGIN_VERSION' "two constants refused"
p="$(make_plugin "$tmp/two-json")"
printf '{"version": "1.2.3", "x": {"version": "1.2.3"}}\n' > "$p/package.json"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'package.json: more than one "version"' "two versions on one JSON line refused"

# WordPress reads headers from the first 8 KB, readme headers end at the
# first section: a Version: or Stable tag: past those is not a duplicate.
p="$(make_plugin "$tmp/late")"
{ printf '/*\n'; i=0; while [[ $i -lt 200 ]]; do printf ' * padding line padding line padding line padding line\n'; i=$((i + 1)); done
  printf ' * Version: 9.9.9\n */\n'; } >> "$p/my-plugin.php"
printf '%s\n' '== FAQ ==' 'Stable tag: 9.9.9' >> "$p/readme.txt"
run "$BUMP" --workdir "$p" --bump patch
expect 0 'Version is now 1.2.4' "Version: after 8 KB and Stable tag: in a section are ignored"
same " * Version: 9.9.9" "$(grep 'Version: 9' "$p/my-plugin.php")" "late Version: left alone"

# A control character in a path is refused before anything parses it.
p="$(make_plugin "$tmp/ctrl")"
evil=$'x\ta[$(touch '"$tmp"'/MARK)]'
for opt in --main-file --readme --constant-file; do
  extra=(); [[ "$opt" == --constant-file ]] && extra=(--version-constant MY_PLUGIN_VERSION)
  run "$BUMP" --workdir "$p" --show "$opt" "$evil" "${extra[@]+"${extra[@]}"}"
  expect 2 'control character in a path' "bump: tab in $opt: exit 2"
  run "$GATE" --workdir "$p" --version 1.2.3 "$opt" "$evil" "${extra[@]+"${extra[@]}"}"
  expect 2 'control character in a path' "gate: tab in $opt: exit 2"
done
run "$GATE" --workdir "$p" --version 1.2.3 --changelog "$evil"
expect 2 'control character in a path' "gate: tab in --changelog: exit 2"
if [[ -e "$tmp/MARK" ]]; then error "a path ran a command"; else note "ok: no command ran from a path"; fi

# Missing sources.
p="$(make_plugin "$tmp/nostable")"
printf '=== My Plugin ===\n' > "$p/readme.txt"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'readme.txt: no Stable tag: found' "readme without Stable tag refused"
run "$BUMP" --workdir "$p" --bump patch --no-readme
expect 0 'Version is now 1.2.4' "--no-readme"
rm -- "$p/readme.txt"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'readme.txt: no Stable tag: found' "missing readme refused"
run "$BUMP" --workdir "$p" --bump patch --version-constant OTHER_VERSION --no-readme
expect 1 'my-plugin.php: no OTHER_VERSION found' "missing constant refused"

# Stable tag: trunk is left alone; CRLF and trailing spaces in the header.
p="$(make_plugin "$tmp/trunk")"
printf '=== My Plugin ===\r\nStable tag: trunk\r\n' > "$p/readme.txt"
printf '<?php\r\n/*\r\nPlugin Name: My Plugin\r\nVersion: 1.2.3   \r\n*/\r\n' > "$p/my-plugin.php"
run "$BUMP" --workdir "$p" --bump minor
expect 0 'Stable tag: trunk left as it is' "trunk left alone"
same "$(printf 'Version: 1.3.0   \r')" "$(sed -n 4p "$p/my-plugin.php")" "header: trailing spaces and CR kept"
same "$(printf 'Stable tag: trunk\r')" "$(sed -n 2p "$p/readme.txt")" "readme: trunk unchanged"

# A header closed on the same line: the "*/" is not part of the version.
p="$(make_plugin "$tmp/close")"
printf '<?php /* Plugin Name: My Plugin\nVersion:1.2.3*/\n' > "$p/my-plugin.php"
run "$BUMP" --workdir "$p" --bump patch
expect 0 'Version is now 1.2.4' "header closed by */ on the same line"
same "Version:1.2.4*/" "$(sed -n 2p "$p/my-plugin.php")" "comment close kept"

# composer.json with a version is kept too.
p="$(make_plugin "$tmp/composer")"
printf '{\n    "name": "me/my-plugin",\n    "version": "1.2.3"\n}\n' > "$p/composer.json"
run "$BUMP" --workdir "$p" --bump patch
expect 0 'composer.json:3: "version" 1.2.3 -> 1.2.4' "composer.json version bumped"

# Main file discovery.
d="$tmp/disc/other-name"; mkdir -p "$d"
printf '<?php\n/* Plugin Name: A\n * Version: 1.0.0\n */\n' > "$d/a.php"
cp "$d/a.php" "$d/b.php"
run "$BUMP" --workdir "$d" --bump patch --no-readme
expect 1 'more than one root \*.php has a Plugin Name: header \(a.php b.php\)' "two plugin headers: ambiguous main file"
run "$BUMP" --workdir "$d" --bump patch --no-readme --main-file a.php
expect 0 'Version is now 1.0.1' "--main-file picks one"

# Not plain text, symlinks.
p="$(make_plugin "$tmp/utf16")"
printf '\377\376{\000\n\000' > "$p/package.json"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'package.json is not plain text' "UTF-16 file refused"
p="$(make_plugin "$tmp/link")"
mv "$p/readme.txt" "$tmp/link/real-readme.txt" && ln -s ../real-readme.txt "$p/readme.txt"
before="$(sums "$p")"
run "$BUMP" --workdir "$p" --bump patch
expect 1 'readme.txt is a symlink' "symlink refused"
same "$before" "$(sums "$p")" "symlink: nothing written"

# Usage errors.
run "$BUMP" --workdir "$p"
expect 2 '--bump or --show is required' "no action: exit 2"
run "$BUMP" --workdir "$p" --bump 1.2
expect 2 'must be major, minor, patch or X.Y.Z' "bad version: exit 2"
run "$BUMP" --workdir "$p" --bump patch --version-constant 'A-B'
expect 2 'bad --version-constant' "bad constant name: exit 2"
run "$BUMP" --workdir "$p" --bump
expect 2 'needs a value' "missing value: exit 2"
run "$BUMP" --bogus
expect 2 'unknown option' "unknown option: exit 2"
run "$BUMP" --help
expect 0 'Usage: scripts/wp_version_bump.sh' "--help"

# ---------------------------------------------------------------------------
# ci_wp_release_gate.sh
# ---------------------------------------------------------------------------
p="$(make_plugin "$tmp/gate")"
for ref in 1.2.3 v1.2.3 refs/tags/v1.2.3 release/1.2.3 refs/heads/release/1.2.3; do
  run "$GATE" --workdir "$p" --ref "$ref" --version-constant MY_PLUGIN_VERSION
  expect 0 'release.upgrade-notice +error +pass' "gate passes for ref $ref"
done
run "$GATE" --workdir "$p" --version V1.2.3
expect 0 'release.version +error +pass' "gate: --version with V prefix"

run "$GATE" --workdir "$p" --version 1.2.4 --version-constant MY_PLUGIN_VERSION
expect 1 "ERROR \[release.version\] my-plugin.php:4: Version: is '1.2.3', release is '1.2.4'" "gate: header mismatch with file and both values"
expect 1 "ERROR \[release.version\] readme.txt:2: Stable tag: is '1.2.3', release is '1.2.4'" "gate: stable tag mismatch"
expect 1 "ERROR \[release.version\] my-plugin.php:7: version constant is '1.2.3'" "gate: constant mismatch"
expect 1 "ERROR \[release.version\] package.json:3: \"version\" is '1.2.3'" "gate: package.json mismatch"
expect 1 "ERROR \[release.changelog\] CHANGELOG.md: no '## \[1.2.4\]' heading" "gate: changelog"
expect 1 "ERROR \[release.readme-changelog\] readme.txt: no '= 1.2.4 =' entry" "gate: readme changelog"
expect 1 "ERROR \[release.upgrade-notice\] readme.txt: no '= 1.2.4 =' entry" "gate: upgrade notice"

# A version is compared as a string: 1x2x3 and 1.2.30 are not 1.2.3.
run "$GATE" --workdir "$p" --version 1.2.30
expect 1 "release.changelog +error +fail" "gate: 1.2.30 does not match a 1.2.3 entry"
q="$(make_plugin "$tmp/dots")"
sed 's/1\.2\.3/1x2x3/' "$q/CHANGELOG.md" > "$tmp/x" && cat "$tmp/x" > "$q/CHANGELOG.md"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 "release.changelog +error +fail" "gate: dots are not wildcards"

# Levels.
run "$GATE" --workdir "$p" --version 1.2.3 --version-constant OTHER
expect 1 "ERROR \[release.version\] my-plugin.php: no version constant found" "gate: missing constant"
run "$GATE" --workdir "$p" --version 1.2.4 --rule-level release.changelog=off --rule-level release.readme-changelog=warn \
  --rule-level release.upgrade-notice=warn --rule-level release.version=warn
expect 0 "WARN \[release.version\]" "gate: warn does not block"
q="$(make_plugin "$tmp/nochangelog")"
rm -- "$q/CHANGELOG.md"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 "ERROR \[release.changelog\] CHANGELOG.md: changelog not found" "gate: missing CHANGELOG.md"
run "$GATE" --workdir "$q" --version 1.2.3 --rule-level release.changelog=off
expect 0 "release.changelog +off +off" "gate: changelog rule off"

# Readme sections, trunk, duplicates, no readme.
q="$(make_plugin "$tmp/sections")"
printf '%s\n' '=== My Plugin ===' 'Stable tag: 1.2.3' '== Changelog ==' '= 1.2.2 =' '== Upgrade Notice ==' '= 1.2.3 =' > "$q/readme.txt"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 "ERROR \[release.readme-changelog\] readme.txt: no '= 1.2.3 =' entry under '== Changelog =='" "gate: entry only in another section"
printf '%s\n' '=== My Plugin ===' 'Stable tag: 1.2.3' '== Changelog ==' '= v1.2.3 - 2026-01-01 =' > "$q/readme.txt"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 "ERROR \[release.upgrade-notice\] readme.txt: no '== Upgrade Notice ==' section" "gate: missing section"
expect 1 "release.readme-changelog +error +pass" "gate: '= v1.2.3 - date =' entry accepted"
printf '%s\n' '=== My Plugin ===' 'Stable tag: trunk' > "$q/readme.txt"
run "$GATE" --workdir "$q" --version 1.2.3 --rule-level release.readme-changelog=off --rule-level release.upgrade-notice=off
expect 1 "Stable tag: trunk, release is 1.2.3" "gate: trunk refused"
run "$GATE" --workdir "$q" --version 1.2.3 --allow-trunk --rule-level release.readme-changelog=off --rule-level release.upgrade-notice=off
expect 0 "release.version +error +pass" "gate: --allow-trunk"
printf '%s\n' '=== My Plugin ===' 'Stable tag: 1.2.3' 'Stable tag: 1.2.3' > "$q/readme.txt"
run "$GATE" --workdir "$q" --version 1.2.3 --rule-level release.readme-changelog=off --rule-level release.upgrade-notice=off
expect 1 "readme.txt:3: more than one Stable tag: \(lines 2 and 3\)" "gate: duplicate Stable tag"
rm -- "$q/readme.txt"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 "ERROR \[release.version\] readme.txt: no Stable tag: found" "gate: missing readme"
run "$GATE" --workdir "$q" --version 1.2.3 --no-readme
expect 0 "release.version +error +pass" "gate: --no-readme"

# Unreadable sources fail closed; annotations in Actions.
q="$(make_plugin "$tmp/unread")"
printf '\377\376{\000\n\000' > "$q/package.json"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 "could not read the version sources" "gate: unreadable sources fail closed"
out="$(GITHUB_ACTIONS=true "$GATE" --workdir "$p" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=my-plugin.php,line=4,title=release.version::Version: is '1.2.3', release is '1.2.4'" "gate: GitHub annotation with file and line"


# A plugin in a subdirectory of the repository: file= is the path from the
# repository root, so the annotation attaches to the file. $p is
# $tmp/gate/my-plugin, and the test runs in $tmp.
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/gate" "$GATE" --workdir "$p" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=my-plugin/my-plugin.php,line=4,title=release.version::Version: is '1.2.3'" "gate: plugin in a subdirectory of GITHUB_WORKSPACE: file and line"
expect 1 "^::error file=my-plugin/readme.txt,line=2,title=release.version::" "gate: subdirectory: the readme"
expect 1 "^::error file=my-plugin/package.json,line=3,title=release.version::" "gate: subdirectory: package.json"
expect 1 "^::error file=my-plugin/CHANGELOG.md,title=release.changelog::" "gate: subdirectory: the changelog"
expect 1 "^::error file=my-plugin/readme.txt,title=release.upgrade-notice::" "gate: subdirectory: the readme sections"
if grep -E '^::error file=(my-plugin\.php|readme\.txt|CHANGELOG\.md|package\.json)[,:]' <<<"$out" >/dev/null; then
  error "gate: subdirectory: a file= without the directory: $out"
else
  note "ok: gate: subdirectory: no file= without the directory"
fi
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/gate/" "$GATE" --workdir "$p" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=my-plugin/my-plugin.php,line=4," "gate: GITHUB_WORKSPACE with a final slash"
out="$(cd "$p" && GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp" "$GATE" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=gate/my-plugin/my-plugin.php,line=4," "gate: two directories down, --workdir defaults to ."
ln -s "$tmp/gate" "$tmp/gate-link"
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/gate-link" "$GATE" --workdir "$p" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=my-plugin/my-plugin.php,line=4," "gate: GITHUB_WORKSPACE through a symlink"
# The plugin is the repository root, or outside it: the path in the plugin.
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$p" "$GATE" --workdir "$p" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=my-plugin.php,line=4,title=release.version::" "gate: plugin at the repository root: file= unchanged"
expect 1 "^::error file=CHANGELOG.md,title=release.changelog::" "gate: plugin at the root: the changelog unchanged"
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/a" "$GATE" --workdir "$p" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=my-plugin.php,line=4,title=release.version::" "gate: plugin outside GITHUB_WORKSPACE: the path in the plugin"
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/gate/my" "$GATE" --workdir "$p" --version 1.2.4 2>&1)"; rc=$?
expect 1 "^::error file=my-plugin.php,line=4,title=release.version::" "gate: a workspace that is only a name prefix holds no plugin"
# --repo-root names the root; it beats GITHUB_WORKSPACE and also sets the
# plain-text path.
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/gate" "$GATE" --workdir "$p" --version 1.2.4 --repo-root "$tmp" 2>&1)"; rc=$?
expect 1 "^::error file=gate/my-plugin/my-plugin.php,line=4," "gate: --repo-root beats GITHUB_WORKSPACE"
run "$GATE" --workdir "$p" --version 1.2.4 --repo-root gate
expect 1 "^ERROR \[release.version\] my-plugin/my-plugin.php:4: Version: is '1.2.3'" "gate: a relative --repo-root, plain text"
run "$GATE" --workdir "$p" --version 1.2.4
expect 1 "^ERROR \[release.version\] my-plugin.php:4: Version: is '1.2.3'" "gate: no root named: the current directory is not one"
# A changelog above the plugin is named by its own path.
cp "$p/CHANGELOG.md" "$tmp/gate/CHANGELOG.md"
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp" "$GATE" --workdir "$p" --version 1.2.4 --changelog ../CHANGELOG.md 2>&1)"; rc=$?
expect 1 "^::error file=gate/CHANGELOG.md,title=release.changelog::" "gate: --changelog ../CHANGELOG.md is named from the root"
run "$GATE" --workdir "$p" --version 1.2.3 --repo-root "$tmp/a"
expect 2 "--repo-root .* does not hold " "gate: a --repo-root without the plugin: exit 2"
run "$GATE" --workdir "$p" --version 1.2.3 --repo-root "$tmp/no-such-dir"
expect 2 "--repo-root is not a directory" "gate: a missing --repo-root: exit 2"

# Help is read only as the first argument, and a value does not start with '-'.
run "$GATE" --workdir "$p" --version 1.2.4 --main-file --help
expect 2 "--main-file needs a value, and '--help' starts with '-'" "gate: --main-file --help is exit 2, not help"
run "$GATE" --workdir "$p" --version 1.2.4 --help
expect 2 "--help is read only as the first argument" "gate: --help after other options is exit 2"
run "$BUMP" --workdir "$p" --show --help
expect 2 "--help is read only as the first argument" "bump: --help after other options is exit 2"
run "$BUMP" --workdir "$p" --bump --dry-run
expect 2 "--bump needs a value, and '--dry-run' starts with '-'" "bump: an option as the --bump value is exit 2"

run "$GATE" --workdir "$p" --ref main
expect 2 "not a release version" "gate: branch without a version: exit 2"
run "$GATE" --workdir "$p" --ref v1.2.3 --version 1.2.3
expect 2 "exclusive" "gate: --ref and --version: exit 2"
run "$GATE" --workdir "$p"
expect 2 "--version or --ref is required" "gate: no version: exit 2"
run "$GATE" --workdir "$p" --version 1.2.3 --level bogus
expect 2 "invalid level" "gate: bad level: exit 2"
run "$GATE" --help
expect 0 'Usage: scripts/ci_wp_release_gate.sh' "gate: --help"

# Round trip: bump, add the entries, the gate passes on the new version.
p="$(make_plugin "$tmp/round")"
run "$BUMP" --workdir "$p" --bump 1.3.0-beta.1 --version-constant MY_PLUGIN_VERSION
printf '\n## [1.3.0-beta.1]\n' >> "$p/CHANGELOG.md"
printf '%s\n' '=== My Plugin ===' 'Stable tag: 1.3.0-beta.1' '== Changelog ==' '= 1.3.0-beta.1 =' '== Upgrade Notice ==' '= 1.3.0-beta.1 =' > "$p/readme.txt"
run "$GATE" --workdir "$p" --ref release/1.3.0-beta.1 --version-constant MY_PLUGIN_VERSION
expect 0 "release.version +error +pass" "round trip: gate passes after a bump"

# ---------------------------------------------------------------------------
# gate: plugin text in the log runs no GitHub workflow command.
# ---------------------------------------------------------------------------
# commands: what a runner would run from $out, except the release.*
# annotations (see tests/fixtures/workflow_commands.awk). "BLOCKS: <n>" alone
# means none.
commands() {
  tr '\r' '\n' <<<"$out" | awk -v ours='^::(error|warning) (file=[^:]*,)?(line=[0-9]+,)?title=release[.][a-z-]+::' \
    -f "$ROOT_DIR/tests/fixtures/workflow_commands.awk"
}
expect_commands() {   # <expected> <label>
  local got; got="$(commands)"
  if [[ "$got" == "$1" ]]; then note "ok: $2"; else error "$2: want [$1], got [$got] from:"$'\n'"$out"; fi
}

# The real wp_version_bump.sh quotes file names: two main file candidates.
q="$tmp/hostile/plug"; mkdir -p "$q"
printf '<?php\n/* Plugin Name: A\n * Version: 1.2.3\n */\n' > "$q/a.php"
cp "$q/a.php" "$q/##[error]x.php"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 '^sources: wp_version_bump: more than one root .*[( ]##\?error\]x.php[ )]' "gate: a file name in wp_version_bump.sh's error: prefix, ##[ broken"
expect_commands "BLOCKS: 0" "gate: a hostile file name, no GITHUB_ACTIONS: no line is a command"
out="$(GITHUB_ACTIONS=true "$GATE" --workdir "$q" --version 1.2.3 2>&1)"; rc=$?
expect 1 '^::error title=release.version::could not read the version sources' "gate: a hostile file name, CI: fails closed"
expect_commands "BLOCKS: 1" "gate: a hostile file name, CI: one closed stop-commands block, no command outside it"

# wp_version_bump.sh run on its own prints the same names and values.
run "$BUMP" --workdir "$q" --show
expect 1 'more than one root .*[( ]##\?error\]x.php[ )]' "bump: a file name in an error: ##[ is broken"
expect_commands "BLOCKS: 0" "bump: a hostile file name: no line is a command"

# A version value.
q="$(make_plugin "$tmp/hostile-value")"
sed 's/^\( \* Version:\).*/\1 1.2.3##[error]v/' "$q/my-plugin.php" > "$q/main.new" && mv "$q/main.new" "$q/my-plugin.php"
run "$GATE" --workdir "$q" --version 1.2.3
expect 1 "ERROR \[release.version\] my-plugin.php:4: Version: is '1.2.3##\?error\]v', release is '1.2.3'" "gate: a version value: ##[ is broken"
expect_commands "BLOCKS: 0" "gate: a hostile version value: no line is a command"
run "$BUMP" --workdir "$q" --show
expect 0 "^header.my-plugin.php.4.1.2.3##\?error\]v\$" "bump --show: ##[ in a value is broken"
expect_commands "BLOCKS: 0" "bump --show: no line is a command"
run "$BUMP" --workdir "$q" --bump patch
expect 1 "my-plugin.php: Version: 1.2.3##\?error\]v is not X.Y.Z" "bump: a version value in an error: ##[ is broken"
expect_commands "BLOCKS: 0" "bump: a hostile version value: no line is a command"
run "$BUMP" --workdir "$q" --bump 1.2.4 --dry-run
expect 0 "my-plugin.php:4: Version: 1.2.3##\?error\]v -> 1.2.4" "bump: a version value in the change list: ##[ is broken"
expect_commands "BLOCKS: 0" "bump: the change list: no line is a command"

# A wp_version_bump.sh stand-in next to a copy of the gate: every shape of
# command, a CR-split line and no final newline.
mkdir -p "$tmp/gate"
cp "$GATE" "$tmp/gate/ci_wp_release_gate.sh"
cat > "$tmp/gate/wp_version_bump.sh" <<'EOF'
#!/usr/bin/env bash
printf '::error::pwned\n##[error]x\n  ::add-mask::indented\nok\r::warning::after a CR\n::notice::no final newline' >&2
exit 1
EOF
chmod +x "$tmp/gate/ci_wp_release_gate.sh" "$tmp/gate/wp_version_bump.sh"
out="$(SCRIPT_HELPERS_DIR="$ROOT_DIR" GITHUB_ACTIONS=true "$tmp/gate/ci_wp_release_gate.sh" --workdir "$p" --version 1.2.3 2>&1)"; rc=$?
expect 1 '^sources: ::error::pwned$' "gate: sources.err, CI: every line has the prefix"
expect_commands "BLOCKS: 1" "gate: sources.err, CI: one closed stop-commands block, no command outside it"
expect 1 '^::error title=release.version::could not read the version sources' "gate: sources.err, CI: the next message starts its own line"
out="$(SCRIPT_HELPERS_DIR="$ROOT_DIR" "$tmp/gate/ci_wp_release_gate.sh" --workdir "$p" --version 1.2.3 2>&1)"; rc=$?
expect_commands "BLOCKS: 0" "gate: sources.err, no GITHUB_ACTIONS: no line is a command"
expect 1 '^sources:   ::add-mask::indented$' "gate: sources.err: a prefix, not leading spaces"
expect 1 '^ERROR \[release.version\] could not read the version sources' "gate: sources.err: the next message starts its own line"

if [[ $failures -gt 0 ]]; then
  echo "[wp_version_bump_test] $failures failure(s)" >&2
  exit 1
fi
echo "[wp_version_bump_test] all passed"
