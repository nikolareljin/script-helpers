#!/usr/bin/env bash
# SCRIPT: preflight_test.sh
# DESCRIPTION: Tests for preflight stack detection, chiefly the iOS stack.
# USAGE: bash tests/preflight_test.sh
# ----------------------------------------------------
set -uo pipefail
# preflight installs a missing gitleaks or foxguard; tests never go to the network.
export PREFLIGHT_NO_INSTALL=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

failures=0
note()  { echo "[preflight_test] $*"; }
error() { echo "[preflight_test][ERROR] $*" >&2; failures=$((failures+1)); }

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf "$tmp"; fi' EXIT

PF="$ROOT_DIR/scripts/preflight.sh"
# preflight refuses to run under CI by design; these are detection tests.
# From inside the directory: the output names stacks relative to it either way.
run_list() { (cd -- "$1" && CI="" bash "$PF" --dir . --list 2>/dev/null); }

has_pair() {
  # has_pair <output> <stack> <dir>
  #
  # Fixed-string, not grep: preflight --list emits a literal "<stack><TAB><dir>"
  # line, and the dir for a root project is ".", which as a regex matches any
  # character. A regex here would pass on output it should reject.
  local want="$2	$3"
  case $'\n'"$1"$'\n' in
    *$'\n'"$want"$'\n'*) return 0 ;;
  esac
  return 1
}

# --- a Flutter app at the repo root ----------------------------------------
mkdir -p "$tmp/root/ios" "$tmp/root/android"
printf 'name: demo\n' > "$tmp/root/pubspec.yaml"
printf "platform :ios, '13.0'\n" > "$tmp/root/ios/Podfile"
out="$(run_list "$tmp/root")"
if has_pair "$out" flutter .; then note "root: flutter detected"; else error "root: no flutter pair in [$out]"; fi
# The ios pair must point at the Flutter project, not at its ios/ folder --
# ci_ios.sh takes the project root as --workdir.
if has_pair "$out" ios .; then note "root: ios pair points at the project root"; else error "root: no 'ios .' pair in [$out]"; fi

# --- a Flutter app in a subdirectory ---------------------------------------
mkdir -p "$tmp/nested/mobile/ios"
printf 'name: demo\n' > "$tmp/nested/mobile/pubspec.yaml"
printf "platform :ios\n" > "$tmp/nested/mobile/ios/Podfile"
out="$(run_list "$tmp/nested")"
if has_pair "$out" ios mobile; then note "nested: ios pair carries the project dir"; else error "nested: no 'ios mobile' pair in [$out]"; fi

# --- a Flutter app with no ios/ directory ----------------------------------
mkdir -p "$tmp/androidonly/android"
printf 'name: demo\n' > "$tmp/androidonly/pubspec.yaml"
out="$(run_list "$tmp/androidonly")"
if has_pair "$out" ios .; then error "android-only project was given an ios stack"; else note "no ios/ directory means no ios stack"; fi

# --- a project that is not Flutter at all ----------------------------------
mkdir -p "$tmp/node"
printf '{}\n' > "$tmp/node/package.json"
out="$(run_list "$tmp/node")"
if has_pair "$out" ios .; then error "a node project was given an ios stack"; else note "a node project gets no ios stack"; fi

# --- ios is a known stack --------------------------------------------------
CI="" bash "$PF" --dir "$tmp/root" --stack ios --list >/dev/null 2>&1
if [[ $? -eq 0 ]]; then note "--stack ios is accepted"; else error "--stack ios was rejected"; fi
CI="" bash "$PF" --dir "$tmp/root" --stack nonesuch >/dev/null 2>&1
if [[ $? -eq 2 ]]; then note "an unknown stack still exits 2"; else error "unknown stack did not exit 2"; fi

# --- a trailing value-taking flag is bad arguments, not a hang -------------
# preflight has no `set -e`, so a `shift 2` with one argument left used to
# fail silently and loop forever. Run in the background with a deadline so a
# regression fails the test instead of hanging the suite.
run_bounded() {
  # run_bounded <seconds> <cmd...>; sets rc (124 when it had to be killed)
  local limit="$1" pid waited=0; shift
  "$@" >/dev/null 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [[ $waited -ge $((limit * 10)) ]]; then
      kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; rc=124; return
    fi
    sleep 0.1 2>/dev/null || sleep 1
    waited=$((waited + 1))
  done
  wait "$pid"; rc=$?
}
for flag in --stack --dir; do
  run_bounded 10 env CI="" bash "$PF" --list "$flag"
  if [[ $rc -eq 2 ]]; then note "trailing $flag exits 2"; else error "trailing $flag: exit $rc (124 = hung)"; fi
