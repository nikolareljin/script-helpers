#!/usr/bin/env bash
# SCRIPT: ci_wp_build_test.sh
# DESCRIPTION: Tests the guards, the staging excludes and the docker argv of scripts/ci_wp_build.sh.
# USAGE: bash tests/ci_wp_build_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_wp_build_test.sh
# ----------------------------------------------------
#
# The build removes and rewrites its staging tree, so --out-dir reaches `rm -rf`
# and is asserted first. The rest is what ships being wrong rather than absent:
# a package carrying node_modules, a zip named after a bundled library's version,
# a tree with no plugin file at its root. None of that fails the build, so
# nothing but a test catches it.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

SCRIPT="scripts/ci_wp_build.sh"
failures=0
note()  { echo "[ci_wp_build_test] $*"; }
# A failure prints the output under test, hostile lines included. Shown so
# that none runs as a workflow command in the log of the CI running this test.
error() {
  printf '%s\n' "[ci_wp_build_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf "$tmp"; fi' EXIT

# A plugin, as the script expects to find one: a header at the root, plus the
# development files a package must not carry.
make_plugin() {   # <dir> [version]
  local dir="$1" version="${2:-1.2.3}"
  mkdir -p "$dir/includes" "$dir/tests" "$dir/node_modules/left-pad" "$dir/.git"
  cat > "$dir/my-plugin.php" <<EOF
<?php
/**
 * Plugin Name: My Plugin
 * Version: ${version}
 */
EOF
  : > "$dir/includes/thing.php"
  : > "$dir/tests/test-thing.php"
  : > "$dir/node_modules/left-pad/index.js"
  : > "$dir/.git/HEAD"
  : > "$dir/composer.lock"
}

# ---------------------------------------------------------------------------
# 1. Refusals, before anything is removed.
# ---------------------------------------------------------------------------
out="$(bash "$SCRIPT" --workdir "$tmp/not-here" 2>&1)"
if grep -q -- "--workdir does not exist" <<<"$out"; then
  note "a missing --workdir is refused"
else
  error "a missing --workdir was not refused: $out"
fi

make_plugin "$tmp/guard"
out="$(bash "$SCRIPT" --workdir "$tmp/guard" --out-dir "$tmp/guard" 2>&1)"
if grep -q -- "--out-dir must not be" <<<"$out"; then
  note "--out-dir equal to the plugin directory is refused"
else
  error "--out-dir equal to the plugin directory was accepted: $out"
fi

# The same mistake one level up: staging into the parent would rm -rf a sibling
# and rsync the plugin into itself.
out="$(bash "$SCRIPT" --workdir "$tmp/guard" --out-dir "$tmp" 2>&1)"
if grep -q -- "--out-dir must not be" <<<"$out"; then
  note "an --out-dir containing the plugin is refused"
else
  error "an --out-dir containing the plugin was accepted: $out"
fi

out="$(bash "$SCRIPT" --workdir "$tmp/guard" --out-dir "$tmp/o" \
        --exclude-from "$tmp/no-such-file" --composer-command '' 2>&1)"
if grep -q -- "--exclude-from not found" <<<"$out"; then
  note "a missing --exclude-from is refused"
else
  error "a missing --exclude-from was accepted: $out"
fi

# --slug is appended to the validated --out-dir to form the path that is
# rm -rf'd, so a slash in it walks back out: --slug ../keepme removed a sibling
# directory that --out-dir was never allowed to name. The assertion is that the
# bystander is still there, not that the message changed.
mkdir -p "$tmp/trav/keepme"
: > "$tmp/trav/keepme/important.txt"
make_plugin "$tmp/trav/p"
bash "$SCRIPT" --workdir "$tmp/trav/p" --slug "../keepme" --out-dir "$tmp/trav/stage" \
  --composer-command '' --zip false >/dev/null 2>&1
rc=$?
if [[ -f "$tmp/trav/keepme/important.txt" && $rc -ne 0 ]]; then
  note "a --slug containing a slash is refused, and the sibling directory survives"
elif [[ ! -f "$tmp/trav/keepme/important.txt" ]]; then
  error "--slug ../keepme removed a directory outside --out-dir"
else
  error "--slug ../keepme was not refused (exit ${rc})"
fi

for bad in "." ".." "a/b" ".hidden" "-rf"; do
  if bash "$SCRIPT" --workdir "$tmp/trav/p" --slug "$bad" --out-dir "$tmp/trav/stage" \
       --composer-command '' --zip false >/dev/null 2>&1; then
    error "--slug '${bad}' was accepted"
  else
    note "--slug '${bad}' is refused"
  fi
done

# An empty --slug is not an error: it falls back to the directory name.
out="$(bash "$SCRIPT" --workdir "$tmp/trav/p" --slug "" --out-dir "$tmp/trav/stage2" \
        --composer-command '' --zip false 2>&1)"
if [[ -d "$tmp/trav/stage2/p" ]]; then
  note "an empty --slug falls back to the plugin directory name"
else
  error "an empty --slug did not fall back to the directory name: $out"
fi

# The version reaches the zip path, which is rm -f'd, and it arrives from a
# plugin header this script did not write.
out="$(bash "$SCRIPT" --workdir "$tmp/trav/p" --version "../evil" --out-dir "$tmp/trav/stage3" \
        --composer-command '' 2>&1)"
if grep -q -- "--version must not contain a path" <<<"$out"; then
  note "a --version carrying path characters is refused"
else
  error "a --version carrying path characters was accepted: $out"
fi

make_plugin "$tmp/badhdr" "../../evil"
out="$(bash "$SCRIPT" --workdir "$tmp/badhdr" --out-dir "$tmp/obh" --composer-command '' 2>&1)"
if grep -q "not usable in a file name" <<<"$out"; then
  note "a Version: header carrying path characters is refused"
else
  error "a Version: header carrying path characters was accepted: $out"
fi

# The other direction. The first version of this guard demanded letters,
# digits, dot, dash and underscore, which refused a checkout in a directory
# called "My Plugin" and a header reading "1.0 beta" -- correct input, and a
# check that fires on correct input gets switched off. Only a path, an empty
# name and a leading dash are dangerous.
mkdir -p "$tmp/sp/My Plugin"
cat > "$tmp/sp/My Plugin/my-plugin.php" <<'EOF'
<?php
/**
 * Plugin Name: My Plugin
 * Version: 1.0 beta
 */
EOF
out="$(bash "$SCRIPT" --workdir "$tmp/sp/My Plugin" --out-dir "$tmp/spout" --composer-command '' 2>&1)"
if [[ -f "$tmp/spout/My Plugin-1.0 beta.zip" ]]; then
  note "a directory name and a version carrying a space are built, not refused"
else
  error "a space in the directory name or the version was refused: ${out##*$'\n'}"
fi

# --zip took any value and made a zip only for "true", so --zip yes silently
# produced no archive and still reported success.
out="$(bash "$SCRIPT" --workdir "$tmp/trav/p" --out-dir "$tmp/trav/stage4" \
        --composer-command '' --zip yes 2>&1)"
if grep -q -- "--zip must be true or false" <<<"$out"; then
  note "--zip with a value that is not true or false is refused"
else
  error "--zip yes was accepted and silently produced no archive: $out"
fi

# ---------------------------------------------------------------------------
# 2. The version. It names the zip, so the wrong one ships under the wrong name.
# ---------------------------------------------------------------------------
mkdir -p "$tmp/nover"
: > "$tmp/nover/plugin.php"
out="$(bash "$SCRIPT" --workdir "$tmp/nover" --out-dir "$tmp/o2" --composer-command '' 2>&1)"
if grep -q "No Version: header found" <<<"$out"; then
  note "a plugin with no Version: header is refused"
else
  error "a plugin with no Version: header was accepted: $out"
fi

# A bundled library ships its own header. Taking the first Version: in glob
# order picks that one -- "autoload.php 0.1.0" sorts before "my-plugin.php
# 3.4.1" -- and names the package after a dependency.
make_plugin "$tmp/two" "3.4.1"
cat > "$tmp/two/autoload.php" <<'EOF'
<?php
/**
 * Bundled library shim.
 * Version: 0.1.0
 */
EOF
out="$(bash "$SCRIPT" --workdir "$tmp/two" --out-dir "$tmp/o3" --composer-command '' --zip false 2>&1)"
if grep -q "Building two 3.4.1" <<<"$out"; then
  note "the version comes from the file carrying Plugin Name:"
else
  error "the version was taken from a bundled header: $(grep -i building <<<"$out")"
fi

# ---------------------------------------------------------------------------
# 3. Staging. What is in the tree is what installs.
# ---------------------------------------------------------------------------
make_plugin "$tmp/pkg"
out="$(bash "$SCRIPT" --workdir "$tmp/pkg" --out-dir "$tmp/out" --composer-command '' 2>&1)"
stage="$tmp/out/pkg"
if [[ ! -d "$stage" ]]; then
  error "nothing was staged, so the exclude assertions prove nothing: $out"
else
  for gone in ".git" "tests" "node_modules" "composer.lock"; do
    if [[ -e "$stage/$gone" ]]; then
      error "${gone} is in the package"
    else
      note "${gone} is excluded"
    fi
  done
  # And the plugin itself survived the excludes.
  for kept in "my-plugin.php" "includes/thing.php"; do
    [[ -e "$stage/$kept" ]] || error "${kept} is missing from the package"
  done
  [[ -e "$stage/my-plugin.php" && -e "$stage/includes/thing.php" ]] \
    && note "the plugin's own files are kept"
fi

# The zip is named from the header version, so the archive and what installs
# agree.
if [[ -f "$tmp/out/pkg-1.2.3.zip" ]]; then
  note "the zip is named from the header version"
else
  error "no pkg-1.2.3.zip: $(find "$tmp/out" -maxdepth 1 -name '*.zip' 2>/dev/null | tr '\n' ' ')"
fi

# An --out-dir inside the plugin is copied into the package by rsync unless it
# is excluded: --out-dir dist produced dist/<slug>/dist. The default list
# carries "build", so the default hides this and every other name shows it.
make_plugin "$tmp/inside"
( cd "$tmp/inside" && bash "$ROOT_DIR/$SCRIPT" --workdir . --slug inside \
    --out-dir dist --composer-command '' --zip false >/dev/null 2>&1 )
if [[ ! -d "$tmp/inside/dist/inside" ]]; then
  error "nothing was staged, so the nesting assertion proves nothing"
elif [[ -e "$tmp/inside/dist/inside/dist" ]]; then
  error "the out-dir was copied into the package (dist/inside/dist)"
else
  note "an out-dir inside the plugin is not copied into the package"
fi

# .distignore replaces the default list rather than adding to it: it is the
# plugin's statement of what ships, and a default that cannot be turned off is
# not a default.
make_plugin "$tmp/di"
printf 'includes\n' > "$tmp/di/.distignore"
bash "$SCRIPT" --workdir "$tmp/di" --out-dir "$tmp/odi" --composer-command '' --zip false >/dev/null 2>&1
if [[ ! -d "$tmp/odi/di" ]]; then
  error "nothing was staged, so the .distignore assertion proves nothing"
elif [[ -e "$tmp/odi/di/includes" ]]; then
  error ".distignore was not applied: includes/ is in the package"
elif [[ ! -d "$tmp/odi/di/tests" ]]; then
  error ".distignore was applied but the default list was applied as well"
else
  note ".distignore replaces the default exclude list"
fi

# .git and the exclude file itself are excluded whichever list is in use. A
# .distignore that forgets .git shipped the whole repository history inside the
# plugin, and the package carried the .distignore as well.
for floor in ".git" ".distignore"; do
  if [[ -e "$tmp/odi/di/$floor" ]]; then
    error "${floor} is in the package built from a .distignore that does not list it"
  else
    note "${floor} is excluded even though .distignore does not list it"
  fi
done

# A tree with no PHP file at its root does not load as a plugin. WordPress
# reads the header from a file directly inside the plugin directory; without
# one the package installs and does nothing.
mkdir -p "$tmp/nophp/includes"
: > "$tmp/nophp/includes/only.php"
out="$(bash "$SCRIPT" --workdir "$tmp/nophp" --version 1.0.0 --out-dir "$tmp/onophp" \
        --composer-command '' 2>&1)"
rc=$?
if [[ $rc -ne 0 ]] && grep -q "would not load as a plugin" <<<"$out"; then
  note "a staged tree with no root PHP file fails the build"
else
  error "a tree with no root PHP file was packaged (exit ${rc})"
fi

# rsync and zip produce the package. Missing, they used to fail after the
# dependency install had already run, with "command not found" and no clue
# which step wanted them. Slim PHP images ship neither.
#
# The PATH is built with `type -P`, not `command -v`: for a shell function --
# and some environments wrap grep and find -- `command -v` prints the name
# rather than a path, and the symlink is dangling. The control run below is
# what proves the minimal PATH is usable at all; without it every assertion
# here passes for the wrong reason.
minbin="$tmp/minbin"
mkdir -p "$minbin"
min_tools="bash grep sed rsync find wc tr du mkdir rm basename id dirname cat zip"
min_absent=""
for c in $min_tools; do
  src="$(type -P "$c" 2>/dev/null)"
  if [[ -n "$src" ]]; then
    ln -sf "$src" "$minbin/$c"
  else
    min_absent="${min_absent} ${c}"
  fi
done

# A failing control is a finding unless this machine is genuinely missing one
# of the tools. Treating it as a skip either way is how a regression hides: the
# check went back to calling `ls`, the control failed, and the suite reported
# a clean pass because it read that as an incomplete machine.
make_plugin "$tmp/minp"
if ! minout="$(PATH="$minbin" bash "$SCRIPT" --workdir "$tmp/minp" --out-dir "$tmp/minout" \
     --composer-command '' 2>&1)"; then
  if [[ -n "$min_absent" ]]; then
    note "not on this machine:${min_absent} -- skipping the preflight assertions"
  else
    error "a valid plugin failed to build on a PATH holding only ${min_tools// /, }: ${minout##*$'\n'}"
  fi
else
  note "control: a build succeeds on the minimal PATH"

  # The size comes from `du -h` trimmed in the shell. Piping it through cut
  # printed an empty size where cut was absent, and did not fail the build,
  # because the failure was inside a command substitution.
  if grep -qE 'Wrote .*\([0-9]' <<<"$minout"; then
    note "the zip size is reported, with no external cut"
  else
    error "the zip size is empty: $(grep Wrote <<<"$minout")"
  fi

  rm -f "$minbin/zip"
  out="$(PATH="$minbin" bash "$SCRIPT" --workdir "$tmp/minp" --out-dir "$tmp/minout2" \
          --composer-command '' 2>&1)"
  if grep -q "Missing on PATH: zip" <<<"$out"; then
    note "a missing zip is reported before the dependency install runs"
  else
    error "a missing zip was not reported up front: $out"
  fi

  # ...and only when a zip was asked for.
  if PATH="$minbin" bash "$SCRIPT" --workdir "$tmp/minp" --out-dir "$tmp/minout3" \
       --composer-command '' --zip false >/dev/null 2>&1; then
    note "a missing zip does not block a build that was not going to zip"
  else
    error "--zip false still required zip on PATH"
  fi

  rm -f "$minbin/rsync"
  out="$(PATH="$minbin" bash "$SCRIPT" --workdir "$tmp/minp" --out-dir "$tmp/minout4" \
          --composer-command '' --zip false 2>&1)"
  if grep -q "Missing on PATH: rsync" <<<"$out"; then
    note "a missing rsync is reported up front"
  else
    error "a missing rsync was not reported up front: $out"
  fi
fi

# ---------------------------------------------------------------------------
# 3b. A failing toolchain step, and symlinks.
# ---------------------------------------------------------------------------
# `set -e` ended the run on the INFO line that announced the command, so the
# log's last line was "Production dependencies (host): composer install ..."
# and nothing said it had failed. The command's own exit code is kept: a caller
# reading 3 rather than 1 can tell a failed install from a failed build.
make_plugin "$tmp/failstep"
out="$(bash "$SCRIPT" --workdir "$tmp/failstep" --out-dir "$tmp/ofail" \
        --composer-command 'exit 3' 2>&1)"
rc=$?
if [[ $rc -eq 3 ]] && grep -q "Production dependencies failed (exit 3)" <<<"$out"; then
  note "a failing dependency step is named, and its exit code is kept"
else
  error "a failing dependency step gave exit ${rc} and: ${out##*$'\n'}"
fi
if [[ -f "$tmp/ofail/failstep-1.2.3.zip" ]]; then
  error "a package was produced although the dependency install failed"
else
  note "no package is produced when a step fails"
fi

printf '{"name":"x"}\n' > "$tmp/failstep/package.json"
out="$(bash "$SCRIPT" --workdir "$tmp/failstep" --out-dir "$tmp/ofail2" \
        --composer-command '' --asset-command 'exit 4' 2>&1)"
rc=$?
if [[ $rc -eq 4 ]] && grep -q "Front-end assets failed (exit 4)" <<<"$out"; then
  note "a failing asset build is named, and its exit code is kept"
else
  error "a failing asset build gave exit ${rc} and: ${out##*$'\n'}"
fi
rm -f "$tmp/failstep/package.json"

# The staged tree and the zip do not represent a symlink the same way, so left
# alone the two artifacts are different plugins. `zip` without -y follows a
# link and stores the target's content, and skips a broken one with no message.
make_plugin "$tmp/lnk"
mkdir -p "$tmp/lnk/lib"
printf 'OUTSIDE\n' > "$tmp/outside-secret.txt"
ln -s "$tmp/outside-secret.txt" "$tmp/lnk/lib/config.txt"
out="$(bash "$SCRIPT" --workdir "$tmp/lnk" --out-dir "$tmp/olnk" --composer-command '' 2>&1)"
rc=$?
if [[ $rc -ne 0 ]] && grep -q "outside the plugin" <<<"$out"; then
  note "a symlink leaving the plugin is refused"
elif [[ -f "$tmp/olnk/lnk-1.2.3.zip" ]] \
     && grep -q OUTSIDE <<< "$(unzip -p "$tmp/olnk/lnk-1.2.3.zip" 'lnk/lib/config.txt' 2>/dev/null)"; then
  error "the zip carries the content of a file from outside the plugin"
else
  error "a symlink leaving the plugin was not refused (exit ${rc})"
fi

rm -f "$tmp/lnk/lib/config.txt"
ln -s "../../nowhere.txt" "$tmp/lnk/lib/gone.txt"
out="$(bash "$SCRIPT" --workdir "$tmp/lnk" --out-dir "$tmp/olnk2" --composer-command '' 2>&1)"
if grep -q "points at nothing" <<<"$out"; then
  note "a broken symlink is refused rather than silently dropped by zip"
else
  error "a broken symlink was packaged: ${out##*$'\n'}"
fi

# An internal link is legitimate, and becomes a real file so the tree and the
# archive hold the same thing. WordPress extracts with ZipArchive, which writes
# a symlink entry as a regular file holding the target path.
rm -f "$tmp/lnk/lib/gone.txt"
ln -s "../my-plugin.php" "$tmp/lnk/lib/alias.php"
out="$(bash "$SCRIPT" --workdir "$tmp/lnk" --out-dir "$tmp/olnk3" --composer-command '' 2>&1)"
if [[ ! -f "$tmp/olnk3/lnk-1.2.3.zip" ]]; then
  error "a plugin with an internal symlink did not build: ${out##*$'\n'}"
elif [[ -L "$tmp/olnk3/lnk/lib/alias.php" ]]; then
  error "the package still contains a symlink; ZipArchive would write it as a text file"
elif ! grep -q "Plugin Name" <<< "$(unzip -p "$tmp/olnk3/lnk-1.2.3.zip" 'lnk/lib/alias.php' 2>/dev/null)"; then
  error "the zip entry for the resolved link does not carry the file's content"
else
  note "an internal symlink is resolved into a regular file in both the tree and the zip"
fi

# A newline in a file name made `find` print what looked like two paths.
# readlink then failed on the fragment and `set -e` ended the build with exit 1
# and no message at all, while the link that should have been refused was never
# examined. The assertion is that the reason is reported, not merely that the
# exit code is non-zero -- a silent exit 1 satisfies the second.
nl_name="$(printf 'evil\nname.txt')"
rm -f "$tmp/lnk/lib/alias.php"
ln -s "$tmp/outside-secret.txt" "$tmp/lnk/lib/${nl_name}"
out="$(bash "$SCRIPT" --workdir "$tmp/lnk" --out-dir "$tmp/olnk4" --composer-command '' 2>&1)"
if grep -q "outside the plugin" <<<"$out"; then
  note "a newline in the file name does not hide an unsafe symlink"
else
  error "an unsafe symlink named with a newline was not reported: ${out##*$'\n'}"
fi

# ...and the same name on a safe link still builds.
rm -f "$tmp/lnk/lib/${nl_name}"
ln -s "../my-plugin.php" "$tmp/lnk/lib/$(printf 'odd\nname.php')"
out="$(bash "$SCRIPT" --workdir "$tmp/lnk" --out-dir "$tmp/olnk5" --composer-command '' 2>&1)"
if [[ -f "$tmp/olnk5/lnk-1.2.3.zip" ]]; then
  note "a safe symlink named with a newline is packaged"
else
  error "a safe symlink named with a newline broke the build: ${out##*$'\n'}"
fi
rm -f "$tmp/lnk/lib/$(printf 'odd\nname.php')"

# The second pass only runs when there was a link to resolve.
make_plugin "$tmp/nolnk"
out="$(bash "$SCRIPT" --workdir "$tmp/nolnk" --out-dir "$tmp/onolnk" --composer-command '' 2>&1)"
if grep -q "Resolving internal symlinks" <<<"$out"; then
  error "the resolve pass ran for a plugin with no symlinks"
else
  note "the resolve pass is skipped when there are no symlinks"
fi

# ---------------------------------------------------------------------------
# 4. The docker argv, when the toolchains run in containers.
# ---------------------------------------------------------------------------
mkdir -p "$tmp/bin"
cat > "$tmp/bin/docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "$tmp/argv"
EOF
chmod +x "$tmp/bin/docker"

make_plugin "$tmp/dk"
: > "$tmp/argv"
PATH="$tmp/bin:$PATH" bash "$SCRIPT" --workdir "$tmp/dk" --out-dir "$tmp/odk" \
  --php-image php:8.3-cli --zip false >/dev/null 2>&1

if [[ ! -s "$tmp/argv" ]]; then
  error "docker was never called, so the argv assertions prove nothing"
else
  # A login shell sources /etc/profile and replaces PATH, which loses the
  # composer a php image puts on it. Same lesson as ci_go.sh.
  if grep -qx -- '-lc' "$tmp/argv"; then
    error "the build runs through a login shell (-lc)"
  elif grep -qx -- '-c' "$tmp/argv"; then
    note "the build runs with bash -c"
  else
    error "no bash shell flag reached docker"
  fi

  # composer and npm both write into the working directory. Root-owned, those
  # files cannot be deleted afterwards without Docker, in the caller's own
  # repository.
  if grep -qx -- '-u' "$tmp/argv" && grep -qx -- "$(id -u):$(id -g)" "$tmp/argv"; then
    note "the build container runs as the invoking user"
  else
    error "no -u reached docker; vendor/ would be root-owned"
  fi

  # A uid the image does not know has no home directory, and composer fails
  # with "cannot create cache directory" before it installs anything.
  if grep -qx -- 'HOME=/tmp' "$tmp/argv"; then
    note "HOME is set for that uid"
  else
    error "no HOME reached docker; composer has nowhere to cache"
  fi

  grep -q -- '/work' "$tmp/argv" || error "argv is missing the /work mount"
fi

# --docker-user '' leaves the array empty, and bash 3.2 (which macOS ships)
# refuses "${arr[@]}" on an empty array under set -u.
: > "$tmp/argv"
out="$(PATH="$tmp/bin:$PATH" bash "$SCRIPT" --workdir "$tmp/dk" --out-dir "$tmp/odk2" \
        --php-image php:8.3-cli --docker-user "" --zip false 2>&1)"
if grep -qi "unbound variable" <<<"$out"; then
  error "an empty --docker-user expands an empty array unsafely: $(grep -i unbound <<<"$out" | sed -n 1p)"
elif [[ ! -s "$tmp/argv" ]]; then
  error "docker was never called with --docker-user ''"
elif grep -qx -- '-u' "$tmp/argv"; then
  error "--docker-user '' still passed -u"
else
  note "--docker-user '' runs as the image default"
fi

# ---------------------------------------------------------------------------
# 5. The asset step runs on the evidence that there is one to run.
# ---------------------------------------------------------------------------
make_plugin "$tmp/noassets"
out="$(bash "$SCRIPT" --workdir "$tmp/noassets" --out-dir "$tmp/ona" \
        --composer-command '' --zip false 2>&1)"
if grep -q "Front-end assets: skipped (no package.json)" <<<"$out"; then
  note "the asset build is skipped without a package.json"
else
  error "the asset build was not skipped for a plugin with no package.json"
fi

make_plugin "$tmp/assets"
printf '{"name":"x"}\n' > "$tmp/assets/package.json"
out="$(bash "$SCRIPT" --workdir "$tmp/assets" --out-dir "$tmp/oa" --composer-command '' \
        --asset-command 'echo BUILT_ASSETS' --zip false 2>&1)"
if grep -q "BUILT_ASSETS" <<<"$out"; then
  note "the asset build runs when package.json is present"
else
  error "the asset build did not run for a plugin with a package.json: $out"
fi

# ---------------------------------------------------------------------------
# 6. Plugin text in the log runs no GitHub workflow command.
# ---------------------------------------------------------------------------
# commands: what a runner would run from $out (see
# tests/fixtures/workflow_commands.awk). "BLOCKS: <n>" alone means none.
commands() { tr '\r' '\n' <<<"$out" | awk -f "$ROOT_DIR/tests/fixtures/workflow_commands.awk"; }
expect_commands() {   # <expected> <label>
  local got; got="$(commands)"
  if [[ "$got" == "$1" ]]; then note "ok: $2"; else error "$2: want [$1], got [$got] from:"$'\n'"$out"; fi
}
expect_line() {   # <ERE> <label>
  if grep -E -- "$1" <<<"$out" >/dev/null; then note "ok: $2"; else error "$2: no line matches [$1] in:"$'\n'"$out"; fi
}
# The stand-in prints every shape of command, a CR-split line, a CRLF line, a
# line on stderr and no final newline, and exits with HOSTILE_RC.
hostile="$ROOT_DIR/tests/fixtures/hostile_tool.sh"

# The composer step on the host, failing.
make_plugin "$tmp/h1"
out="$(GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h1" --out-dir "$tmp/oh1" --zip false \
        --composer-command "HOSTILE_RC=3 bash '$hostile'" 2>&1)"; rc=$?
