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
# A failure prints the output under test, hostile lines included. Shown so
# that none runs as a workflow command in the log of the CI running this test.
error() {
  printf '%s\n' "[guards_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}
ok()    { echo "[guards_test]   ok  $*"; }

# shellcheck source=/dev/null
source ./helpers.sh
shlib_import guards || { echo "[guards_test][ERROR] cannot import guards" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf "$tmp"; fi' EXIT
unset GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_WORKSPACE WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS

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

# --- untrusted text ---------------------------------------------------------
# commands <text>: what a runner would run from the text (see the awk file).
commands() { tr '\r' '\n' <<<"$1" | awk -f tests/fixtures/workflow_commands.awk; }
nl=$'\n'; cr=$'\r'
# .wp-guards.yml comes from the checked repository: its values in an error.
setup
printf 'rules:\n  x##[error]y: warn\n' > "$tmp/h1.yml"
out="$(guards_load_config "$tmp/h1.yml" 2>&1)"; rc=$?
expect_eq "config error: a rule id with ##[" "2:[guards] $tmp/h1.yml:2: invalid rule id 'x##?error]y'" "$rc:$out"
printf 'rules:\n  a\r::error::pwned: warn\n' > "$tmp/h2.yml"
out="$(guards_load_config "$tmp/h2.yml" 2>&1)"; rc=$?
expect_eq "config error: a CR in a rule id" "2:BLOCKS: 0" "$rc:$(commands "$out")"
printf 'level: ##[error]y\n' > "$tmp/h3.yml"
out="$(guards_load_config "$tmp/h3.yml" 2>&1)"; rc=$?
expect_eq "config error: a level with ##[" "2:BLOCKS: 0" "$rc:$(commands "$out")"
printf 'rules:\n  dist.size: a\r::add-mask::z\n' > "$tmp/h4.yml"
out="$(guards_load_config "$tmp/h4.yml" 2>&1)"; rc=$?
expect_eq "config error: a CR in a rule level" "2:BLOCKS: 0" "$rc:$(commands "$out")"
out="$(guards_parse_args --rule-level "##[error]x=warn" 2>&1)"; rc=$?
expect_eq "argument error: a rule id with ##[" "2:BLOCKS: 0" "$rc:$(commands "$out")"
setup
out="$(guards_fail dist.dotfiles "m${nl}::error::pwned ##[error]y" "f${cr}::add-mask::x${nl}g" "7${nl}::z")"
expect_eq "plain: one line, control characters as ?, ##[ broken" \
  "ERROR [dist.dotfiles] f?::add-mask::x?g:7?::z: m?::error::pwned ##?error]y" "$out"
expect_eq "plain: no workflow command" "BLOCKS: 0" "$(commands "$out")"
out="$(guards_fail dist.dotfiles "caf$(printf '\303\251') 100% [ok] ## a::b" "src/a b.php" 7)"
expect_eq "plain: other text is unchanged" "ERROR [dist.dotfiles] src/a b.php:7: caf$(printf '\303\251') 100% [ok] ## a::b" "$out"

expect_eq "guards_clean: control, non-ASCII, :: and ##[" "a:?b ##?error]x???" "$(guards_clean "a::b ##[error]x${nl}$(printf '\303\251')")"
expect_eq "guards_clean: ::: and ##[##[" ":?: ##?##?" "$(guards_clean ":::  ##[##[" | tr -s ' ')"
expect_eq "guards_clean: default 80 characters" "80" "$(guards_clean "$(printf 'x%.0s' 1 2 3 4 5 6 7 8 9 0)$(printf 'yyyyyyyyyy%.0s' 1 2 3 4 5 6 7 8 9 0)" | wc -c | tr -d ' ')"
expect_eq "guards_clean: max" "abc" "$(guards_clean abcdef 3)"
expect_eq "guards_clean: 0 is no limit" "110" "$(guards_clean "$(printf 'x%.0s' 1 2 3 4 5 6 7 8 9 0)$(printf 'yyyyyyyyyy%.0s' 1 2 3 4 5 6 7 8 9 0)" 0 | wc -c | tr -d ' ')"
expect_eq "guards_clean: a bad max is the default" "80" "$(guards_clean "$(printf 'yyyyyyyyyy%.0s' 1 2 3 4 5 6 7 8 9 0)" x | wc -c | tr -d ' ')"
expect_eq "guards_clean: empty" "" "$(guards_clean "")"
# A cut must not put back what was broken: ':?' is cut, never ':' + ':'.
expect_eq "guards_clean: cut after the replacement" "a:" "$(guards_clean "a::b" 2)"

# Every shape of command, a CR-split line, no final newline.
printf '::error::pwned\n##[error]x\n  ::add-mask::indented\nok\r::warning::after a CR\n::notice::no final newline' > "$tmp/hostile.log"
out="$(guards_log_untrusted tool "$tmp/hostile.log" 2>&1; echo "next line")"
expect_eq "log, no GITHUB_ACTIONS: prefix on every line, ##[ broken, final newline added" \
  "tool: ::error::pwned${nl}tool: ##?error]x${nl}tool:   ::add-mask::indented${nl}tool: ok${nl}tool: ::warning::after a CR${nl}tool: ::notice::no final newline${nl}next line" "$out"
expect_eq "log, no GITHUB_ACTIONS: no workflow command" "BLOCKS: 0" "$(commands "$out")"
expect_eq "log: nothing on stdout" "" "$(guards_log_untrusted tool "$tmp/hostile.log" 2>/dev/null)"
out="$(GITHUB_ACTIONS=true guards_log_untrusted tool "$tmp/hostile.log" 2>&1; echo "::notice::ours")"
expect_eq "log, CI: one closed block, and the next command runs" "COMMAND: ::notice::ours${nl}BLOCKS: 1" "$(commands "$out")"
tok="$(sed -n 's/^::stop-commands:://p' <<<"$out")"
[[ "$tok" =~ ^[0-9a-f]{32}$ ]] && ok "log, CI: a 32 hex digit token" || error "log, CI: token [$tok]"
if grep -Fx "::$tok::" <<<"$out" >/dev/null; then ok "log, CI: the resume token is a line of its own"; else error "log, CI: no resume line in: $out"; fi
tok2="$(GITHUB_ACTIONS=true guards_log_untrusted tool "$tmp/hostile.log" 2>&1 | sed -n 's/^::stop-commands:://p')"
[[ -n "$tok2" && "$tok" != "$tok2" ]] && ok "log, CI: a new token per call" || error "log, CI: token reused: $tok"
# A log that names the resume line it expects cannot guess the token.
printf '::%s::\n::error::pwned\n' "$tok" > "$tmp/guess.log"
out="$(GITHUB_ACTIONS=true guards_log_untrusted tool "$tmp/guess.log" 2>&1)"
expect_eq "log, CI: an old token in the log ends nothing" "BLOCKS: 1" "$(commands "$out")"
: > "$tmp/empty.log"
out="$(GITHUB_ACTIONS=true guards_log_untrusted tool "$tmp/empty.log" "$tmp/no-such.log" 2>&1)"; rc=$?
expect_eq "log: empty and missing files print nothing" "0:" "$rc:$out"
out="$(GITHUB_ACTIONS=true guards_log_untrusted tool "$tmp/empty.log" "$tmp/hostile.log" "$tmp/guess.log" 2>&1)"
expect_eq "log: several files in one block" "BLOCKS: 1" "$(commands "$out")"
if grep -Fx "tool: ::notice::no final newline" <<<"$out" >/dev/null; then ok "log: a file without a final newline is not glued to the next"; else error "log: files glued: $out"; fi
for bad in "" "::x" "a/b" "a&b" "-n" "a${nl}b"; do
  out="$(guards_log_untrusted "$bad" "$tmp/hostile.log" 2>&1)"; rc=$?
  if [[ $rc -eq 2 && "$out" != *pwned* ]]; then ok "log: bad prefix [$(guards_clean "$bad")] refused"; else error "log: bad prefix [$bad]: rc $rc: $out"; fi
done
# set -e and pipefail in the caller: an unreadable log is no reason to exit.
out="$(set -euo pipefail; guards_log_untrusted tool "$tmp/no-such.log" 2>&1; GITHUB_ACTIONS=true guards_log_untrusted tool "$tmp/hostile.log" >/dev/null 2>&1; echo survived)"
expect_eq "log: returns 0 under set -e" "survived" "$out"

# --- guards_run_untrusted ---------------------------------------------------
# The stand-in prints every shape of command, a CR-split line, a CRLF line, a
# line on stderr and no final newline; it exits with HOSTILE_RC.
hostile="$root_dir/tests/fixtures/hostile_tool.sh"
want_lines="tool: ::error::pwned${nl}tool: ##?error]x${nl}tool:   ::add-mask::indented${nl}tool: ok${nl}tool: ::warning::after a CR${nl}tool: windows line${nl}tool: ::debug::on stderr${nl}tool: ::notice::no final newline"
out="$(guards_run_untrusted tool bash "$hostile" 2>&1; echo "rc=$?")"
expect_eq "run, no GITHUB_ACTIONS: prefix on every line, ##[ broken, CRLF as one line end, final newline added" \
  "${want_lines}${nl}rc=0" "$out"
expect_eq "run, no GITHUB_ACTIONS: no workflow command" "BLOCKS: 0" "$(commands "$out")"
expect_eq "run: nothing on stdout" "" "$(guards_run_untrusted tool bash "$hostile" 2>/dev/null)"
out="$(GITHUB_ACTIONS=true guards_run_untrusted tool bash "$hostile" 2>&1; echo "::notice::ours")"
expect_eq "run, CI: one closed block, and the next command runs" "COMMAND: ::notice::ours${nl}BLOCKS: 1" "$(commands "$out")"
tok="$(sed -n 's/^::stop-commands:://p' <<<"$out")"
[[ "$tok" =~ ^[0-9a-f]{32}$ ]] && ok "run, CI: a 32 hex digit token" || error "run, CI: token [$tok]"
if grep -Fx "::$tok::" <<<"$out" >/dev/null; then ok "run, CI: the resume token is a line of its own"; else error "run, CI: no resume line in: $out"; fi
out="$(GITHUB_ACTIONS=true guards_run_untrusted tool true 2>&1; echo "rc=$?")"
expect_eq "run, CI: a silent command prints nothing, no block" "rc=0" "$out"

# The exit code is the command's: with and without errexit and pipefail in the
# caller, as a plain call and behind ||. No `case` inside $(...): bash 3.2
# reads its ')' as the end of the substitution.
for opts in "set -euo pipefail" "set -eu; set +o pipefail" "set +e; set -o pipefail" "set +e; set +o pipefail"; do
  out="$(eval "$opts"; rc=0; HOSTILE_RC=7 guards_run_untrusted tool bash "$hostile" 2>/dev/null || rc=$?; echo "rc=$rc"; if [[ "$-" == *e* ]]; then echo e-on; else echo e-off; fi)"
  case "$opts" in *"set -e"*) want_e=e-on ;; *) want_e=e-off ;; esac
  expect_eq "run: exit code kept, errexit as before ($opts)" "rc=7${nl}${want_e}" "$out"
