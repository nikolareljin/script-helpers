#!/usr/bin/env bash
# SCRIPT: ci_docs_only_test.sh
# DESCRIPTION: Tests for scripts/ci_docs_only.sh and its wiring in .github/workflows/ci.yml.
# USAGE: ./tests/ci_docs_only_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_docs_only_test.sh
# ----------------------------------------------------
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")"/.. && pwd)"
cd "$root_dir"

failures=0
error() { echo "[ci_docs_only_test][ERROR] $*" >&2; failures=$((failures+1)); }

expect() {
  local want="$1" input="$2" got
  got="$(printf '%b' "$input" | bash scripts/ci_docs_only.sh)"
  [[ "$got" == "$want" ]] || error "paths '$input': want $want, got $got"
}

expect true  'docs/usage.md'
expect true  'README.md\ndocs/assets/x.png\nsite/index.html'
expect true  'lib/README.md'
expect false 'CHANGELOG.md'
expect false 'docs/commands.md'
expect false 'docs/local-models.md'
expect false 'docs/modules/http.md'
expect false 'docs/modules/ollama_endpoint.md'
expect false 'README.md\nCHANGELOG.md'
expect false 'docs/usage.md\nlib/foo.sh'
expect false 'tests/fixtures/a.md'
expect false 'templates/dev-cli/README.md'
expect false 'mkdocs.yml'
expect false '.github/workflows/ci.yml'
expect false ''
expect false 'docsx/a.sh'

# A doc a test names must run the suite, or a docs-only PR edits what the test
# checks and the break shows on main. These three appear only in fixture or
# message text, not as a file a test reads from this repository.
mentioned_only="README.md docs/README.md docs/usage.md"
while IFS= read -r doc; do
  [[ "$(printf '%s\n' "$doc" | bash scripts/ci_docs_only.sh)" == true ]] || continue
  case " $mentioned_only " in *" $doc "*) continue;; esac
  re="$(printf '%s' "$doc" | sed 's/[][\\.*^$+?(){}|]/\\&/g')"
  if git grep -q -E -e "(^|[^A-Za-z0-9_./-])${re}(\$|[^A-Za-z0-9_./-])" -- tests/ ':!tests/ci_docs_only_test.sh'; then
    error "$doc is named by a test but counts as docs-only; add it to is_doc in scripts/ci_docs_only.sh"
  fi
done < <(git ls-files -- 'docs/*' 'site/*' '*.md')

rc=0; bash scripts/ci_docs_only.sh --base HEAD >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || error "--base without --head: want exit 2, got $rc"
rc=0; bash scripts/ci_docs_only.sh --bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || error "unknown argument: want exit 2, got $rc"

# A git diff: a rename out of scripts/ into docs/ still touches scripts/.
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
(
  cd "$tmp"
  git init -q .
  git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m base
  mkdir -p docs scripts; echo a > docs/a.md; echo 'echo x' > scripts/x.sh
  git add -A; git -c user.name=t -c user.email=t@example.com commit -q -m one
  git mv scripts/x.sh docs/x.md
  git -c user.name=t -c user.email=t@example.com commit -q -m rename
  echo b >> docs/a.md
  git -c user.name=t -c user.email=t@example.com commit -q -am docs
)
got="$(cd "$tmp" && bash "$root_dir/scripts/ci_docs_only.sh" --base HEAD^1 --head HEAD)"
[[ "$got" == true ]] || error "docs-only commit: want true, got $got"
got="$(cd "$tmp" && bash "$root_dir/scripts/ci_docs_only.sh" --base HEAD~2 --head HEAD~1)"
[[ "$got" == false ]] || error "rename out of scripts/: want false, got $got"
got="$(cd "$tmp" && bash "$root_dir/scripts/ci_docs_only.sh" --base nosuchrev --head HEAD)"
[[ "$got" == false ]] || error "unreadable diff: want false, got $got"

# ci.yml: print each job's top-level keys as "job key value".
job_keys() {
  awk '
    /^jobs:/ { in_jobs=1; next }
    in_jobs && /^[^ #]/ { in_jobs=0 }
    in_jobs && /^  [A-Za-z0-9_-]+:/ { job=$1; sub(":", "", job); next }
    in_jobs && job != "" && /^    [A-Za-z-]+:/ { k=$1; sub(":", "", k); $1=""; sub(/^ +/, ""); print job, k, $0 }
  ' .github/workflows/ci.yml
}
keys="$(job_keys)"
jobs="$(printf '%s\n' "$keys" | awk '{print $1}' | sort -u)"
[[ -n "$jobs" ]] || error "no jobs read from ci.yml"
for job in $jobs; do
  case "$job" in
    changes) continue;;
    # Required by the main ruleset: it must never be skipped or wait on a job
    # that can fail, or a docs PR could merge with the check reporting skipped.
    lint-and-examples)
      if grep -q -E "^$job (if|needs) " <<< "$keys"; then
        error "lint-and-examples has a job-level if/needs; it is a required check"
      fi
      continue;;
  esac
  grep -q -E "^$job needs changes$" <<< "$keys" ||
    error "job $job does not need: changes"
  grep -q -F "$job if \${{ needs.changes.outputs.docs_only != 'true' }}" <<< "$keys" ||
    error "job $job is not skipped on a docs-only change"
done
# The trigger must not filter paths: a required check that never starts blocks a merge.
if grep -q -E '^ *paths(-ignore)?:' .github/workflows/ci.yml; then
  error "ci.yml filters paths at the trigger"
fi
# The shell steps of lint-and-examples are gated on the same classification.
n="$(grep -c -F "if: steps.docs.outputs.docs_only != 'true'" .github/workflows/ci.yml || true)"
[[ "$n" -ge 4 ]] || error "lint-and-examples gates $n shell steps on docs_only, want >= 4"

if [[ "$failures" -gt 0 ]]; then
  echo "[ci_docs_only_test] $failures failure(s)" >&2
  exit 1
fi
echo "[ci_docs_only_test] all passed"
