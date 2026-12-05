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

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf -- "$tmp"; fi' EXIT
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
# Whichever tool this host has: the bash 3.2 image has sha256sum only.
good_sha="$(source lib/foxguard.sh && foxguard_sha256 "$tmp/served.tar.gz")" || good_sha=""
if [[ ${#good_sha} -ne 64 ]]; then
  echo "[lint_actionlint_test] SKIP: no shasum, sha256sum or openssl"
  exit 0
fi
cat > "$tmp/bin/curl" <<CURL
#!/usr/bin/env bash
echo "\$*" >> "$tmp/curl.log"
while [[ \$# -gt 0 ]]; do [[ "\$1" == "-o" ]] && { cp "$tmp/served.tar.gz" "\$2"; exit 0; }; shift; done
exit 1
CURL
chmod +x "$tmp/bin/curl"

# The pinned SHA-256 for every platform is set to $want_sha for the run.
run() {
  local sha="$want_sha"
  XDG_CACHE_HOME="$tmp/cache" PATH="$tmp/bin:$PATH" \
    CI_DEFAULT_ACTIONLINT_SHA256_LINUX_AMD64="$sha" CI_DEFAULT_ACTIONLINT_SHA256_LINUX_ARM64="$sha" \
    CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_AMD64="$sha" CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_ARM64="$sha" \
    bash scripts/lint_actionlint.sh "${run_args[@]}"
}

printf 'on: push\n' > "$tmp/ok.yml"
printf 'BROKEN\n' > "$tmp/bad.yml"
printf 'FATAL\n' > "$tmp/fatal.yml"

# A checksum mismatch is refused and nothing is cached.
rc=0; out="$(want_sha=0000000000000000000000000000000000000000000000000000000000000000; run_args=("$tmp/ok.yml"); run 2>&1)" || rc=$?
[[ "$rc" -eq 3 && "$out" == *"does not match the pinned"* ]] || error "mismatch: rc=$rc out=$out"
[[ -z "$(find "$tmp/cache" -type f 2>/dev/null)" ]] || error "mismatch left a file in the cache"

rc=0; want_sha="$good_sha"; run_args=("$tmp/ok.yml"); run >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 0 ]] || error "clean workflow: want 0, got $rc"
rc=0; out="$(want_sha="$good_sha"; run_args=("$tmp/bad.yml"); run 2>&1)" || rc=$?
[[ "$rc" -eq 1 && "$out" == *"broken [stub]"* ]] || error "finding: want 1, got $rc ($out)"
rc=0; want_sha="$good_sha"; run_args=("$tmp/fatal.yml"); run >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 3 ]] || error "actionlint failure: want 3, got $rc"

# The cached binary is reused: one download for all runs above.
n="$(grep -c -- '-o' "$tmp/curl.log" || true)"
[[ "$n" -eq 2 ]] || error "want 2 downloads (mismatch + first good), got $n"

rc=0; out="$(want_sha="$good_sha"; run_args=(--install); run)" || rc=$?
[[ "$rc" -eq 0 && -f "$out" ]] || error "--install: rc=$rc path=$out"

# A cached archive changed after the download is refused.
printf 'x' >> "$out"
rc=0; out2="$(want_sha="$good_sha"; run_args=("$tmp/ok.yml"); run 2>&1)" || rc=$?
[[ "$rc" -eq 3 && "$out2" == *"cached"*"does not match"* ]] || error "tampered cache: rc=$rc out=$out2"
rc=0; want_sha="$good_sha"; run_args=(--bogus); run >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 2 ]] || error "unknown option: want 2, got $rc"

# A host with sha256sum and neither shasum nor openssl (Alpine, the bash 3.2
# image) verifies the archive too.
if command -v sha256sum >/dev/null 2>&1; then
  mkdir -p "$tmp/only256"
  for t in bash env uname mktemp mkdir mv cp rm cat tar gzip awk grep sed tr head tail \
           dirname basename sleep date find sha256sum chmod ls wc id printf; do
    p="$(command -v "$t" 2>/dev/null)" || continue
    [[ "$p" == /* ]] && ln -s "$p" "$tmp/only256/$t"
  done
  rm -rf -- "$tmp/cache"
  rc=0
  out="$(XDG_CACHE_HOME="$tmp/cache" PATH="$tmp/bin:$tmp/only256" \
    CI_DEFAULT_ACTIONLINT_SHA256_LINUX_AMD64="$good_sha" CI_DEFAULT_ACTIONLINT_SHA256_LINUX_ARM64="$good_sha" \
    CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_AMD64="$good_sha" CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_ARM64="$good_sha" \
    "$tmp/only256/bash" scripts/lint_actionlint.sh "$tmp/ok.yml" 2>&1)" || rc=$?
  [[ "$rc" -eq 0 ]] || error "sha256sum only: want 0, got $rc ($out)"

  # No SHA-256 tool at all: exit 3 naming that, not a "does not match" on an
  # empty hash.
  rm -f -- "$tmp/only256/sha256sum"; rm -rf -- "$tmp/cache"
  rc=0
  out="$(XDG_CACHE_HOME="$tmp/cache" PATH="$tmp/bin:$tmp/only256" \
    CI_DEFAULT_ACTIONLINT_SHA256_LINUX_AMD64="$good_sha" CI_DEFAULT_ACTIONLINT_SHA256_LINUX_ARM64="$good_sha" \
    CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_AMD64="$good_sha" CI_DEFAULT_ACTIONLINT_SHA256_DARWIN_ARM64="$good_sha" \
    "$tmp/only256/bash" scripts/lint_actionlint.sh "$tmp/ok.yml" 2>&1)" || rc=$?
  [[ "$rc" -eq 3 && "$out" == *"no SHA-256 tool"* && "$out" != *"does not match"* ]] ||
    error "no SHA-256 tool: want 3 and only that message, got $rc ($out)"
fi

# CI runs it, in the required job.
grep -q -E '^ +run: bash scripts/lint_actionlint\.sh$' .github/workflows/ci.yml ||
  error "ci.yml does not run scripts/lint_actionlint.sh"

if [[ "$failures" -gt 0 ]]; then
  echo "[lint_actionlint_test] $failures failure(s)" >&2
  exit 1
fi
echo "[lint_actionlint_test] all passed"