done
out="$(set -euo pipefail; HOSTILE_RC=7 guards_run_untrusted tool bash "$hostile" 2>/dev/null; echo "not reached")"; rc=$?
expect_eq "run: a plain call under set -e ends the caller with the command's code" "7:" "$rc:$out"
# shellcheck disable=SC2317  # called through guards_run_untrusted
two_steps() { false; echo "second step"; }
out="$(set -e; guards_run_untrusted tool two_steps 2>&1; echo "not reached")"; rc=$?
expect_eq "run: a function stops at its first failure under set -e" "1:" "$rc:$out"
out="$(set +e; guards_run_untrusted tool two_steps 2>&1; echo "rc=$?")"
expect_eq "run: and runs on without it" "tool: second step${nl}rc=0" "$out"
out="$(guards_run_untrusted tool no-such-command-sh335 2>/dev/null; echo "rc=$?")"
expect_eq "run: a missing command is 127" "rc=127" "$out"
out="$(printf 'from stdin\n' | guards_run_untrusted tool cat 2>&1)"
expect_eq "run: stdin reaches the command" "tool: from stdin" "$out"

# The call returns when the command does, not when a process it left behind
# closes the pipe (`server & run-tests`).
# shellcheck disable=SC2317  # called through guards_run_untrusted
leaves_child() { sleep 60 & echo "$!" > "$tmp/child.pid"; echo "started"; }
SECONDS=0
guards_run_untrusted tool leaves_child 2> "$tmp/child.err"; rc=$?
took=$SECONDS
kill "$(cat "$tmp/child.pid")" 2>/dev/null
if [[ $rc -eq 0 && $took -lt 30 ]]; then ok "run: does not wait for a background process of the command (${took}s)"; else error "run: rc $rc after ${took}s with a background process"; fi
expect_eq "run: and prints what the command printed" "tool: started" "$(cat "$tmp/child.err")"
# The line that tells the reader the command ended is never printed, and it
# costs no empty line and eats none.
# shellcheck disable=SC2317  # called through guards_run_untrusted
blank_lines() { printf 'a\n\nb\n\n\n'; }
expect_eq "run: empty lines are kept, none added" "tool: a${nl}tool: ${nl}tool: b${nl}tool: ${nl}tool: " "$(guards_run_untrusted tool blank_lines 2>&1)"
for opts in "set -euo pipefail" "set +e"; do
  out="$( (eval "$opts"; HOSTILE_RC=7 guards_run_untrusted tool bash "$hostile"; HOSTILE_RC=7 guards_run_untrusted --keep-stdout tool bash "$hostile" >/dev/null) 2>&1 )"
  stray="$(grep -v '^tool: ' <<<"$out" || true)"
  if [[ -n "$out" && -z "$stray" ]]; then
    ok "run: the end line is not printed, with a failing command ($opts)"
  else
    error "run: a line without the prefix ($opts): [$stray] in: $out"
  fi