done

# --- an unknown stack in .preflight is an error, wherever it appears --------
mkdir -p "$tmp/cfg"
printf 'node .\npyhton .\n' > "$tmp/cfg/.preflight"
CI="" bash "$PF" --dir "$tmp/cfg" --list >/dev/null 2>&1
rc=$?
if [[ $rc -eq 2 ]]; then note ".preflight with a misspelled stack after a valid one exits 2"; else error ".preflight misspelled stack after a valid line: exit $rc"; fi
printf '# pinned\nnode .\ngo tools\n' > "$tmp/cfg/.preflight"
out="$(CI="" bash "$PF" --dir "$tmp/cfg" --list 2>/dev/null)"; rc=$?
if [[ $rc -eq 0 ]] && has_pair "$out" node . && has_pair "$out" go tools; then
  note "a valid .preflight is still listed in full"
else
  error "valid .preflight: rc=$rc out=[$out]"
fi
# A last line without a trailing newline (an editor that does not add one, or
# printf) is still a line: it used to be dropped silently.
printf 'node .\ngo tools' > "$tmp/cfg/.preflight"
out="$(CI="" bash "$PF" --dir "$tmp/cfg" --list 2>/dev/null)"; rc=$?
if [[ $rc -eq 0 ]] && has_pair "$out" node . && has_pair "$out" go tools; then
  note "a .preflight last line with no trailing newline is listed"
else
  error ".preflight last line without newline dropped: rc=$rc out=[$out]"
fi
printf 'node .\npyhton .' > "$tmp/cfg/.preflight"
CI="" bash "$PF" --dir "$tmp/cfg" --list >/dev/null 2>&1; rc=$?
if [[ $rc -eq 2 ]]; then note "a misspelled stack on an unterminated last line exits 2"; else error "misspelled stack on unterminated last line: exit $rc"; fi

# --- off macOS, iOS must SKIP rather than FAIL ------------------------------
# A Linux box failing an iOS check would be noise on every run; a skip is
# reported separately so it cannot be mistaken for a pass either.
if [[ "$(uname -s)" != "Darwin" ]]; then
  out="$(CI="" bash "$PF" --dir "$tmp/androidonly" --quick --skip-security 2>&1)"
  case "$out" in
    *"SKIP  ios"*|*"skipping ios"*) note "ios reports SKIP on a non-macOS host" ;;
    *) note "ios stack absent for this fixture (no ios/ directory) — nothing to skip" ;;
  esac
  out="$(CI="" bash "$PF" --dir "$tmp/root" --quick --skip-security 2>&1)"
  case "$out" in
    *"SKIP  ios"*) note "ios reports SKIP, not FAIL, off macOS" ;;
    *"FAIL  ios"*) error "ios FAILED on a non-macOS host instead of skipping" ;;
    *) error "ios produced neither a skip nor a failure: $out" ;;
  esac
fi

# ---------------------------------------------------------------------------
# Sibling projects of one stack (R-765 #802)
#
# The dedupe pass used to drop every project of a stack whenever one of them sat
# at the repository root, so a repo with a root requirements.txt plus real
# projects beside it reported only the root and the rest were never checked.
# A project is dropped now only when the outer project's build system genuinely
# builds it -- a workspace root -- which these cases assert in both directions.
# ---------------------------------------------------------------------------

sib="$tmp/siblings"
mkdir -p "$sib/admin" "$sib/api" "$sib/dashboard"
: > "$sib/requirements.txt"
: > "$sib/admin/manage.py"; : > "$sib/admin/requirements.txt"; mkdir -p "$sib/admin/cfg"; : > "$sib/admin/cfg/settings.py"
: > "$sib/api/requirements.txt"
: > "$sib/dashboard/package.json"
out="$(run_list "$sib")"
for d in . api; do
  if has_pair "$out" python "$d"; then note "siblings: python $d detected"
  else error "siblings: python $d missing from [$out]"; fi
