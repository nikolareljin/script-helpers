#!/usr/bin/env bash
# SCRIPT: ci_untrusted_output_test.sh
# DESCRIPTION: Tests that the ci_* stack scripts print no tool output as a GitHub workflow command.
# USAGE: bash tests/ci_untrusted_output_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_untrusted_output_test.sh
# ----------------------------------------------------
#
# One case per script and mode. The tool the script runs (docker, flutter,
# gradlew, the test command) is tests/fixtures/hostile_tool.sh: every shape of
# workflow command, a CR-split line, a CRLF line, a line on stderr and no final
# newline. tests/fixtures/workflow_commands.awk reads the log as a runner does.
set -uo pipefail
unset CI GITHUB_ACTIONS
export PREFLIGHT_NO_INSTALL=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

failures=0
note()  { echo "[ci_untrusted_output_test] $*"; }
error() { echo "[ci_untrusted_output_test][ERROR] $*" >&2; failures=$((failures+1)); }

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf -- "$tmp"; fi' EXIT

hostile="$ROOT_DIR/tests/fixtures/hostile_tool.sh"
# An empty home: the scripts make cache directories there, and `bash -lc`
# reads its profile.
export HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache"
proj="$tmp/proj"
mkdir -p "$HOME" "$proj" "$tmp/d" "$tmp/h" "$tmp/pyproject"
: > "$tmp/pyproject/pyproject.toml"
# The hostile tool as docker ($tmp/d), as the host tools ($tmp/h) and as gradlew.
cp "$hostile" "$tmp/d/docker"
for name in go npm flutter python php xcrun pip-audit safety bandit; do cp "$hostile" "$tmp/h/$name"; done
cp "$hostile" "$proj/gradlew"
chmod +x "$tmp/d/docker" "$tmp/h"/* "$proj/gradlew"
: > "$proj/manage.py"; : > "$proj/artisan"; : > "$proj/compose.yml"
printf 'APP_KEY=base64:x\n' > "$proj/.env"
printf '{}\n' > "$proj/package.json"; printf '{}\n' > "$proj/package-lock.json"
# foxguard: the pinned version, and a scan that fails after the hostile text.
pin="$(bash -c 'source "$1/helpers.sh"; shlib_import ci_defaults; printf %s "$CI_DEFAULT_FOXGUARD_VERSION"' _ "$ROOT_DIR" 2>/dev/null)"
printf '#!/usr/bin/env bash\n[[ "${1:-}" == --version ]] && { echo "foxguard %s"; exit 0; }\nbash "%s"\nexit 2\n' "$pin" "$hostile" > "$tmp/h/foxguard"
# gitleaks: the pinned version, then the hostile text with the exit code asked for.
pin="$(bash -c 'source "$1/helpers.sh"; shlib_import ci_defaults; printf %s "$CI_DEFAULT_GITLEAKS_VERSION"' _ "$ROOT_DIR" 2>/dev/null)"
printf '#!/usr/bin/env bash\n[[ "${1:-}" == version ]] && { echo "%s"; exit 0; }\nexec bash "%s"\n' "$pin" "$hostile" > "$tmp/h/gitleaks"
chmod +x "$tmp/h/foxguard" "$tmp/h/gitleaks"

commands() { tr '\r' '\n' <<<"$1" | awk -f "$ROOT_DIR/tests/fixtures/workflow_commands.awk"; }

# check <label> <exit code> <prefix> <command...>; runs the command, whose tool
# is the hostile one exiting <exit code>, with GITHUB_ACTIONS=true and without.
# actions=0: without only, for a script that refuses to run in CI.
actions=1
check() {
  local label="$1" want="$2" prefix="$3" out rc got line bad=0; shift 3
  if [[ $actions -eq 1 ]]; then
    out="$(HOSTILE_RC="$want" GITHUB_ACTIONS=true "$@" 2>&1)"; rc=$?
    got="$(commands "$out")"
    [[ $rc -eq $want ]] || { bad=1; error "$label, Actions: exit $rc, want $want"; }
    case "$got" in
      "BLOCKS: 0"|*COMMAND:*|*UNCLOSED:*) bad=1; error "$label, Actions: want closed stop-commands blocks and no command, got [$got] from:"$'\n'"$out" ;;
    esac
  fi
  out="$(HOSTILE_RC="$want" "$@" 2>&1)"; rc=$?
  got="$(commands "$out")"
  [[ $rc -eq $want ]] || { bad=1; error "$label: exit $rc, want $want"; }
  [[ "$got" == "BLOCKS: 0" ]] || { bad=1; error "$label: want no command, got [$got] from:"$'\n'"$out"; }
  for line in "$prefix: ::error::pwned" "$prefix: ##?error]x" "$prefix: ::warning::after a CR" "$prefix: ::notice::no final newline"; do
    grep -x -F -- "$line" <<<"$out" >/dev/null || { bad=1; error "$label: no line [$line] in:"$'\n'"$out"; }
  done
  out="$(HOSTILE_RC="$want" "$@" 2>/dev/null)"
  case "$out" in *pwned*) bad=1; error "$label: tool output on stdout: $out" ;; esac
  [[ $bad -ne 0 ]] || note "ok: $label"
}
# typed <label> <text> <command...>; the log holds the text as it was typed.
typed() {
  local label="$1" text="$2" out; shift 2
  out="$("$@" 2>&1)"
  if grep -F -- "$text" <<<"$out" >/dev/null; then note "ok: $label"; else error "$label: [$text] not in: $out"; fi
}
with_docker() { PATH="$tmp/d:$PATH" "$@"; }
with_tools()  { PATH="$tmp/h:$PATH" "$@"; }
run_hostile="bash '$hostile'"
typed_cmd='printf "a\nb" >/dev/null'

check "ci_go.sh, docker" 7 lint with_docker bash scripts/ci_go.sh --workdir "$proj" --skip-test --skip-build
check "ci_go.sh, host" 7 test with_tools bash scripts/ci_go.sh --workdir "$proj" --no-docker --skip-lint --skip-build --test-cmd "$run_hostile"
typed "ci_go.sh logs the command as typed" "$typed_cmd" with_tools bash scripts/ci_go.sh --workdir "$proj" --no-docker --skip-lint --skip-build --test-cmd "$typed_cmd"

check "ci_node.sh, docker" 7 install with_docker bash scripts/ci_node.sh --workdir "$proj" --skip-lint --skip-test --skip-build
check "ci_node.sh, host" 7 test with_tools bash scripts/ci_node.sh --workdir "$proj" --no-docker --no-install --skip-lint --skip-build --test-cmd "$run_hostile"

check "ci_flutter.sh, docker" 7 analyze with_docker bash scripts/ci_flutter.sh --workdir "$proj" --skip-test --skip-build
check "ci_flutter.sh, host" 7 analyze with_tools bash scripts/ci_flutter.sh --workdir "$proj" --no-docker --skip-test --skip-build
check "ci_flutter.sh, host build command" 7 build with_tools bash scripts/ci_flutter.sh --workdir "$proj" --no-docker --skip-analyze --skip-test --build-cmd "$run_hostile"

check "ci_gradle.sh, docker" 7 gradle with_docker bash scripts/ci_gradle.sh --workdir "$proj" --skip-test --skip-lint --skip-detekt
check "ci_gradle.sh, host" 7 gradle bash scripts/ci_gradle.sh --workdir "$proj" --no-docker --skip-test --skip-lint --skip-detekt
check "ci_gradle.sh, host, detekt may fail" 0 gradle bash scripts/ci_gradle.sh --workdir "$proj" --no-docker --skip-build --skip-test --skip-lint

# OSTYPE and xcrun are what ios_available (lib/ios.sh) reads.
check "ci_ios.sh, pub get fails" 7 pub-get with_tools env OSTYPE=darwin23 bash scripts/ci_ios.sh --workdir "$proj"
check "ci_ios.sh, analyze" 0 analyze with_tools env OSTYPE=darwin23 bash scripts/ci_ios.sh --workdir "$proj"
check "ci_ios.sh, test" 0 test with_tools env OSTYPE=darwin23 bash scripts/ci_ios.sh --workdir "$proj"
check "ci_ios.sh, build" 0 build with_tools env OSTYPE=darwin23 bash scripts/ci_ios.sh --workdir "$proj"

check "ci_python.sh, docker" 7 python with_docker bash scripts/ci_python.sh --workdir "$proj"
check "ci_python.sh, host pip" 7 pip with_tools bash scripts/ci_python.sh --workdir "$proj" --no-docker
check "ci_python.sh, host tests" 7 test with_tools bash scripts/ci_python.sh --workdir "$proj" --no-docker --no-install --env A=b --test-cmd "$run_hostile"

django=(bash scripts/ci_django.sh --workdir "$proj" --install-command '' --migrate-command '' --check-command '')
check "ci_django.sh, host" 7 Tests "${django[@]}" --test-command "$run_hostile"
# 0: the same docker stand-in answers the probe for the step's program.
check "ci_django.sh, container" 0 Tests with_docker "${django[@]}" --python-image python:3.12 --test-command true
typed "ci_django.sh logs the command as typed" "Tests (host): $typed_cmd" "${django[@]}" --test-command "$typed_cmd"

laravel=(bash scripts/ci_laravel.sh --workdir "$proj" --install-command '' --migrate-command '')
check "ci_laravel.sh, host" 7 Tests with_tools "${laravel[@]}" --test-command "$run_hostile"
check "ci_laravel.sh, container" 0 Tests with_docker "${laravel[@]}" --php-image php:8.4-cli --test-command true

pimcore=(with_docker bash scripts/ci_pimcore_bundle_check.sh --compose-file "$proj/compose.yml" --bundle-src "$proj" --out-dir "$tmp/out")
check "ci_pimcore_bundle_check.sh, standalone lint fails" 7 php-lint "${pimcore[@]}" --composer-command true --php-lint-command "$run_hostile"
for prefix in compose composer phpcs phpunit; do
  check "ci_pimcore_bundle_check.sh, $prefix" 0 "$prefix" "${pimcore[@]}"
done
check "ci_pimcore_bundle_check.sh, phpstan" 0 phpstan "${pimcore[@]}" --phpstan-command phpstan

# ci_security.sh refuses to run in CI, and SCRIPT_HELPERS_REPORT_ACTIVE=1 is
# the run that prints what the scanners print.
actions=0
security=(with_tools env SCRIPT_HELPERS_REPORT_ACTIVE=1 bash scripts/ci_security.sh --workdir "$proj" --no-docker --skip-python --skip-gitleaks)
check "ci_security.sh, npm audit" 0 npm-audit "${security[@]}" --skip-foxguard --node-cmd "$run_hostile"
check "ci_security.sh, npm audit, findings fail" 1 npm-audit "${security[@]}" --skip-foxguard --fail-on-findings --node-cmd "$run_hostile"
check "ci_security.sh, a foxguard scan that fails" 0 foxguard "${security[@]}" --skip-node
: > "$proj/.foxguard.yml"
check "ci_security.sh, foxguard with a config" 0 foxguard "${security[@]}" --skip-node
check "ci_security.sh, docker" 0 npm-audit with_docker env SCRIPT_HELPERS_REPORT_ACTIVE=1 bash scripts/ci_security.sh --workdir "$proj" --skip-python --skip-gitleaks --skip-foxguard

# The Python audits and gitleaks, on the host and in docker. Exit 1: the tool
# exits 1, which is a finding, and --fail-on-findings counts it.
: > "$proj/requirements.txt"
security=(with_tools env SCRIPT_HELPERS_REPORT_ACTIVE=1 bash scripts/ci_security.sh --workdir "$proj" --no-docker --skip-node --skip-foxguard)
for prefix in pip-audit safety bandit; do
  check "ci_security.sh, $prefix" 0 "$prefix" "${security[@]}" --skip-gitleaks
  check "ci_security.sh, $prefix, findings fail" 1 "$prefix" "${security[@]}" --skip-gitleaks --fail-on-findings
done
check "ci_security.sh, pip-audit on a pyproject.toml" 0 pip-audit with_tools env SCRIPT_HELPERS_REPORT_ACTIVE=1 bash scripts/ci_security.sh --workdir "$tmp/pyproject" --no-docker --skip-node --skip-foxguard --skip-gitleaks
check "ci_security.sh, gitleaks, every file (--no-git)" 0 gitleaks "${security[@]}" --skip-python
security_docker=(with_docker env SCRIPT_HELPERS_REPORT_ACTIVE=1 bash scripts/ci_security.sh --skip-node --skip-foxguard)
check "ci_security.sh, docker, python audit" 0 python-audit "${security_docker[@]}" --workdir "$proj" --skip-gitleaks
check "ci_security.sh, docker, python audit, findings fail" 1 python-audit "${security_docker[@]}" --workdir "$proj" --skip-gitleaks --fail-on-findings
check "ci_security.sh, docker, gitleaks (--no-git)" 0 gitleaks "${security_docker[@]}" --workdir "$proj" --skip-python
# Git mode needs a work tree: --fail-on-findings in one scans what git tracks.
if command -v git >/dev/null 2>&1 && git init -q "$tmp/repo" 2>/dev/null; then
  : > "$tmp/repo/requirements.txt"
  check "ci_security.sh, gitleaks, git mode, findings fail" 1 gitleaks with_tools env SCRIPT_HELPERS_REPORT_ACTIVE=1 bash scripts/ci_security.sh --workdir "$tmp/repo" --no-docker --skip-node --skip-foxguard --skip-python --fail-on-findings
  check "ci_security.sh, docker, gitleaks, git mode, findings fail" 1 gitleaks "${security_docker[@]}" --workdir "$tmp/repo" --skip-python --fail-on-findings
else
  note "SKIP: git not available; the gitleaks git-mode cases did not run"
fi

if [[ $failures -gt 0 ]]; then
  echo "[ci_untrusted_output_test] FAILED ($failures)" >&2
  exit 1
fi
echo "[ci_untrusted_output_test] OK"