[[ $rc -eq 3 ]] && note "ok: composer output, CI: the step's exit code 3 is kept" || error "composer output, CI: exit $rc, want 3"
expect_line '^composer: ::error::pwned$' "composer output, CI: every line has the prefix"
expect_commands "BLOCKS: 1" "composer output, CI: one closed stop-commands block, no command outside it"
expect_line '\[ERROR\].*Production dependencies failed \(exit 3\)' "composer output, CI: the next message starts its own line"
out="$(env -u GITHUB_ACTIONS bash "$SCRIPT" --workdir "$tmp/h1" --out-dir "$tmp/oh1" --zip false \
        --composer-command "HOSTILE_RC=3 bash '$hostile'" 2>&1)"; rc=$?
expect_commands "BLOCKS: 0" "composer output, no GITHUB_ACTIONS: no line is a command"
expect_line '^composer: ##\?error\]x$' "composer output: ##[ is broken"
expect_line '^composer: ::notice::no final newline$' "composer output: the last line is not glued to the next message"
out="$(env -u GITHUB_ACTIONS bash "$SCRIPT" --workdir "$tmp/h1" --out-dir "$tmp/oh1" --zip false \
        --composer-command "bash '$hostile'" 2>/dev/null)"
[[ -z "$out" ]] && note "ok: composer output: nothing on stdout" || error "composer output on stdout: $out"