done

# --keep-stdout: stdout byte for byte, stderr as inert text.
bash "$hostile" > "$tmp/raw.out" 2>/dev/null
HOSTILE_RC=3 guards_run_untrusted --keep-stdout tool bash "$hostile" > "$tmp/kept.out" 2> "$tmp/kept.err"; rc=$?
expect_eq "run --keep-stdout: exit code kept" "3" "$rc"
if cmp -s "$tmp/raw.out" "$tmp/kept.out"; then ok "run --keep-stdout: stdout is unchanged"; else error "run --keep-stdout: stdout changed: $(cat "$tmp/kept.out")"; fi
expect_eq "run --keep-stdout: stderr is prefixed" "tool: ::debug::on stderr" "$(cat "$tmp/kept.err")"
out="$(GITHUB_ACTIONS=true guards_run_untrusted --keep-stdout tool bash "$hostile" 2>&1 >/dev/null)"
expect_eq "run --keep-stdout, CI: stderr in one closed block" "BLOCKS: 1" "$(commands "$out")"

for bad in "" "::x" "a/b" "-n" "a${nl}b"; do
  out="$(guards_run_untrusted "$bad" bash "$hostile" 2>&1)"; rc=$?
  if [[ $rc -eq 2 && "$out" != *pwned* ]]; then ok "run: bad prefix [$(guards_clean "$bad")] refused"; else error "run: bad prefix [$bad]: rc $rc: $out"; fi