done
# admin/ has manage.py: a django project, checked as django rather than python.
if has_pair "$out" django admin && ! has_pair "$out" python admin; then note "siblings: django admin detected"
else error "siblings: want django admin and no python admin in [$out]"; fi
if has_pair "$out" node dashboard; then note "siblings: node dashboard detected"
else error "siblings: node dashboard missing from [$out]"; fi

# Several Go modules beside a root one. Go modules are independent build units
# however they nest, so every one of them is its own project.
gomod="$tmp/gomods"
mkdir -p "$gomod/scanner" "$gomod/tools/speedtest"
: > "$gomod/go.mod"; : > "$gomod/scanner/go.mod"; : > "$gomod/tools/speedtest/go.mod"
out="$(run_list "$gomod")"
for d in . scanner tools/speedtest; do
  if has_pair "$out" go "$d"; then note "go modules: $d detected"
  else error "go modules: $d missing from [$out]"; fi
done

# ---------------------------------------------------------------------------
# Regressions found reviewing the sibling-projects fix
# ---------------------------------------------------------------------------

# Someone else's repository nested in ours. A submodule is tracked, so the
# ignore filter says "not ignored" -- yet running the gate inside it builds a
# virtualenv in upstream's working tree and tests upstream's code.
if command -v git >/dev/null 2>&1; then
  sub="$tmp/submodule"
  mkdir -p "$sub/third_party/upstream"
  git -C "$sub" init -q 2>/dev/null
  : > "$sub/requirements.txt"
  : > "$sub/third_party/upstream/requirements.txt"
  # a submodule worktree is marked by .git being a FILE, not a directory
  printf 'gitdir: ../../.git/modules/upstream\n' > "$sub/third_party/upstream/.git"
  out="$(run_list "$sub")"
  if has_pair "$out" python .; then note "submodule: our own project is detected"
  else error "submodule: root project missing from [$out]"; fi
  if has_pair "$out" python third_party/upstream; then
    error "submodule: upstream code was detected as our project, got [$out]"
  else note "submodule: upstream code is not our project"; fi
else
  note "SKIP: submodule case needs git"
fi

# A Flutter app at the repository root must not swallow an unrelated Gradle
# project elsewhere in the tree. It owns android/, and nothing else.
fgs="$tmp/flutter_gradle_sibling"
mkdir -p "$fgs/android" "$fgs/wear"
: > "$fgs/pubspec.yaml"; : > "$fgs/android/gradlew"
: > "$fgs/wear/gradlew"; : > "$fgs/wear/settings.gradle"
out="$(run_list "$fgs")"
if has_pair "$out" gradle android; then
  error "flutter at root: android/ is built by the app and should collapse, got [$out]"
else note "flutter at root: the app's own android/ still collapses"; fi
if has_pair "$out" gradle wear; then note "flutter at root: a standalone gradle module survives"
else error "flutter at root: standalone wear/ was dropped, got [$out]"; fi

# The ignore filter has to cover the Podfile loop too, or an ignored stale copy
# returns as an ios project -- and an ios check is an Xcode build.
if command -v git >/dev/null 2>&1; then
  ign2="$tmp/ignored_ios"
  mkdir -p "$ign2/ios" "$ign2/stale/ios"
  git -C "$ign2" init -q 2>/dev/null
  printf '/stale\n' > "$ign2/.gitignore"
  : > "$ign2/pubspec.yaml"; : > "$ign2/ios/Podfile"
  : > "$ign2/stale/pubspec.yaml"; : > "$ign2/stale/ios/Podfile"
  out="$(run_list "$ign2")"
  if has_pair "$out" ios .; then note "ignored ios: the real app is detected"
  else error "ignored ios: real app missing from [$out]"; fi
  if has_pair "$out" ios stale; then
    error "ignored ios: a gitignored copy became an ios project, got [$out]"
  else note "ignored ios: the ignored copy is not an ios project"; fi
else
  note "SKIP: ignored-ios case needs git"
fi

# "workspaces" appearing as a VALUE does not declare a workspace. A substring
# grep matched it and dropped every sibling package silently.
kw="$tmp/keywords_not_workspace"
mkdir -p "$kw/packages/one"
printf '{"name":"root","keywords":["monorepo","workspaces"],"private":true}\n' > "$kw/package.json"
: > "$kw/packages/one/package.json"
out="$(run_list "$kw")"
if has_pair "$out" node packages/one; then
  note "keywords: a workspaces keyword does not own a sibling package"
else
  error "keywords: sibling package dropped by a value that is not a key, got [$out]"
