#!/usr/bin/env bash
# SCRIPT: preflight_django_node_test.sh
# DESCRIPTION: Tests the preflight django stack (local_test_django.sh) and that the node runner runs lint and build without a test script.
# USAGE: bash tests/preflight_django_node_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/preflight_django_node_test.sh
# ----------------------------------------------------
#
# A Django + React repository passed preflight while CI would fail: backend/
# was a python stack skipped for a missing pytest, frontend/ a node stack
# skipped for a missing test script, so neither migrations nor the build ran.
# python, docker and npm scripts are stubs; nothing goes to the network.
set -uo pipefail
export PREFLIGHT_NO_INSTALL=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

failures=0
note()  { echo "[preflight_django_node_test] $*"; }
error() { echo "[preflight_django_node_test][ERROR] $*" >&2; failures=$((failures+1)); }

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf -- "$tmp"; fi' EXIT

PF="$ROOT_DIR/scripts/preflight.sh"
DJ="$ROOT_DIR/scripts/local_test_django.sh"

has_line() { case $'\n'"$1"$'\n' in *$'\n'"$2"$'\n'*) return 0 ;; esac; return 1; }

# --- detection ---------------------------------------------------------------
r="$tmp/repo"; mkdir -p "$r/backend" "$r/frontend"; git init -q "$r"
printf 'print(1)\n' > "$r/backend/manage.py"
printf 'django\n' > "$r/backend/requirements.txt"
printf '{"name":"x","version":"1.0.0"}\n' > "$r/frontend/package.json"
out="$(CI="" bash "$PF" --dir "$r" --list 2>&1)"
if has_line "$out" "django	backend"; then note "manage.py is a django stack"; else error "no 'django backend' in [$out]"; fi
if has_line "$out" "python	backend"; then error "django dir also listed as python: [$out]"; else note "django dir is not also a python stack"; fi
if has_line "$out" "node	frontend"; then note "frontend still node"; else error "no 'node frontend' in [$out]"; fi
mkdir -p "$r/tool"; printf 'x\n' > "$r/tool/requirements.txt"
out="$(CI="" bash "$PF" --dir "$r" --list 2>&1)"
if has_line "$out" "python	tool"; then note "a python dir without manage.py stays python"; else error "no 'python tool' in [$out]"; fi
printf 'django backend\n' > "$r/.preflight"
rc=0; out="$(CI="" bash "$PF" --dir "$r" --list 2>&1)" || rc=$?
if [[ $rc -eq 0 ]] && has_line "$out" "django	backend"; then note ".preflight accepts django"; else error ".preflight django: rc=$rc [$out]"; fi
rm -f -- "$r/.preflight"