done
out="$(guards_run_untrusted tool 2>&1)"; rc=$?
expect_eq "run: no command is 2" "2" "$rc"

# Live: the first line is in the log while the command still runs. The command
# waits for a file the test creates only after it saw that line.
# shellcheck disable=SC2317  # called through guards_run_untrusted
slow_tool() { echo "first line"; local n=0; while [[ ! -e "$tmp/go" && $n -lt 300 ]]; do sleep 0.1; n=$((n + 1)); done; echo "second line"; }
: > "$tmp/live.log"
guards_run_untrusted tool slow_tool 2> "$tmp/live.log" &
live_pid=$!
seen=no
for _ in $(seq 1 100); do
  if grep -Fx "tool: first line" "$tmp/live.log" >/dev/null 2>&1; then seen=yes; break; fi
  sleep 0.1
done
early="$(cat "$tmp/live.log")"
: > "$tmp/go"
wait "$live_pid"
if [[ "$seen" == yes && "$early" != *"second line"* ]]; then ok "run: output is printed while the command runs"; else error "run: not live: seen=$seen early=[$early]"; fi
expect_eq "run: and the rest follows" "tool: first line${nl}tool: second line" "$(cat "$tmp/live.log")"

# --- guards_clean_e ---------------------------------------------------------
# echo -e, as log_info prints: an escape in the value must stay text.
# shellcheck disable=SC2028  # the escapes are the test input
out="$(echo -e "[INFO] $(guards_clean_e 'v\n\x3a\x3aerror\x3a\x3apwned \x23\x23[error]x \0043\0043[e]')")"
expect_eq "clean_e: echo -e prints the escapes as text" '[INFO] v\n\x3a\x3aerror\x3a\x3apwned \x23\x23[error]x \0043\0043[e]' "$out"
expect_eq "clean_e: no workflow command through echo -e" "BLOCKS: 0" "$(commands "$out")"
expect_eq "clean_e: cleans like guards_clean" 'a:?b ##?x? c\\d' "$(guards_clean_e "a::b ##[x${nl} c\\d")"
expect_eq "clean_e: max counts before the doubling" 'ab\\' "$(guards_clean_e 'ab\cd' 3)"
expect_eq "clean_e: empty" "" "$(guards_clean_e "")"