fi

# Cargo accepts an indented table header; missing it checks the workspace twice.
ind="$tmp/indented_workspace"
mkdir -p "$ind/crates/one"
printf '# root\n  [workspace]\nmembers = ["crates/one"]\n' > "$ind/Cargo.toml"
: > "$ind/crates/one/Cargo.toml"
out="$(run_list "$ind")"
if has_pair "$out" rust crates/one; then
  error "indented [workspace]: member should collapse into the root, got [$out]"
else note "indented [workspace]: still recognised as a workspace root"; fi

# A pnpm workspace root does install and test its members, so checking both runs
# the same tests twice. Four of this fleet's five workspaces declare membership
# only in pnpm-workspace.yaml, with no "workspaces" key in package.json.
pnpmws="$tmp/pnpmws"
mkdir -p "$pnpmws/packages/one"
: > "$pnpmws/package.json"; : > "$pnpmws/pnpm-workspace.yaml"; : > "$pnpmws/packages/one/package.json"
out="$(run_list "$pnpmws")"
if has_pair "$out" node .; then note "pnpm workspace: root detected"
else error "pnpm workspace: root missing from [$out]"; fi
if has_pair "$out" node packages/one; then error "pnpm workspace: member should be owned by the root, got [$out]"
else note "pnpm workspace: member collapses into the root"; fi

# The same, declared the npm/yarn way.
npmws="$tmp/npmws"
mkdir -p "$npmws/packages/one"
printf '{"workspaces":["packages/*"]}\n' > "$npmws/package.json"
: > "$npmws/packages/one/package.json"
out="$(run_list "$npmws")"
if has_pair "$out" node packages/one; then error "npm workspace: member should be owned by the root, got [$out]"
else note "npm workspace: member collapses into the root"; fi

# A Cargo workspace root builds and tests its members.
cargows="$tmp/cargows"
mkdir -p "$cargows/crates/one"
printf '[workspace]\nmembers = ["crates/one"]\n' > "$cargows/Cargo.toml"
: > "$cargows/crates/one/Cargo.toml"
out="$(run_list "$cargows")"
if has_pair "$out" rust crates/one; then error "cargo workspace: member should be owned by the root, got [$out]"
else note "cargo workspace: member collapses into the root"; fi

# A plain package.json at the root declares no workspace, so a package beside it
# is a separate project and must be checked.
plainnode="$tmp/plainnode"
mkdir -p "$plainnode/sub"
printf '{"name":"root"}\n' > "$plainnode/package.json"
: > "$plainnode/sub/package.json"
out="$(run_list "$plainnode")"
if has_pair "$out" node sub; then note "plain node root: the sibling package is its own project"
else error "plain node root: sub missing from [$out]"; fi

# The Flutter/Gradle exception is unrelated and must survive: `flutter build`
# already runs the Gradle build, so a second pass doubles the slowest step.
fg="$tmp/flutter_gradle"
mkdir -p "$fg/android"
: > "$fg/pubspec.yaml"; : > "$fg/android/gradlew"
out="$(run_list "$fg")"
if has_pair "$out" flutter .; then note "flutter/gradle: flutter detected"
else error "flutter/gradle: no flutter pair in [$out]"; fi
if has_pair "$out" gradle android; then error "flutter/gradle: android tree should collapse into the Flutter app, got [$out]"
else note "flutter/gradle: the android tree still collapses"; fi

# A path the repository ignores is not a project. A stale copy left beside the
# real one is the common case, and it only became visible once sibling projects
# stopped being dropped.
if command -v git >/dev/null 2>&1; then
  ign="$tmp/ignored"
  mkdir -p "$ign/stale"
  git -C "$ign" init -q 2>/dev/null
  printf '/stale\n' > "$ign/.gitignore"
  : > "$ign/go.mod"; : > "$ign/stale/go.mod"
  out="$(run_list "$ign")"
  if has_pair "$out" go .; then note "gitignored: the real module is detected"
  else error "gitignored: root module missing from [$out]"; fi
  if has_pair "$out" go stale; then error "gitignored: an ignored directory was detected as a project, got [$out]"
  else note "gitignored: the ignored copy is not a project"; fi
else
  note "SKIP: gitignored-copy case needs git"
fi


if [[ "$failures" -eq 0 ]]; then
  note "ALL PASSED"; exit 0
fi
note "$failures check(s) failed."; exit 1
