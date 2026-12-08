#!/usr/bin/env bash
# SCRIPT: wp_guard_args_test.sh
# DESCRIPTION: Tests the option handling of every scripts/ci_wp_*.sh and of scripts/wp_version_bump.sh: help only as the first argument, and no option value that starts with '-'.
# USAGE: bash tests/wp_guard_args_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/wp_guard_args_test.sh
# ----------------------------------------------------
#
# The options come from each script's PARAMETERS header, so a new option or a
# new ci_wp_*.sh is covered without a change here. Every case ends in the
# option loop. Should a script get past it, the tools that start containers,
# fetch or build are stand-ins that fail, so nothing runs and nothing is
# downloaded.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

failures=0
note()  { echo "[wp_guard_args_test] $*"; }
error() {
  printf '%s\n' "[wp_guard_args_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}

# shellcheck source=/dev/null
source ./helpers.sh
shlib_import safe_rm || { error "cannot import safe_rm"; exit 1; }

BASH_BIN="$(command -v bash)"
tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then safe_rm_rf "$tmp"; fi' EXIT
unset CI GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_OUTPUT GITHUB_WORKSPACE WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
mkdir "$tmp/stub" "$tmp/cwd"
# Colons, not spaces: scripts/local_test_bash32.sh reads a tool name followed
# by a space as a tool this test needs, and would skip it where one is missing.
STUBS="docker:git:wp:composer:npm:npx:curl:wget:svn:rsync:zip:unzip:php:mysql:mysqladmin"
while [[ -n "$STUBS" ]]; do
  t="${STUBS%%:*}"
  if [[ "$STUBS" == *:* ]]; then STUBS="${STUBS#*:}"; else STUBS=""; fi
  printf '#!/bin/sh\necho "stand-in: %s was reached" >&2\nexit 97\n' "$t" > "$tmp/stub/$t"
  chmod +x "$tmp/stub/$t"
done
STUB_PATH="$tmp/stub:$PATH"
# An empty directory: no .wp-guards.yml of the caller is read.
cd "$tmp/cwd" || exit 1

# Options whose value is a password, which may start with '-'.
FREE="ci_wp_phpunit.sh:--db-password ci_wp_plugin_check.sh:--db-password
ci_wp_plugin_check.sh:--admin-password"
is_free() { case " $(printf '%s' "$FREE" | tr '\n' ' ') " in *" $1:$2 "*) return 0 ;; esac; return 1; }

run() { out="$(PATH="$STUB_PATH" "$BASH_BIN" "$script" "$@" 2>&1)"; rc=$?; }
expect() {       # <rc> <grep -E pattern> <label>
  if [[ "$rc" -eq "$1" ]] && grep -E -- "$2" <<<"$out" >/dev/null && ! grep -F 'stand-in: ' <<<"$out" >/dev/null; then
    note "ok: $3"
  else
    error "$3: want exit $1 and /$2/, got exit $rc:"$'\n'"$out"
  fi
}
lacks() {        # <grep -E pattern> <label>
  if grep -E -- "$1" <<<"$out" >/dev/null; then error "$2: /$1/ in the output:"$'\n'"$out"; else note "ok: $2"; fi
}

DASH="needs a value, and '.*' starts with '-'"
NOT_FIRST="is read only as the first argument"
seen=0

for script in "$ROOT_DIR"/scripts/ci_wp_*.sh "$ROOT_DIR/scripts/wp_version_bump.sh"; do
  name="${script##*/}"
  [[ -f "$script" ]] || { error "$script is missing"; continue; }
  seen=$((seen + 1))

  # Options that take a value, as the header lists them: "#   --name <value>".
  opts=()
  while IFS= read -r o; do opts+=("$o"); done < <(
    sed -n '/^# PARAMETERS:/,/^# EXIT_CODES:/p' "$script" | sed -n 's/^#   \(--[a-z0-9-]*\) <.*/\1/p')
  if [[ ${#opts[@]} -eq 0 ]]; then error "$name: no option with a value in the header"; continue; fi

  # -------------------------------------------------- help, first argument
  for h in --help -h; do
    run "$h"
    expect 0 "Usage: scripts/$name" "$name: $h as the first argument prints help"
    run "$h" --bogus
    expect 0 "Usage: scripts/$name" "$name: $h first, with more arguments, prints help"
  done

  # ------------------------------------------- a value that starts with '-'
  # Arguments after the refused pair. They are never read; a script that
  # took the pair as a value would read them, and then works in $tmp and
  # stops at the missing directory, not in its default /tmp directories.
  safe=()
  case "$name" in
    ci_wp_phpunit.sh) safe=(--wp-tests-dir "$tmp/safe/lib" --wp-core-dir "$tmp/safe/core" --workdir "$tmp/safe/none") ;;
    ci_wp_build.sh) safe=(--workdir "$tmp/safe/none" --out-dir "$tmp/safe/out") ;;
  esac
  first=""
  for o in "${opts[@]}"; do
    if is_free "$name" "$o"; then
      # The value is taken: the next argument is then the misplaced --help.
      run "$o" -x --help
      expect 2 "--help $NOT_FIRST" "$name: $o takes a value that starts with '-'"
      continue
    fi
    case "$o" in
      --level) want="invalid level" ;;
      --rule-level) want="expected id=level" ;;
      *) want="$o $DASH" ;;
    esac
    for v in --help -x; do
      run "$o" "$v" "${safe[@]+"${safe[@]}"}"
      expect 2 "$want" "$name: $o $v is exit 2"
      lacks "Usage: scripts/" "$name: $o $v prints no help"
    done
    case "$o" in --level|--rule-level|--config|--repo-root) ;; *) [[ -n "$first" ]] || first="$o" ;; esac
  done
  if [[ -z "$first" ]]; then error "$name: no plain option with a value"; continue; fi

  # -------------------------------------------- help, not the first argument
  for h in --help -h; do
    run "$first" x "$h"
    expect 2 "$h $NOT_FIRST" "$name: $h after $first x is exit 2"
    lacks "Usage: scripts/" "$name: $h after $first x prints no help"
  done
  # An empty value is a value.
  run "$first" "" --help
  expect 2 "--help $NOT_FIRST" "$name: $first '' is a value"
  run "$first"
  expect 2 "$first needs a value" "$name: $first as the last argument is exit 2"

  # Only the password options use require_value, which lets '-' through.
  lax="$(grep -c '[^_]require_value "\$@"' "$script" || true)"
  n=0; for o in "${opts[@]}"; do if is_free "$name" "$o"; then n=$((n + 1)); fi; done
  if [[ "$lax" == "$n" ]]; then
    note "ok: $name: require_value only for the $n password option(s)"
  else
    error "$name: $lax option(s) use require_value, $n are listed as passwords"
  fi
done

if [[ $seen -lt 10 ]]; then error "only $seen script(s) checked, expected at least 10"; fi

if [[ $failures -gt 0 ]]; then
  echo "[wp_guard_args_test] $failures failure(s)" >&2
  exit 1
fi
echo "[wp_guard_args_test] all passed"