# --- guards_typed_e ---------------------------------------------------------
# shellcheck disable=SC2028  # the escapes are the test input
out="$(echo -e "[INFO] Running: $(guards_typed_e 'printf "a\nb\x41" C:\new\\')")"
expect_eq "typed_e: echo -e prints a command as typed" '[INFO] Running: printf "a\nb\x41" C:\new\\' "$out"
expect_eq "typed_e: nothing else changes" "a::b ##[c]${nl}d" "$(guards_typed_e "a::b ##[c]${nl}d")"
expect_eq "typed_e: a final newline is kept" "a${nl}x" "$(guards_typed_e "a${nl}"; echo x)"
expect_eq "typed_e: empty" "" "$(guards_typed_e "")"

# A CRLF log: one line per line, no empty line in between.
printf 'one\r\ntwo\r\n' > "$tmp/crlf.log"
expect_eq "log: CRLF is one line end" "tool: one${nl}tool: two" "$(guards_log_untrusted tool "$tmp/crlf.log" 2>&1)"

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

# --- guards_require_value ---------------------------------------------------
guards_require_value --dir x; expect_eq "require_value: a value" "0" "$?"
guards_require_value --dir ""; expect_eq "require_value: an empty value is a value" "0" "$?"
guards_require_value --dir a-b; expect_eq "require_value: '-' inside a value" "0" "$?"
out="$(guards_require_value --dir 2>&1)"; rc=$?
expect_eq "require_value: no value is 2" "2" "$rc"
expect_eq "require_value: no value, message" "guards_test.sh: --dir needs a value" "$out"
for v in --help -h -x - --; do
  out="$(guards_require_value --dir "$v" 2>&1)"; rc=$?
  expect_eq "require_value: '$v' is 2" "2" "$rc"
  expect_eq "require_value: '$v', message" "guards_test.sh: --dir needs a value, and '$v' starts with '-'" "$out"