# The asset step on the host, passing: the build goes on.
make_plugin "$tmp/h2"
printf '{"name":"x"}\n' > "$tmp/h2/package.json"
out="$(GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h2" --out-dir "$tmp/oh2" --zip false \
        --composer-command '' --asset-command "bash '$hostile'" 2>&1)"; rc=$?
[[ $rc -eq 0 && -f "$tmp/oh2/h2/my-plugin.php" ]] && note "ok: asset output, CI: the build completes" || error "asset output, CI: exit $rc: $out"
expect_line '^assets: ::error::pwned$' "asset output, CI: every line has the prefix"
expect_commands "BLOCKS: 1" "asset output, CI: one closed block; rsync and find, which print nothing, add none"

# Both steps in containers: docker is the stand-in.
mkdir -p "$tmp/hbin-docker"
cp "$hostile" "$tmp/hbin-docker/docker"; chmod +x "$tmp/hbin-docker/docker"
out="$(PATH="$tmp/hbin-docker:$PATH" GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h2" --out-dir "$tmp/oh2d" --zip false \
        --php-image php:8.3-cli --node-image node:22 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && note "ok: container output, CI: the build completes" || error "container output, CI: exit $rc: $out"
expect_line '^composer: ::error::pwned$' "container output, CI: the composer step has the prefix"
expect_line '^assets: ::error::pwned$' "container output, CI: the asset step has the prefix"
expect_commands "BLOCKS: 2" "container output, CI: two closed blocks, no command outside them"
out="$(PATH="$tmp/hbin-docker:$PATH" HOSTILE_RC=9 env -u GITHUB_ACTIONS bash "$SCRIPT" --workdir "$tmp/h2" --out-dir "$tmp/oh2d" --zip false \
        --php-image php:8.3-cli 2>&1)"; rc=$?
