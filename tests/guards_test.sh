#!/usr/bin/env bash
# SCRIPT: guards_test.sh
# DESCRIPTION: Tests for lib/guards.sh: level resolution order, .wp-guards.yml parsing, annotations, summary and exit status.
# USAGE: ./tests/guards_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/guards_test.sh
# ----------------------------------------------------
set -uo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")"/.. && pwd)"
cd "$root_dir" || exit 1

failures=0
note()  { echo "[guards_test] $*"; }
error() { echo "[guards_test][ERROR] $*" >&2; failures=$((failures+1)); }
ok()    { echo "[guards_test]   ok  $*"; }

# shellcheck source=/dev/null
source ./helpers.sh
shlib_import guards || { echo "[guards_test][ERROR] cannot import guards" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf "$tmp"; fi' EXIT
unset GITHUB_ACTIONS GITHUB_STEP_SUMMARY WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS

expect_eq() { # <label> <expected> <actual>
  if [[ "$2" == "$3" ]]; then ok "$1"; else error "$1: expected [$2], got [$3]"; fi
}

setup() {
  guards_reset
  unset WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
  guards_rule_register dist.size warn
  guards_rule_register dist.dotfiles error
}

# --- resolution order -------------------------------------------------------
cat > "$tmp/g.yml" <<'EOF'
# comment
level: off
rules:
  dist.size: error   # trailing comment
other: ignored
EOF

setup
expect_eq "default level" "warn" "$(guards_level dist.size)"
export WP_GUARDS_LEVEL=off
expect_eq "env level beats default" "off" "$(guards_level dist.size)"
export WP_GUARDS_RULE_LEVELS="dist.dotfiles=warn, dist.size=error"
expect_eq "env rule level beats env level" "error" "$(guards_level dist.size)"
guards_load_config "$tmp/g.yml"
expect_eq "env rule level beats file level" "warn" "$(guards_level dist.dotfiles)"
expect_eq "file rule beats file level" "error" "$(guards_level dist.size)"
guards_parse_args --level off
expect_eq "env rule level beats --level" "warn" "$(guards_level dist.dotfiles)"
expect_eq "file rule beats --level" "error" "$(guards_level dist.size)"
guards_parse_args --rule-level dist.size=warn
expect_eq "--rule-level beats file rule" "warn" "$(guards_level dist.size)"
unset WP_GUARDS_RULE_LEVELS
expect_eq "--level beats file level" "off" "$(guards_level dist.dotfiles)"
guards_reset; guards_rule_register dist.dotfiles error
export WP_GUARDS_LEVEL=warn
guards_load_config "$tmp/g.yml"
expect_eq "file level beats env level" "off" "$(guards_level dist.dotfiles)"
unset WP_GUARDS_LEVEL

setup
guards_parse_args --level=ERROR --rule-level=dist.size=Warn pos1 --config "$tmp/g.yml" pos2
expect_eq "= forms and case folding" "warn error" "$(guards_level dist.size) $(guards_level dist.dotfiles)"
expect_eq "other args kept in GUARDS_REST" "pos1 pos2" "${GUARDS_REST[*]}"

# --- invalid levels ---------------------------------------------------------
setup
guards_set_level fatal 2>/dev/null; expect_eq "invalid --level rejected" "2" "$?"
guards_parse_args --rule-level dist.size=loud 2>/dev/null; expect_eq "invalid --rule-level rejected" "2" "$?"
guards_parse_args --rule-level dist.size 2>/dev/null; expect_eq "--rule-level without = rejected" "2" "$?"
guards_parse_args --level 2>/dev/null; expect_eq "--level without value rejected" "2" "$?"
guards_rule_register x.y maybe 2>/dev/null; expect_eq "invalid default rejected" "2" "$?"
guards_rule_register dist.size warn 2>/dev/null; expect_eq "duplicate id rejected" "2" "$?"
WP_GUARDS_LEVEL=nope guards_level dist.size >/dev/null 2>&1; expect_eq "invalid WP_GUARDS_LEVEL rejected" "2" "$?"
WP_GUARDS_RULE_LEVELS="dist.size=nope" guards_level dist.size >/dev/null 2>&1; expect_eq "invalid WP_GUARDS_RULE_LEVELS rejected" "2" "$?"
guards_set_level warn
WP_GUARDS_LEVEL=nope guards_level dist.size >/dev/null 2>&1; expect_eq "invalid WP_GUARDS_LEVEL rejected under --level" "2" "$?"
WP_GUARDS_RULE_LEVELS="dist.size" guards_level dist.size >/dev/null 2>&1; expect_eq "malformed WP_GUARDS_RULE_LEVELS rejected under --level" "2" "$?"
printf 'level: fatal\n' > "$tmp/bad1.yml"
guards_load_config "$tmp/bad1.yml" 2>/dev/null; expect_eq "invalid file level rejected" "2" "$?"
printf 'rules:\n  dist.size: loud\n' > "$tmp/bad2.yml"
guards_load_config "$tmp/bad2.yml" 2>/dev/null; expect_eq "invalid file rule level rejected" "2" "$?"
guards_load_config "$tmp/missing.yml" 2>/dev/null; expect_eq "missing named config rejected" "2" "$?"
( cd "$tmp" && guards_load_config ); expect_eq "missing default config is fine" "0" "$?"

# --- yml parsing details ----------------------------------------------------
setup
printf 'level: "warn"\r\nrules:\r\n  "dist.dotfiles": '"'"'off'"'"'\r\n' > "$tmp/q.yml"
guards_load_config "$tmp/q.yml"
expect_eq "quotes and CRLF" "off warn" "$(guards_level dist.dotfiles) $(guards_level dist.size)"
setup
printf 'rules:\n  dist.size: error\nlevel: off\n  dist.dotfiles: warn\n' > "$tmp/n.yml"
guards_load_config "$tmp/n.yml"
expect_eq "rules map ends at next top-level key" "error off" "$(guards_level dist.size) $(guards_level dist.dotfiles)"
setup
cp "$tmp/g.yml" "$tmp/.wp-guards.yml"
( cd "$tmp" && guards_load_config && guards_level dist.size ) > "$tmp/out" 2>&1
expect_eq "default .wp-guards.yml read" "error" "$(cat "$tmp/out")"

# --- reporting --------------------------------------------------------------
setup
out="$(guards_fail dist.size "too big: 12 MB" dist/plugin.zip 3)"
expect_eq "plain warn" "WARN [dist.size] dist/plugin.zip:3: too big: 12 MB" "$out"
out="$(guards_fail dist.dotfiles ".env shipped")"
expect_eq "plain error without file" "ERROR [dist.dotfiles] .env shipped" "$out"
out="$(GITHUB_ACTIONS=true guards_fail dist.dotfiles "a%b
c" "src/a,b.php" 7)"
expect_eq "github error annotation" "::error file=src/a%2Cb.php,line=7,title=dist.dotfiles::a%25b%0Ac" "$out"
out="$(GITHUB_ACTIONS=true guards_fail dist.size "big")"
expect_eq "github warning annotation" "::warning title=dist.size::big" "$out"
guards_set_rule_level dist.size=off
out="$(guards_fail dist.size "big")"
expect_eq "off rule prints nothing" "" "$out"
guards_fail no.such x >/dev/null 2>&1; expect_eq "unknown rule rejected" "2" "$?"

# --- summary and exit status ------------------------------------------------
setup
guards_rule_register meta.license-file error
guards_rule_register block.asset-deps warn
guards_fail dist.size "big" >/dev/null
guards_pass meta.license-file
guards_summary > "$tmp/s"; expect_eq "warn failure exits 0" "0" "$?"
grep -q -E '^dist\.size +warn +fail$' "$tmp/s" && ok "summary row: warn fail" || error "summary row dist.size: $(cat "$tmp/s")"
grep -q -E '^meta\.license-file +error +pass$' "$tmp/s" && ok "summary row: pass" || error "summary row license: $(cat "$tmp/s")"
grep -q -E '^dist\.dotfiles +error +not run$' "$tmp/s" && ok "summary row: not run" || error "summary row dotfiles: $(cat "$tmp/s")"
grep -q -E '^rule +level +result$' "$tmp/s" && ok "summary header" || error "summary header missing"

guards_fail meta.license-file "no LICENSE" >/dev/null
guards_pass meta.license-file
guards_summary >/dev/null; expect_eq "error failure exits 1 (pass after fail keeps fail)" "1" "$?"

setup
guards_parse_args --rule-level dist.dotfiles=off
guards_fail dist.dotfiles ".env" >/dev/null
guards_summary > "$tmp/s"; expect_eq "off rule failure exits 0" "0" "$?"
grep -q -E '^dist\.dotfiles +off +off$' "$tmp/s" && ok "summary row: off" || error "summary row off: $(cat "$tmp/s")"

setup
guards_parse_args --level warn --rule-level dist.typo=error
guards_fail dist.dotfiles ".env" >/dev/null
guards_summary > "$tmp/s"; expect_eq "--level warn downgrades error rule" "0" "$?"
grep -q 'WARN level set for unknown rule: dist.typo' "$tmp/s" && ok "unknown override named" || error "unknown override not named"

setup
export GITHUB_STEP_SUMMARY="$tmp/step.md"
: > "$GITHUB_STEP_SUMMARY"
guards_fail dist.dotfiles ".env" >/dev/null
guards_summary >/dev/null; expect_eq "error failure exits 1" "1" "$?"
grep -q -F '| rule | level | result |' "$GITHUB_STEP_SUMMARY" && grep -q -F '| `dist.dotfiles` | error | fail |' "$GITHUB_STEP_SUMMARY" \
  && ok "GITHUB_STEP_SUMMARY table" || error "GITHUB_STEP_SUMMARY: $(cat "$GITHUB_STEP_SUMMARY")"
unset GITHUB_STEP_SUMMARY

if [[ $failures -eq 0 ]]; then
  note "all guards tests passed"
  exit 0
fi
note "$failures failure(s)"
exit 1