done
out="$(guards_require_value --dir $'-x\n::error::pwned' 2>&1)"
expect_eq "require_value: the refused value is cleaned" "guards_test.sh: --dir needs a value, and '-x?:?error:?pwned' starts with '-'" "$out"
setup
out="$(guards_parse_args --config -x.yml 2>&1)"; rc=$?
expect_eq "parse_args: --config -x.yml is 2" "2" "$rc"
expect_eq "parse_args: --config -x.yml, message" "guards_test.sh: --config needs a value, and '-x.yml' starts with '-'" "$out"
printf 'level: off\n' > "$tmp/-dash.yml"
( cd "$tmp" && guards_parse_args --config=-dash.yml && [[ "$(guards_level dist.size)" == off ]] ) \
  && ok "parse_args: --config=FILE takes a name that starts with '-'" || error "parse_args: --config=-dash.yml was not read"

# --- guards_file_prefix, guards_repo_file -----------------------------------
mkdir -p "$tmp/repo/plugins/my-plugin" "$tmp/other" "$tmp/repo-2"
ln -s "$tmp/repo" "$tmp/repo-link"
plug="$tmp/repo/plugins/my-plugin"
setup
expect_eq "file_prefix: no root named" "" "$(guards_file_prefix "$plug")"
expect_eq "file_prefix: the current directory is no root" "" "$(cd "$tmp/repo" && guards_file_prefix "$plug")"
expect_eq "file_prefix: a fallback root" "plugins/my-plugin" "$(guards_file_prefix "$plug" "$tmp/repo")"
expect_eq "file_prefix: the first fallback root that holds it" "repo/plugins/my-plugin" "$(guards_file_prefix "$plug" "$tmp/other" "$tmp" "$tmp/repo")"
expect_eq "file_prefix: under GITHUB_WORKSPACE" "plugins/my-plugin" "$(GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix "$plug")"
expect_eq "file_prefix: GITHUB_WORKSPACE with a final slash" "plugins/my-plugin" "$(GITHUB_WORKSPACE="$tmp/repo/" guards_file_prefix "$plug/")"
expect_eq "file_prefix: the directory is GITHUB_WORKSPACE" "" "$(GITHUB_WORKSPACE="$plug" guards_file_prefix "$plug" "$tmp")"
expect_eq "file_prefix: GITHUB_WORKSPACE before a fallback root" "plugins/my-plugin" "$(GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix "$plug" "$tmp")"
expect_eq "file_prefix: outside GITHUB_WORKSPACE, a fallback root" "repo/plugins/my-plugin" "$(GITHUB_WORKSPACE="$tmp/other" guards_file_prefix "$plug" "$tmp")"
expect_eq "file_prefix: outside every root" "" "$(GITHUB_WORKSPACE="$tmp/other" guards_file_prefix "$plug" "$tmp/repo-2")"
expect_eq "file_prefix: a root that is only a name prefix" "" "$(GITHUB_WORKSPACE="$tmp/repo/plugins/my" guards_file_prefix "$plug")"
expect_eq "file_prefix: repo-2 is not in repo" "" "$(GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix "$tmp/repo-2")"
expect_eq "file_prefix: GITHUB_WORKSPACE through a symlink" "plugins/my-plugin" "$(GITHUB_WORKSPACE="$tmp/repo-link" guards_file_prefix "$plug")"
expect_eq "file_prefix: the directory through a symlink" "plugins/my-plugin" "$(GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix "$tmp/repo-link/plugins/my-plugin")"
expect_eq "file_prefix: a relative directory" "plugins/my-plugin" "$(cd "$tmp/repo" && GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix plugins/my-plugin)"
expect_eq "file_prefix: a relative GITHUB_WORKSPACE is no root" "" "$(cd "$tmp" && GITHUB_WORKSPACE=repo guards_file_prefix "$plug")"
expect_eq "file_prefix: a directory that is not there yet" "plugins/new" "$(GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix "$tmp/repo/plugins/new")"
expect_eq "file_prefix: / as the root" "${plug#/}" "$(GITHUB_WORKSPACE=/ guards_file_prefix "$plug")"
guards_file_prefix "" 2>/dev/null; expect_eq "file_prefix: no directory is 2" "2" "$?"
guards_set_repo_root "$tmp/no-such-dir" 2>/dev/null; expect_eq "set_repo_root: a missing directory is 2" "2" "$?"
guards_set_repo_root "" 2>/dev/null; expect_eq "set_repo_root: empty is 2" "2" "$?"
guards_set_repo_root "$tmp"; expect_eq "set_repo_root: a directory" "0" "$?"
expect_eq "file_prefix: --repo-root beats GITHUB_WORKSPACE" "repo/plugins/my-plugin" "$(GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix "$plug")"
guards_set_repo_root "$tmp/other"
out="$(GITHUB_WORKSPACE="$tmp/repo" guards_file_prefix "$plug" "$tmp" 2>&1)"; rc=$?
expect_eq "file_prefix: outside --repo-root is 2, whatever else holds it" "2" "$rc"
case "$out" in *"--repo-root $tmp/other does not hold $plug"*) ok "file_prefix: outside --repo-root, message" ;; *) error "file_prefix: outside --repo-root: $out" ;; esac
( cd "$tmp" && guards_set_repo_root repo && [[ "$(cd / && guards_file_prefix "$plug")" == plugins/my-plugin ]] ) \
  && ok "set_repo_root: a relative directory is kept absolute" || error "set_repo_root: relative directory"