[[ $rc -eq 9 ]] && note "ok: container output: the step's exit code 9 is kept" || error "container output: exit $rc, want 9"
expect_commands "BLOCKS: 0" "container output, no GITHUB_ACTIONS: no line is a command"

# rsync and zip name the plugin's files when they fail.
for tool in rsync zip; do
  mkdir -p "$tmp/hbin-$tool"
  cp "$hostile" "$tmp/hbin-$tool/$tool"; chmod +x "$tmp/hbin-$tool/$tool"
  out="$(PATH="$tmp/hbin-$tool:$PATH" HOSTILE_RC=23 GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h1" --out-dir "$tmp/oh-$tool" \
          --composer-command '' 2>&1)"; rc=$?
  [[ $rc -eq 23 ]] && note "ok: $tool output, CI: its exit code 23 is kept" || error "$tool output, CI: exit $rc, want 23: $out"
  expect_line "^$tool: ::error::pwned\$" "$tool output, CI: every line has the prefix"
  expect_commands "BLOCKS: 1" "$tool output, CI: one closed block, no command outside it"
  out="$(PATH="$tmp/hbin-$tool:$PATH" HOSTILE_RC=23 env -u GITHUB_ACTIONS bash "$SCRIPT" --workdir "$tmp/h1" --out-dir "$tmp/oh-$tool" \
          --composer-command '' 2>&1)"
  expect_commands "BLOCKS: 0" "$tool output, no GITHUB_ACTIONS: no line is a command"