# --- local_test_django.sh: host, venv, image, skip ---------------------------
# A PATH of only the tools the scripts need, so the host's own python and
# docker cannot leak in. Stubs log their argv to $LOG.
base="$tmp/base"; mkdir -p "$base"
for t in bash sh env id dirname basename cat sed grep awk mkdir rm cp mv tr head tail \
         sort uniq wc date mktemp printf git find uname readlink pwd touch chmod ls cut; do
  p="$(command -v "$t" 2>/dev/null)" || continue
  [[ "$p" == /* ]] && ln -s "$p" "$base/$t"
done
LOG="$tmp/log"
mkstub() {   # mkstub <dir> <name> <body>
  mkdir -p "$1"
  printf '#!%s\n%s\n' "$base/bash" "$3" > "$1/$2"
  chmod +x "$1/$2"
}
# python: -c is the PEP 668 probe (PY_MANAGED=1 -> externally managed); a
# "manage.py test" run exits $PY_TEST_RC.
pybody='if [ "$1" = "-c" ]; then [ "${PY_MANAGED:-0}" = 1 ] && exit 1; exit 0; fi
echo "python $*" >> "$LOG"
case "$*" in *"manage.py test"*) exit "${PY_TEST_RC:-0}";; esac
exit 0'
mkstub "$tmp/host" python "$pybody"
mkstub "$tmp/host" pip 'echo "pip $*" >> "$LOG"'
mkstub "$tmp/dock" docker 'echo "docker $*" >> "$LOG"'

d="$tmp/dj"; mkdir -p "$d"; git init -q "$d"
printf 'print(1)\n' > "$d/manage.py"
printf 'django\n' > "$d/requirements.txt"

run_dj() {   # run_dj <path> <args...>; sets rc, out
  local path="$1"; shift
  : > "$LOG"; rc=0
  out="$(PATH="$path" LOG="$LOG" "$base/bash" "$DJ" --dir "$d" "$@" 2>&1)" || rc=$?
}

if [[ ! -f "$DJ" ]]; then
  error "scripts/local_test_django.sh is missing"
else
  run_dj "$tmp/host:$base"
  if [[ $rc -eq 0 ]] && grep -q 'manage.py migrate' "$LOG" && grep -q 'makemigrations --check' "$LOG" \
     && grep -q 'manage.py test' "$LOG" && grep -q 'pip install' "$LOG" && ! grep -q docker "$LOG"; then
    note "host python that accepts installs: runs on the host"
  else
    error "host: rc=$rc log=[$(cat "$LOG")] out=[$out]"
  fi

  run_dj "$tmp/host:$base" --quick
  if [[ $rc -eq 0 ]] && ! grep -q 'pip install' "$LOG" && grep -q 'manage.py test' "$LOG"; then
    note "--quick on the host skips the install"
  else
    error "host --quick: rc=$rc log=[$(cat "$LOG")]"
  fi

  PY_MANAGED=1 run_dj "$tmp/host:$tmp/dock:$base"
  if [[ $rc -eq 0 ]] && grep -q "docker run .*python:3" "$LOG" && ! grep -q '^python ' "$LOG"; then
    note "PEP 668 host python: runs in the python image"
  else
    error "PEP 668 + docker: rc=$rc log=[$(cat "$LOG")] out=[$out]"
  fi

  run_dj "$tmp/host:$tmp/dock:$base" --docker
  if [[ $rc -eq 0 ]] && grep -q "docker run .*python:3" "$LOG"; then
    note "--docker runs in the python image"
  else
    error "--docker: rc=$rc log=[$(cat "$LOG")]"
  fi

  skip_file="$tmp/skip"; : > "$skip_file"
  rc=0; out="$(PY_MANAGED=1 PATH="$tmp/host:$base" LOG="$LOG" PREFLIGHT_SKIP_FILE="$skip_file" "$base/bash" "$DJ" --dir "$d" 2>&1)" || rc=$?
  if [[ $rc -eq 3 && "$(cat "$skip_file")" == *"PEP 668"* ]]; then
    note "PEP 668 and no docker: exit 3 with a reason"
  else
    error "PEP 668, no docker: rc=$rc skip=[$(cat "$skip_file")] out=[$out]"
  fi

  run_dj "$base"
  if [[ $rc -eq 3 ]]; then note "no python and no docker: exit 3"; else error "no python: rc=$rc out=[$out]"; fi

  mkstub "$d/.venv/bin" python "$pybody"
  mkstub "$d/.venv/bin" pip 'echo "venv-pip $*" >> "$LOG"'
  PY_MANAGED=1 run_dj "$base"
  if [[ $rc -eq 0 ]] && grep -q 'venv-pip install' "$LOG" && grep -q 'manage.py test' "$LOG"; then
    note "a project .venv runs on the host"
  else
    error "venv: rc=$rc log=[$(cat "$LOG")] out=[$out]"
  fi
  rm -rf -- "$d/.venv"

  # A venv at the repository root counts too (local_test_python.sh looks there).
  mkdir -p "$d/app"; mv -- "$d/manage.py" "$d/app/"
  mkstub "$d/.venv/bin" python "$pybody"
  mkstub "$d/.venv/bin" pip 'echo "venv-pip $*" >> "$LOG"'
  : > "$LOG"; rc=0
  out="$(cd "$d" && PY_MANAGED=1 PATH="$base" LOG="$LOG" "$base/bash" "$DJ" --dir app 2>&1)" || rc=$?
  if [[ $rc -eq 0 ]] && grep -q 'manage.py test' "$LOG"; then
    note "a repository-root .venv runs on the host"
  else
    error "root venv: rc=$rc log=[$(cat "$LOG")] out=[$out]"
  fi
  rm -rf -- "$d/.venv"; mv -- "$d/app/manage.py" "$d/"; rmdir -- "$d/app"

  PY_TEST_RC=1 run_dj "$tmp/host:$base"
  if [[ $rc -eq 1 ]]; then note "failing tests fail"; else error "failing tests: rc=$rc"; fi
  PY_TEST_RC=3 run_dj "$tmp/host:$base"
  if [[ $rc -eq 1 ]]; then note "a step's own exit 3 is a failure (1), not a skip"; else error "step exit 3: rc=$rc"; fi

  # preflight runs it as the django step.
  rc=0
  out="$(cd "$r" && PATH="$tmp/host:$base" LOG="$LOG" CI="" "$base/bash" "$PF" --skip-security --stack django 2>&1)" || rc=$?
  if [[ $rc -eq 0 && "$out" == *"PASS  django (backend/) migrations + test"* ]]; then
    note "preflight: django step passes"
  else
    error "preflight django: rc=$rc out=[$(printf '%s' "$out" | tail -8)]"
  fi
fi

# --- node: lint and build run without a test script --------------------------
if command -v npm >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  n="$tmp/node"; mkdir -p "$n"; git init -q "$n"
  mark() { printf "node -e \\\\\"require('fs').writeFileSync('%s','')\\\\\"" "$1"; }
  write_pkg() {   # write_pkg <lint-cmd> <build-cmd>
    printf '{"name":"x","version":"1.0.0","scripts":{"lint":"%s","build":"%s"}%s}\n' "$1" "$2" "${3:-}" > "$n/package.json"
  }
  write_pkg "$(mark lint.ran)" "$(mark build.ran)"
  skip_file="$tmp/nskip"; : > "$skip_file"
  rc=0; out="$(PREFLIGHT_SKIP_FILE="$skip_file" bash scripts/local_test_node.sh --dir "$n" 2>&1)" || rc=$?
  if [[ $rc -eq 3 && -f "$n/lint.ran" && -f "$n/build.ran" && "$(cat "$skip_file")" == *"lint and build passed"* ]]; then
    note "node: no test script still runs lint and build, then skips the test"
  else
    error "node lint+build: rc=$rc skip=[$(cat "$skip_file")] out=[$out]"
  fi
  rm -f -- "$n/lint.ran" "$n/build.ran"
  write_pkg "$(mark lint.ran)" "$(mark build.ran)" ',"devDependencies":{"eslint":"9.0.0"}'
  rm -rf -- "$n/node_modules"; : > "$skip_file"
  rc=0; out="$(PREFLIGHT_SKIP_FILE="$skip_file" bash scripts/local_test_node.sh --quick --dir "$n" 2>&1)" || rc=$?
  if [[ $rc -eq 3 && ! -f "$n/lint.ran" && "$(cat "$skip_file")" == *"no node_modules"* ]]; then
    note "node --quick without node_modules: a SKIP, not a failed lint"
  else
    error "node --quick no node_modules: rc=$rc skip=[$(cat "$skip_file")] out=[$out]"
  fi
  write_pkg "$(mark lint.ran)" "$(mark build.ran)"
  rc=0; out="$(bash scripts/local_test_node.sh --quick --dir "$n" 2>&1)" || rc=$?
  if [[ $rc -eq 3 && -f "$n/lint.ran" && ! -f "$n/build.ran" ]]; then
    note "node --quick: lint runs, build does not"
  else
    error "node --quick: rc=$rc out=[$out]"
  fi
  write_pkg "$(mark lint.ran)" 'node -e \"process.exit(2)\"'
  rc=0; out="$(bash scripts/local_test_node.sh --dir "$n" 2>&1)" || rc=$?
  if [[ $rc -ne 0 && $rc -ne 3 ]]; then note "node: a broken build fails without a test script"; else error "node broken build: rc=$rc out=[$out]"; fi
  write_pkg 'node -e \"process.exit(3)\"' "$(mark build.ran)"
  rc=0; out="$(bash scripts/local_test_node.sh --dir "$n" 2>&1)" || rc=$?
  if [[ $rc -eq 1 ]]; then note "node: lint's own exit 3 is a failure (1)"; else error "node lint exit 3: rc=$rc"; fi

  write_pkg "$(mark lint.ran)" "$(mark build.ran)"
  rc=0
  out="$(cd "$n" && CI="" bash "$PF" --skip-security --stack node 2>&1)" || rc=$?
  if [[ $rc -eq 0 && "$out" == *"SKIP  node lint + test + build — package.json declares no test script; lint and build passed"* ]]; then
    note "preflight: node step names what ran"
  else
    error "preflight node: rc=$rc out=[$(printf '%s' "$out" | tail -8)]"
  fi
else
  note "SKIP node cases: node or npm is not installed"
fi

if [[ $failures -gt 0 ]]; then
  note "$failures check(s) failed."; exit 1
fi
note "ALL PASSED"