guards_reset
expect_eq "reset forgets --repo-root" "" "$(guards_file_prefix "$plug")"

expect_eq "repo_file: prefix and path" "plugins/my-plugin/readme.txt" "$(guards_repo_file plugins/my-plugin readme.txt)"
expect_eq "repo_file: no prefix: unchanged" "./a/../readme.txt" "$(guards_repo_file "" ./a/../readme.txt)"
expect_eq "repo_file: an absolute path: unchanged" "/x/readme.txt" "$(guards_repo_file plugins/my-plugin /x/readme.txt)"
expect_eq "repo_file: an empty path stays empty" "" "$(guards_repo_file plugins/my-plugin "")"
expect_eq "repo_file: ./ is dropped" "plugins/my-plugin/includes/a.php" "$(guards_repo_file plugins/my-plugin ./includes//a.php)"
expect_eq "repo_file: .. leaves the plugin" "plugins/CHANGELOG.md" "$(guards_repo_file plugins/my-plugin ../CHANGELOG.md)"
expect_eq "repo_file: .. to the root" "CHANGELOG.md" "$(guards_repo_file plugins/my-plugin ../../CHANGELOG.md)"
expect_eq "repo_file: .. above the root is kept" "../CHANGELOG.md" "$(guards_repo_file my-plugin ../../CHANGELOG.md)"
expect_eq "repo_file: a name with a space and a newline" $'my dir/a\nb c.php' "$(guards_repo_file "my dir" $'a\nb c.php')"
expect_eq "repo_file: the plugin directory itself" "plugins" "$(guards_repo_file plugins/my-plugin ..)"
expect_eq "repo_file: the root itself" "." "$(guards_repo_file my-plugin ..)"

if [[ $failures -eq 0 ]]; then
  note "all guards tests passed"
  exit 0
fi
note "$failures failure(s)"
exit 1