done

# The command in the log is the command as typed: log_info prints with echo -e,
# which ran its backslash escapes and broke the line.
out="$(env -u GITHUB_ACTIONS bash "$SCRIPT" --workdir "$tmp/h1" --out-dir "$tmp/oh1" --zip false \
        --composer-command 'printf "one\ntwo\n" >/dev/null' 2>&1)"
if grep -F -- 'Production dependencies (host): printf "one\ntwo\n" >/dev/null' <<<"$out" >/dev/null; then
  note "ok: a command with backslashes is logged as typed"
else
  error "a command with backslashes is not logged as typed: $out"
fi
out="$(env -u GITHUB_ACTIONS bash "$SCRIPT" --workdir "$tmp/h1" --out-dir "$tmp/oh1" --zip false \
        --composer-command 'printf "one\ntwo\n" >/dev/null; exit 3' 2>&1)"
if grep -F -- 'Production dependencies failed (exit 3): printf "one\ntwo\n" >/dev/null; exit 3' <<<"$out" >/dev/null; then
  note "ok: a failing command with backslashes is named as typed"
else
  error "a failing command with backslashes is not named as typed: $out"
fi

# The same tools when they work and only warn: each stand-in prints the hostile
# text on stderr, then runs the real tool. An internal symlink makes the
# second rsync run. Six calls: find, rsync, find, rsync, zip, du.
mkdir -p "$tmp/hbin-noisy"
for tool in find rsync zip du; do
  real="$(command -v "$tool")"
  printf '#!/usr/bin/env bash\nbash %q >&2 </dev/null\nexec %q "$@"\n' "$hostile" "$real" > "$tmp/hbin-noisy/$tool"
  chmod +x "$tmp/hbin-noisy/$tool"
