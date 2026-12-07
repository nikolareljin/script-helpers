#!/usr/bin/env bash
# SCRIPT: safe_rm_test.sh
# DESCRIPTION: Tests lib/safe_rm.sh: safe_rm_rf refuses an empty path, "/", and with --under a path outside the parent, removes nothing when one target is refused, and removes valid paths.
# USAGE: bash tests/safe_rm_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/safe_rm_test.sh
# ----------------------------------------------------
#
# Every refusal case runs with rm replaced by a function that only records its
# arguments: a regression must fail this test, not remove anything.
set -uo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")"/.. && pwd)"
cd "$root_dir" || exit 1

failures=0
error() { echo "[safe_rm_test][ERROR] $*" >&2; failures=$((failures+1)); }
ok()    { echo "[safe_rm_test]   ok  $*"; }

# shellcheck source=/dev/null
source ./helpers.sh
shlib_import safe_rm || { echo "[safe_rm_test][ERROR] cannot import safe_rm" >&2; exit 1; }
declare -F safe_rm_rf >/dev/null || { echo "[safe_rm_test][ERROR] safe_rm_rf is not defined" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/safe-rm-test.XXXXXX")" && [[ -n "$tmp" && -d "$tmp" ]] || { echo "[safe_rm_test][ERROR] no temp directory" >&2; exit 1; }
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" && -n "${tmp//\//}" ]]; then command rm -rf -- "$tmp"; fi' EXIT

# refused <label> <args...>: safe_rm_rf must return 2, call rm for nothing and
# say why on stderr.
refused() {
  local label="$1" rc=0 called; shift
  : > "$tmp/rm.log"
  (
    rm() { printf '%s\n' "$*" >> "$tmp/rm.log"; }
    safe_rm_rf "$@"
  ) >"$tmp/out" 2>"$tmp/err" || rc=$?
  called="$(cat "$tmp/rm.log")"
  if [[ "$rc" -ne 2 ]]; then error "$label: expected exit 2, got $rc"
  elif [[ -n "$called" ]]; then error "$label: rm was called: $called"
  elif [[ ! -s "$tmp/err" ]]; then error "$label: nothing on stderr"
  elif [[ -s "$tmp/out" ]]; then error "$label: wrote to stdout"
  else ok "$label"; fi
}

mkdir -p "$tmp/base/keep" "$tmp/basement/x"

refused "no arguments"
refused "empty path" ""
refused "root" /
refused "double slash" //
refused "empty path after a valid one" "$tmp/base/keep" ""
refused "root after a valid one" "$tmp/base/keep" /
refused "--under without a directory" --under
refused "--under without a path" --under "$tmp/base"
refused "--under an empty parent" --under "" "$tmp/base/keep"
refused "--under /" --under / "$tmp/base/keep"
refused "--under: the parent itself" --under "$tmp/base" "$tmp/base"
refused "--under: the parent with a trailing slash" --under "$tmp/base" "$tmp/base/"
refused "--under: a sibling with the same prefix" --under "$tmp/base" "$tmp/basement/x"
refused "--under: .. component" --under "$tmp/base" "$tmp/base/keep/../../basement"
refused "--under: ends in .." --under "$tmp/base" "$tmp/base/.."
refused "--under: ends in ." --under "$tmp/base" "$tmp/base/."
refused "--under: empty path" --under "$tmp/base" ""
refused "--under: one path outside" --under "$tmp/base" "$tmp/base/keep" "$tmp/basement"

if [[ -d "$tmp/base/keep" && -d "$tmp/basement/x" ]]; then ok "refusals removed nothing"; else error "a refusal removed a directory"; fi

# The message stays on one line: a path with a newline cannot start a line of
# its own (a "::error::" there would be a workflow command in CI).
rc=0; ( rm() { :; }; safe_rm_rf --under "$tmp/base" $'/x\n::error::y' ) 2>"$tmp/err" || rc=$?
if [[ "$rc" -eq 2 && "$(wc -l < "$tmp/err" | tr -d ' ')" == 1 ]]; then ok "refusal message is one line"; else error "refusal message: rc=$rc, $(cat "$tmp/err")"; fi

# --- valid paths are removed -------------------------------------------------
mkdir -p "$tmp/a/sub" "$tmp/b c" "$tmp/-dash"; : > "$tmp/a/sub/f"; : > "$tmp/file"
rc=0; safe_rm_rf "$tmp/a" "$tmp/b c" "$tmp/-dash" "$tmp/file" "$tmp/absent" 2>"$tmp/err" || rc=$?
if [[ "$rc" -eq 0 && ! -e "$tmp/a" && ! -e "$tmp/b c" && ! -e "$tmp/-dash" && ! -e "$tmp/file" && ! -s "$tmp/err" ]]; then
  ok "valid paths removed, an absent one is not an error"
else
  error "valid paths: rc=$rc, left: $(ls "$tmp"), stderr: $(cat "$tmp/err")"
fi

mkdir -p "$tmp/base/one" "$tmp/base/two/deep"
rc=0; safe_rm_rf --under "$tmp/base/" "$tmp/base/one" "$tmp/base/two/" 2>"$tmp/err" || rc=$?
if [[ "$rc" -eq 0 && ! -e "$tmp/base/one" && ! -e "$tmp/base/two" && -d "$tmp/base/keep" && ! -s "$tmp/err" ]]; then
  ok "--under removes paths below the parent"
else
  error "--under: rc=$rc, left: $(ls "$tmp/base"), stderr: $(cat "$tmp/err")"
fi

# Works under set -e and set -u, and the exit code of rm is returned.
rc=0; out="$(set -euo pipefail; rm() { return 7; }; safe_rm_rf "$tmp/base/keep" || echo "rc=$?")" || rc=$?
if [[ "$out" == "rc=7" ]]; then ok "the exit code of rm is returned"; else error "exit code of rm: got '$out' ($rc)"; fi

if [[ "$failures" -gt 0 ]]; then
  echo "[safe_rm_test] $failures failure(s)" >&2
  exit 1
fi
echo "[safe_rm_test] all passed"
