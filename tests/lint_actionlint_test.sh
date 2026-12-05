#!/usr/bin/env bash
# SCRIPT: lint_actionlint_test.sh
# DESCRIPTION: Tests for scripts/lint_actionlint.sh (download stubbed) and its CI wiring.
# USAGE: ./tests/lint_actionlint_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/lint_actionlint_test.sh
# ----------------------------------------------------
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")"/.. && pwd)"
cd "$root_dir"

failures=0
error() { echo "[lint_actionlint_test][ERROR] $*" >&2; failures=$((failures+1)); }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/pkg"

# A stand-in actionlint: a finding for any file containing "BROKEN", exit 3 for "FATAL".
cat > "$tmp/pkg/actionlint" <<'STUB'
#!/usr/bin/env bash
for f in "$@"; do
  grep -q FATAL "$f" && exit 3
  grep -q BROKEN "$f" && { echo "$f:1:1: broken [stub]"; exit 1; }
done
exit 0
STUB
chmod +x "$tmp/pkg/actionlint"
tar -czf "$tmp/served.tar.gz" -C "$tmp/pkg" actionlint
good_sha="$(shasum -a 256 "$tmp/served.tar.gz" | awk '{print $1}')"
cat > "$tmp/bin/curl" <<CURL
#!/usr/bin/env bash
echo "\$*" >> "$tmp/curl.log"
while [[ \$# -gt 0 ]]; do [[ "\$1" == "-o" ]] && { cp "$tmp/served.tar.gz" "\$2"; exit 0; }; shift; done
exit 1
CURL
chmod +x "$tmp/bin/curl"

run() {
  local sha="$1"; shift
  XDG_CACHE_HOME="$tmp/cache" PATH="$tmp/bin:$PATH" \
    CI_DEFAULT_ACTIONLINT_SHA256_LINUX_AMD64="$sha" CI_DEFAULT_ACTIONLINT_SHA256_LINUX_ARM64="$sha" \
    CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_AMD64="$sha" CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_ARM64="$sha" \
    bash scripts/lint_actionlint.sh "$@"
}

printf 'on: push\n' > "$tmp/ok.yml"
printf 'BROKEN\n' > "$tmp/bad.yml"
printf 'FATAL\n' > "$tmp/fatal.yml"

# A checksum mismatch is refused and nothing is cached.
rc=0; out="$(run 0000000000000000000000000000000000000000000000000000000000000000 "$tmp/ok.yml" 2>&1)" || rc=$?
[[ "$rc" -eq 3 && "$out" == *"does not match the pinned"* ]] || error "mismatch: rc=$rc out=$out"
[[ -z "$(find "$tmp/cache" -type f 2>/dev/null)" ]] || error "mismatch left a file in the cache"

rc=0; run "$good_sha" "$tmp/ok.yml" >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] || error "clean workflow: want 0, got $rc"
rc=0; out="$(run "$good_sha" "$tmp/bad.yml" 2>&1)" || rc=$?
[[ "$rc" -eq 1 && "$out" == *"broken [stub]"* ]] || error "finding: want 1, got $rc ($out)"
rc=0; run "$good_sha" "$tmp/fatal.yml" >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 3 ]] || error "actionlint failure: want 3, got $rc"

# The cached binary is reused: one download for all runs above.
n="$(grep -c -- '-o' "$tmp/curl.log" || true)"
[[ "$n" -eq 2 ]] || error "want 2 downloads (mismatch + first good), got $n"

rc=0; out="$(run "$good_sha" --install)" || rc=$?
[[ "$rc" -eq 0 && -x "$out" ]] || error "--install: rc=$rc path=$out"
rc=0; run "$good_sha" --bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || error "unknown option: want 2, got $rc"

# CI runs it, in the required job.
grep -q -E '^ +run: bash scripts/lint_actionlint\.sh$' .github/workflows/ci.yml ||
  error "ci.yml does not run scripts/lint_actionlint.sh"

if [[ "$failures" -gt 0 ]]; then
  echo "[lint_actionlint_test] $failures failure(s)" >&2
  exit 1
fi
echo "[lint_actionlint_test] all passed"