done
make_plugin "$tmp/h6"
ln -s includes/thing.php "$tmp/h6/alias.php"
out="$(PATH="$tmp/hbin-noisy:$PATH" GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h6" --out-dir "$tmp/oh6" --composer-command '' 2>&1)"; rc=$?
if [[ $rc -eq 0 && -f "$tmp/oh6/h6-1.2.3.zip" && -f "$tmp/oh6/h6/alias.php" && ! -L "$tmp/oh6/h6/alias.php" ]]; then
  note "ok: noisy find, rsync, zip and du, CI: the package is built and the symlink resolved"
else
  error "noisy tools, CI: exit $rc: $out"
fi
expect_commands "BLOCKS: 6" "noisy find, rsync, zip and du, CI: six closed blocks, no command outside them"
expect_line 'Staged 3 file\(s\) in ' "noisy find: its stdout is still counted"
# The size as the script cuts it from the real du, whatever its format here.
want_size="$(du -h "$tmp/oh6/h6-1.2.3.zip")"; want_size="${want_size%%[[:space:]]*}"
if grep -F -- "h6-1.2.3.zip (${want_size})" <<<"$out" >/dev/null; then
  note "ok: noisy du: its stdout is still the size (${want_size})"
else
  error "noisy du: no 'h6-1.2.3.zip (${want_size})' in: $out"
fi
out="$(PATH="$tmp/hbin-noisy:$PATH" env -u GITHUB_ACTIONS bash "$SCRIPT" --workdir "$tmp/h6" --out-dir "$tmp/oh6" --composer-command '' 2>&1)"
expect_commands "BLOCKS: 0" "noisy find, rsync, zip and du, no GITHUB_ACTIONS: no line is a command"

# A Version: header. '##[' is a command anywhere in a line, and log_info prints
# with echo -e, which turns '\n\x3a\x3a' in a value into a line starting '::'.
make_plugin "$tmp/h3" '1.0##[error]v'
out="$(GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h3" --out-dir "$tmp/oh3" --composer-command '' 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && note "ok: a version with ##[ still builds" || error "a version with ##[: exit $rc: $out"
expect_line 'Building h3 1\.0##\?error\]v$' "version header: ##[ is broken"
expect_commands "BLOCKS: 0" "version header with ##[: no line is a command"
# shellcheck disable=SC2016  # the backslashes are the test input
make_plugin "$tmp/h4" '1.0\n\x3a\x3aerror\x3a\x3apwned\n\x23\x23[error]x'
out="$(GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h4" --out-dir "$tmp/oh4" --composer-command '' 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && note "ok: a version with backslashes still builds" || error "a version with backslashes: exit $rc: $out"
expect_line 'Building h4 1\.0\\n\\x3a\\x3aerror\\x3a\\x3apwned\\n\\x23\\x23\[error\]x$' "version header: echo -e escapes stay text"
expect_commands "BLOCKS: 0" "version header with echo -e escapes: no line is a command"
if [[ -f "$tmp/oh4/h4-"'1.0\n\x3a\x3aerror\x3a\x3apwned\n\x23\x23[error]x.zip' ]]; then
  note "ok: the zip keeps the header's version as it is"
else
  error "the zip name changed: $(ls "$tmp/oh4")"
fi

# Symlink names and targets, in the refusal.
make_plugin "$tmp/h5"
# $tmp/outside-secret.txt is the file outside the plugin from section 3.
ln -s "$tmp/outside-secret.txt" "$tmp/h5/##[error]y"
ln -s "$tmp/outside-secret.txt" "$tmp/h5/a"$'\n'"::error::pwned"
ln -s '/nonexistent/##[error]t' "$tmp/h5/dangling"
ln -s '/nonexistent/\n\x3a\x3aerror\x3a\x3aescaped' "$tmp/h5/escaped"
out="$(GITHUB_ACTIONS=true bash "$SCRIPT" --workdir "$tmp/h5" --out-dir "$tmp/oh5" --composer-command '' 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && note "ok: hostile symlinks are refused with exit 1" || error "hostile symlinks: exit $rc, want 1: $out"
expect_line '^  ##\?error\]y -> .*/outside-secret\.txt \(outside the plugin' "symlink name: ##[ is broken"
expect_line '^  a\?:\?error:\?pwned -> .*/outside-secret\.txt \(outside the plugin' "symlink name: a newline is ? and :: is broken"
expect_line '^  dangling -> /nonexistent/##\?error\]t \(points at nothing' "symlink target: ##[ is broken"
expect_line '^  escaped -> /nonexistent/\\n\\x3a\\x3aerror\\x3a\\x3aescaped' "symlink target: echo -e escapes stay text"
expect_commands "BLOCKS: 0" "symlink names and targets: no line is a command"

if [[ $failures -gt 0 ]]; then
  echo "[ci_wp_build_test] FAILED ($failures)" >&2
  exit 1
fi
echo "[ci_wp_build_test] OK"
