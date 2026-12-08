#!/usr/bin/env bash
# SCRIPT: ci_wp_plugin_meta_check_test.sh
# DESCRIPTION: Tests every rule of scripts/ci_wp_plugin_meta_check.sh against a clean generated plugin and broken copies of it.
# USAGE: bash tests/ci_wp_plugin_meta_check_test.sh
# PARAMETERS: No required parameters.
# EXAMPLE: bash tests/ci_wp_plugin_meta_check_test.sh
# ----------------------------------------------------
#
# The clean plugin is generated here, in a path with a space, and must pass.
# Each failing case is a fresh copy with one thing broken; each rule also gets
# correct input that looks like a failure and must not fire. Stray files,
# symlinks and control characters are made at run time, so the repository's
# own gates never see them.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

SCRIPT="$ROOT_DIR/scripts/ci_wp_plugin_meta_check.sh"
failures=0
note()  { echo "[ci_wp_plugin_meta_check_test] $*"; }
# A failure prints the output under test, hostile lines included. Shown so
# that none runs as a workflow command in the log of the CI running this test.
error() {
  printf '%s\n' "[ci_wp_plugin_meta_check_test][ERROR] $*" | tr '\r' '\n' | sed -e 's/##\[/##?/g' -e '2,$s/^/  | /' >&2
  failures=$((failures+1))
}

if [[ ! -f "$SCRIPT" ]]; then
  error "$SCRIPT is missing"
  exit 1
fi

tmp="$(mktemp -d)"
# Guarded: a subshell inherits this trap. See tests/run_bounded_test.sh.
trap 'if [[ ${BASHPID-$$} == "$$" ]]; then rm -rf -- "$tmp"; fi' EXIT

# The checks must not depend on the CI that runs this test, nor on a
# .wp-guards.yml in this repository.
unset CI GITHUB_ACTIONS GITHUB_STEP_SUMMARY GITHUB_WORKSPACE WP_GUARDS_LEVEL WP_GUARDS_RULE_LEVELS
# An empty current directory that holds no plugin: paths in the output are
# then relative to the plugin.
mkdir "$tmp/cwd"
cd "$tmp/cwd" || exit 1

n=0
# mk: a fresh clean plugin; sets d to its directory, <case dir>/my-plugin.
mk() {
  n=$((n + 1))
  d="$tmp/case $n/my-plugin"
  mkdir -p "$d/includes" "$d/languages" "$d/src"
  cat > "$d/my-plugin.php" <<'EOF'
<?php
/**
 * Plugin Name: My Plugin
 * Description: A generated test plugin.
 * Version: 1.2.3
 * Requires at least: 6.0
 * Requires PHP: 7.4
 * Author: Jane Doe
 * License: GPLv2 or later
 * License URI: https://www.gnu.org/licenses/gpl-2.0.html
 * Text Domain: my-plugin
 * Domain Path: /languages
 */

defined( 'ABSPATH' ) || exit;

require_once __DIR__ . '/includes/class-my-plugin.php';
EOF
  cat > "$d/includes/class-my-plugin.php" <<'EOF'
<?php
defined( 'ABSPATH' ) || exit;

class My_Plugin {
	public function label() {
		return __( 'Hello', 'my-plugin' );
	}
}
EOF
  cat > "$d/readme.txt" <<'EOF'
=== My Plugin ===
Contributors: example
Requires at least: 6.0
Tested up to: 6.7
Requires PHP: 7.4
Stable tag: 1.2.3
License: GPLv2 or later
License URI: https://www.gnu.org/licenses/gpl-2.0.html

A generated test plugin.

== Description ==

Does nothing.

== Installation ==

1. Upload it.

== Changelog ==

= 1.2.3 =
* First.
EOF
  cat > "$d/languages/my-plugin.pot" <<'EOF'
msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\n"

msgid "Hello"
msgstr ""
EOF
  printf '<?php\ndefined( %s ) || exit;\ndelete_option( %s );\n' "'WP_UNINSTALL_PLUGIN'" "'my_plugin'" > "$d/uninstall.php"
  {
    echo '                    GNU GENERAL PUBLIC LICENSE'
    echo '                       Version 2, June 1991'
    echo
    echo ' Copyright (C) 1989, 1991 Free Software Foundation, Inc.'
    echo 'the GNU General Public License is intended to guarantee your freedom'
    echo '(Some other Free Software Foundation software is covered by'
    echo 'the GNU Lesser General Public License instead.)'
  } > "$d/LICENSE"
  printf '.my-plugin { color: #000; }\n' > "$d/src/style.css"
}

# set_line <file> <ERE of the line> <new line>: replace matching lines; an
# empty new line deletes them.
set_line() {
  case "$1" in "$tmp"/case*) ;; *) error "set_line: not a generated file: $1"; return 1 ;; esac
  awk -v re="$2" -v new="$3" '$0 ~ re { if (new != "") print new; next } { print }' "$1" > "$tmp/edit.new" \
    && cat "$tmp/edit.new" > "$1"
}

# run <args...>: the script on $d; sets out and rc.
run() { out="$("$SCRIPT" --dir "$d" "$@" 2>&1)"; rc=$?; }

expect() {       # <rc> <grep -E pattern> <label>
  if [[ "$rc" -eq "$1" ]] && grep -E -- "$2" <<<"$out" >/dev/null; then
    note "ok: $3"
  else
    error "$3: want exit $1 and /$2/, got exit $rc:"$'\n'"$out"
  fi
}

refute() {       # <grep -E pattern> <label>
  if grep -E -- "$1" <<<"$out" >/dev/null; then error "$2: unexpected /$1/ in:"$'\n'"$out"; else note "ok: $2"; fi
}

# passes <rule> <label>: exit 0, the rule passed and printed nothing.
passes() {
  expect 0 "^$1 +(error|warn) +pass\$" "$2"
  refute "\\[$1\\]" "$2 (nothing reported)"
}

MAIN=my-plugin.php

# ---------------------------------------------------------------------------
# 1. The clean plugin passes every rule.
# ---------------------------------------------------------------------------
mk; clean_dir="$d"
run
expect 0 'slug: my-plugin, main file: my-plugin.php' "the clean plugin passes"
refute 'ERROR|WARN|fail|not run' "the clean plugin reports nothing"
for r in text-domain requires tested-up-to stable-tag license license-file readme-sections \
         external-services uninstall pot dev-leftovers; do
  expect 0 "^meta\\.$r +(error|warn) +pass\$" "clean: meta.$r passes"
done
expect 0 '^meta\.license-file +warn ' "meta.license-file defaults to warn"
expect 0 '^meta\.uninstall +warn ' "meta.uninstall defaults to warn"
expect 0 '^meta\.pot +error ' "the other rules default to error"

# ---------------------------------------------------------------------------
# 2. meta.text-domain
# ---------------------------------------------------------------------------
mk; set_line "$d/$MAIN" 'Text Domain:' ' * Text Domain: other-plugin'
run
expect 1 "ERROR \\[meta.text-domain\\] $MAIN: Text Domain: 'other-plugin' is not the slug 'my-plugin'" "text-domain: not the slug"
mk; set_line "$d/$MAIN" 'Text Domain:' ''
run
expect 1 'ERROR \[meta.text-domain\] .*no Text Domain: header' "text-domain: missing"
mk; set_line "$d/$MAIN" 'Domain Path:' ' * Domain Path: /lang'
run
expect 1 "ERROR \\[meta.text-domain\\] .*Domain Path: '/lang' is not /languages" "text-domain: another Domain Path"
mk; set_line "$d/$MAIN" 'Domain Path:' ''
run
expect 1 'ERROR \[meta.text-domain\] .*no Domain Path: header, and languages/ exists' "text-domain: languages/ without Domain Path"
# Correct input that must not fire.
mk; set_line "$d/$MAIN" 'Domain Path:' ' * Domain Path: /languages/'
run; passes meta.text-domain "text-domain: a trailing slash on Domain Path"
mk; set_line "$d/$MAIN" 'Domain Path:' ''; rm -rf -- "${d:?}/languages"
set_line "$d/includes/class-my-plugin.php" '__[(]' "		return 'Hello';"
run; passes meta.text-domain "text-domain: no Domain Path and no languages/"
mk; set_line "$d/$MAIN" 'Text Domain:' ' * Text Domain: renamed'; mv "$d/languages/my-plugin.pot" "$d/languages/renamed.pot"
run --slug renamed --main-file "$MAIN"
passes meta.text-domain "text-domain: --slug names the slug"
mk; printf '<?php\n// Text Domain: other\n' > "$d/includes/notes.php"
run; passes meta.text-domain "text-domain: a Text Domain line in another file"

# ---------------------------------------------------------------------------
# 3. meta.requires
# ---------------------------------------------------------------------------
mk; set_line "$d/$MAIN" 'Requires PHP:' ''
run
expect 1 "ERROR \\[meta.requires\\] $MAIN: no Requires PHP: header" "requires: no Requires PHP in the header"
mk; set_line "$d/readme.txt" '^Requires at least:' ''
run
expect 1 'ERROR \[meta.requires\] readme.txt: no Requires at least: line' "requires: no Requires at least in the readme"
mk; set_line "$d/readme.txt" '^Requires PHP:' 'Requires PHP: 8.0'
run
expect 1 "ERROR \\[meta.requires\\] readme.txt: Requires PHP: '8.0' differs from '7.4' in $MAIN" "requires: header and readme differ"
mk; set_line "$d/$MAIN" 'Requires at least:' ' * Requires at least: latest'
run
expect 1 "ERROR \\[meta.requires\\] .*Requires at least: 'latest' is not a version number" "requires: not a version"
mk; rm -f -- "${d:?}/readme.txt"
run
expect 1 'ERROR \[meta.requires\] readme.txt: readme.txt not found' "requires: no readme"
# Correct input that must not fire.
mk
sed 's/$/\r/' "$d/$MAIN" > "$d/m.new" && cat "$d/m.new" > "$d/$MAIN" && rm -f -- "${d:?}/m.new"
sed 's/$/\r/' "$d/readme.txt" > "$d/r.new" && cat "$d/r.new" > "$d/readme.txt" && rm -f -- "${d:?}/r.new"
run
expect 0 '^meta\.requires +error +pass$' "requires: CRLF files"
refute 'ERROR|WARN' "CRLF files report nothing"
mk; set_line "$d/readme.txt" '^Requires PHP:' 'requires php:    7.4   '
printf '\n== Frequently Asked Questions ==\n\nRequires PHP: 5.2 was the old rule.\nTested up to: nothing\nStable tag: 9.9.9\n' >> "$d/readme.txt"
run
expect 0 '^meta\.requires +error +pass$' "requires: lower-case key, padding, and a second line in a later section"
refute 'ERROR|WARN' "a later section's lines are not header lines"
mk; mv "$d/readme.txt" "$d/README.TXT"
run; passes meta.requires "requires: README.TXT"

# ---------------------------------------------------------------------------
# 4. meta.tested-up-to
# ---------------------------------------------------------------------------
mk; set_line "$d/readme.txt" '^Tested up to:' ''
run
expect 1 'ERROR \[meta.tested-up-to\] readme.txt: no Tested up to: line' "tested-up-to: missing"
mk; set_line "$d/readme.txt" '^Tested up to:' 'Tested up to: latest'
run
expect 1 "ERROR \\[meta.tested-up-to\\] .*'latest' is not a version number" "tested-up-to: not a version"
mk; set_line "$d/readme.txt" '^Tested up to:' ''
printf '\n== Frequently Asked Questions ==\n\nTested up to: 6.7\n' >> "$d/readme.txt"
run
expect 1 'ERROR \[meta.tested-up-to\] readme.txt: no Tested up to: line' "tested-up-to: a line in a later section is not the header's"
mk; set_line "$d/readme.txt" '^Tested up to:' 'Tested up to: 6.7.1'
run; passes meta.tested-up-to "tested-up-to: a patch version"
mk; set_line "$d/$MAIN" 'Version:' ' * Version: 1.2.3'; printf ' * Tested up to: 1.0\n' >> "$d/includes/class-my-plugin.php"
run; passes meta.tested-up-to "tested-up-to: only the readme is read"

# ---------------------------------------------------------------------------
# 5. meta.stable-tag
# ---------------------------------------------------------------------------
mk; set_line "$d/readme.txt" '^Stable tag:' 'Stable tag: 1.2.30'
run
expect 1 "ERROR \\[meta.stable-tag\\] readme.txt: Stable tag: '1.2.30' does not match Version: '1.2.3'" "stable-tag: 1.2.30 is not 1.2.3"
mk; set_line "$d/$MAIN" 'Version:' ''
run
expect 1 "ERROR \\[meta.stable-tag\\] $MAIN: no Version: header" "stable-tag: no Version"
mk; set_line "$d/readme.txt" '^Stable tag:' ''
run
expect 1 'ERROR \[meta.stable-tag\] readme.txt: no Stable tag: line' "stable-tag: no Stable tag"
mk; set_line "$d/readme.txt" '^Stable tag:' 'Stable tag: trunk'
run; passes meta.stable-tag "stable-tag: trunk"
mk; set_line "$d/readme.txt" '^Stable tag:' 'Stable tag: 2.0.0-beta.1'; set_line "$d/$MAIN" 'Version:' ' * Version: 2.0.0-beta.1'
run; passes meta.stable-tag "stable-tag: a pre-release on both sides"
mk; printf '<?php\n/* Version: 9.9.9 */\n' > "$d/another.php"
run; passes meta.stable-tag "stable-tag: a Version line in another root file"

# ---------------------------------------------------------------------------
# 6. meta.license
# ---------------------------------------------------------------------------
for bad in 'Proprietary' 'All rights reserved' 'BSD-4-Clause' 'Apache-1.1' 'CC BY-NC 4.0' 'MIT with Commons Clause' 'Custom'; do
  mk; set_line "$d/$MAIN" ' License:' " * License: $bad"; rm -f -- "${d:?}/LICENSE"
  run
  expect 1 "ERROR \\[meta.license\\] $MAIN: License: '$bad' is not a known GPL-compatible license" "license: '$bad' fails"
done
mk; set_line "$d/$MAIN" ' License:' ''
run
expect 1 "ERROR \\[meta.license\\] $MAIN: no License: header" "license: missing (License URI is not License)"
mk; set_line "$d/readme.txt" '^License:' 'License: Proprietary'
run
expect 1 "ERROR \\[meta.license\\] readme.txt: License: 'Proprietary'" "license: the readme's license"
# Correct input that must not fire: the spellings in use.
for good in 'GPLv2 or later' 'GPL-2.0-or-later' 'GPL-2.0+' 'GPL2' 'GNU General Public License v2 or later' \
            'GPLv3' 'GNU GPLv3 or later' 'GPL' 'LGPL-2.1-or-later' 'AGPL-3.0' 'MIT' 'Expat' 'BSD-3-Clause' \
            'Apache-2.0' 'Apache License, Version 2.0' 'MPL-2.0' 'ISC' 'Unlicense' 'CC0-1.0' 'Public Domain'; do
  mk; set_line "$d/$MAIN" ' License:' " * License: $good"; rm -f -- "${d:?}/LICENSE"
  run; passes meta.license "license: '$good'"
done
mk; set_line "$d/readme.txt" '^License:' ''
run; passes meta.license "license: a readme without a License line"

# ---------------------------------------------------------------------------
# 7. meta.license-file (warn by default)
# ---------------------------------------------------------------------------
mit_text() {
  printf 'MIT License\n\nCopyright (c) Jane Doe\n\nPermission is hereby granted, free of charge, to any person obtaining a copy\nof this software\n'
}
mk; mit_text > "$d/LICENSE"
run
expect 0 "WARN \\[meta.license-file\\] LICENSE: the license text reads as 'mit', and License: 'GPLv2 or later' in $MAIN reads as 'gpl2'" \
  "license-file: an MIT text under a GPL header warns and does not block"
expect 0 '^meta\.license-file +warn +fail$' "license-file: the summary says fail"
run --rule-level meta.license-file=error
expect 1 'ERROR \[meta.license-file\] LICENSE: ' "license-file: at error it blocks"
mk; rm -f -- "${d:?}/LICENSE"; mit_text > "$d/license.txt"
run
expect 0 'WARN \[meta.license-file\] license.txt: ' "license-file: license.txt"
mk; sed 's/Version 2, June 1991/Version 3, 29 June 2007/' "$d/LICENSE" > "$d/COPYING"; rm -f -- "${d:?}/LICENSE"
run
expect 0 "WARN \\[meta.license-file\\] COPYING: the license text reads as 'gpl3'" "license-file: a GPL 3 text under a GPL 2 header"
# Correct input that must not fire.
mk; run; passes meta.license-file "license-file: the GPL 2 text, which names the Lesser GPL further down"
mk; rm -f -- "${d:?}/LICENSE"
run; passes meta.license-file "license-file: no LICENSE file"
mk; echo 'See the plugin header for the license.' > "$d/LICENSE"
run; passes meta.license-file "license-file: a text it does not recognize"
mk; mit_text > "$d/LICENSE"; set_line "$d/$MAIN" ' License:' ' * License: MIT'
run; passes meta.license-file "license-file: MIT text, MIT header"
mk; set_line "$d/$MAIN" ' License:' ' * License: GPL'
run; passes meta.license-file "license-file: a header with no version"
mk; mkdir "$d/includes/lib"; mit_text > "$d/includes/lib/LICENSE"
run; passes meta.license-file "license-file: a bundled library's LICENSE below the root"
# A symlink is not read: the MIT text outside the plugin must not be reported.
mk; rm -f -- "${d:?}/LICENSE"; mit_text > "$tmp/outside-license"; ln -s "$tmp/outside-license" "$d/LICENSE"
run; passes meta.license-file "license-file: a LICENSE symlink is not followed"

# ---------------------------------------------------------------------------
# 8. meta.readme-sections
# ---------------------------------------------------------------------------
for sec in Description Installation Changelog; do
  mk; set_line "$d/readme.txt" "^== $sec ==" ''
  run
  expect 1 "ERROR \\[meta.readme-sections\\] readme.txt: no '== $sec ==' section" "readme-sections: no $sec"
done
mk; set_line "$d/readme.txt" '^== Installation ==' '= Installation ='
run
expect 1 "ERROR \\[meta.readme-sections\\] .*no '== Installation ==' section" "readme-sections: a sub-heading is not a section"
mk; rm -f -- "${d:?}/readme.txt"
run
expect 1 'ERROR \[meta.readme-sections\] readme.txt: readme.txt not found' "readme-sections: no readme"
# Correct input that must not fire.
mk; set_line "$d/readme.txt" '^== Installation ==' '==  INSTALLATION  ==  '
set_line "$d/readme.txt" '^== Description ==' '## Description'
set_line "$d/readme.txt" '^== Changelog ==' '## Changelog ##'
run; passes meta.readme-sections "readme-sections: upper case, padding and Markdown headings"

# ---------------------------------------------------------------------------
# 9. meta.external-services
# ---------------------------------------------------------------------------
for call in 'wp_remote_get( $url )' 'wp_safe_remote_post($url, $args)' 'wp_remote_request ( $url )' 'curl_init( $url )' '$r=curl_multi_init();'; do
  mk; printf '<?php\n\n$x = 1;\n%s;\n' "$call" > "$d/includes/api.php"
  run
  expect 1 'ERROR \[meta.external-services\] includes/api.php:4: calls a remote service here' "external-services: $call"
done
mk; printf '<?php\nwp_remote_get( $u );\n' > "$d/includes/api.php"; rm -f -- "${d:?}/readme.txt"
run
expect 1 'ERROR \[meta.external-services\] includes/api.php:2: .*readme.txt was not found' "external-services: a call and no readme"
# Correct input that must not fire.
mk; printf '<?php\nwp_remote_get( $u );\n' > "$d/includes/api.php"
printf '\n== External services ==\n\nThis plugin calls the price service at example.com.\n' >> "$d/readme.txt"
run; passes meta.external-services "external-services: a call with the section"
mk; printf '<?php\nwp_remote_get( $u );\n' > "$d/includes/api.php"
set_line "$d/readme.txt" '^Does nothing' '= Third-party services used ='
run; passes meta.external-services "external-services: a sub-heading with other wording"
mk
cat > "$d/includes/notes.php" <<'EOF'
<?php
// wp_remote_get( $url ) was removed.
# curl_init() too.
/* wp_remote_post( $url ) */
 * wp_remote_request( $url )
$body = wp_remote_retrieve_body( $response );
$code = wp_remote_retrieve_response_code( $response );
$x = my_curl_init( $y );
$y = $client->curl_init( $z );
$text = 'install curl first';
EOF
run; passes meta.external-services "external-services: comments, wp_remote_retrieve_*, methods and other names"
mk; mkdir -p "$d/vendor/acme" "$d/node_modules/x" "$d/tests"
printf '<?php\ncurl_init();\n' > "$d/vendor/acme/http.php"
printf '<?php\ncurl_init();\n' > "$d/node_modules/x/http.php"
run; passes meta.external-services "external-services: vendor/ and node_modules/ are skipped"
printf '<?php\nwp_remote_get( $mock );\n' > "$d/tests/test-api.php"
run
expect 1 'ERROR \[meta.external-services\] tests/test-api.php:2' "external-services: tests/ is scanned by default"
run --exclude tests/
passes meta.external-services "external-services: --exclude tests/"

# ---------------------------------------------------------------------------
# 10. meta.uninstall (warn by default)
# ---------------------------------------------------------------------------
mk; rm -f -- "${d:?}/uninstall.php"
run
expect 0 "WARN \\[meta.uninstall\\] $MAIN: no uninstall.php and no register_uninstall_hook\\(\\) call" "uninstall: neither warns and does not block"
run --level error
expect 1 'ERROR \[meta.uninstall\]' "uninstall: --level error makes it block"
mk; rm -f -- "${d:?}/uninstall.php"; mkdir "$d/vendor"; printf '<?php\n' > "$d/vendor/uninstall.php"
printf '<?php\n// register_uninstall_hook( __FILE__, "x" );\n' > "$d/includes/notes.php"
run
expect 0 'WARN \[meta.uninstall\]' "uninstall: a commented-out hook and vendor/uninstall.php do not count"
# Correct input that must not fire.
mk; rm -f -- "${d:?}/uninstall.php"
printf '<?php\nregister_uninstall_hook( __FILE__, array( %s, %s ) );\n' "'My_Plugin'" "'uninstall'" > "$d/includes/hooks.php"
run; passes meta.uninstall "uninstall: a registered hook"
mk; run; passes meta.uninstall "uninstall: uninstall.php"

# ---------------------------------------------------------------------------
# 11. meta.pot
# ---------------------------------------------------------------------------
mk; rm -f -- "${d:?}/languages/my-plugin.pot"
run
expect 1 'ERROR \[meta.pot\] languages/my-plugin.pot: translatable strings \(first: includes/class-my-plugin.php:6\), and no languages/my-plugin.pot' "pot: strings and no POT"
mk; printf 'msgid ""\nmsgstr ""\n"Content-Type: text/plain; charset=UTF-8\\n"\n' > "$d/languages/my-plugin.pot"
run
expect 1 'ERROR \[meta.pot\] .*and languages/my-plugin.pot has none' "pot: a POT with only its header"
mk; mv "$d/languages/my-plugin.pot" "$d/languages/other.pot"
run
expect 1 'ERROR \[meta.pot\] .*no languages/my-plugin.pot' "pot: a POT under another name"
mk; set_line "$d/includes/class-my-plugin.php" '__[(]' "		return 'Hello';"; rm -f -- "${d:?}/languages/my-plugin.pot"
printf "import { __ } from '@wordpress/i18n';\nexport const label = __( 'Hi', 'my-plugin' );\n" > "$d/src/index.js"
run
expect 1 'ERROR \[meta.pot\] .*first: src/index.js:1' "pot: strings only in a script file"
for call in "esc_html_e( 'A', 'my-plugin' )" "_n( 'One', 'Many', 2, 'my-plugin' )" "echo esc_attr__('A','my-plugin')" "_x ( 'A', 'ctx', 'my-plugin' )"; do
  mk; set_line "$d/includes/class-my-plugin.php" '__[(]' "		$call;"; rm -f -- "${d:?}/languages/my-plugin.pot"
  run
  expect 1 'ERROR \[meta.pot\] ' "pot: $call"
done
# A POT behind a symlink is not read.
mk; mv "$d/languages" "$tmp/outside-languages-$n"; ln -s "$tmp/outside-languages-$n" "$d/languages"
run
expect 1 'ERROR \[meta.pot\] ' "pot: languages/ as a symlink is not followed"
# Correct input that must not fire.
mk; set_line "$d/includes/class-my-plugin.php" '__[(]' "		return 'Hello';"; rm -f -- "${d:?}/languages/my-plugin.pot"
cat > "$d/includes/notes.php" <<'EOF'
<?php
// __( 'In a comment', 'my-plugin' );
class Notes {
	public function __construct() {}
	public function run() { return $this->__( 'method' ) . self::_e( 'static' ) . some_e( 1 ) . do__( 2 ); }
}
EOF
printf 'const a = (__) => __;\n' > "$d/src/index.js"
run; passes meta.pot "pot: no translatable strings, no POT needed"
mk; mkdir "$d/vendor"; printf "<?php\n__( 'Vendor', 'acme' );\n" > "$d/vendor/x.php"
set_line "$d/includes/class-my-plugin.php" '__[(]' "		return 'Hello';"; rm -f -- "${d:?}/languages/my-plugin.pot"
run; passes meta.pot "pot: strings only in vendor/"
mk; sed 's/$/\r/' "$d/languages/my-plugin.pot" > "$d/p.new" && cat "$d/p.new" > "$d/languages/my-plugin.pot" && rm -f -- "${d:?}/p.new"
run; passes meta.pot "pot: a CRLF POT"

# ---------------------------------------------------------------------------
# 12. meta.dev-leftovers
# ---------------------------------------------------------------------------
for f in debug.log includes/class-my-plugin.php.bak 'src/style.css~' includes/a.orig includes/a.rej \
         src/.index.js.swp src/x.tmp .DS_Store assets/Thumbs.db error_log 'src/my notes.LOG'; do
  mk; mkdir -p "$d/$(dirname "$f")"; echo x > "$d/$f"
  run
  expect 1 "ERROR \\[meta.dev-leftovers\\] $f: development leftover" "dev-leftovers: $f"
done
mk; mkdir -p "$d/__MACOSX/includes"; echo x > "$d/__MACOSX/includes/._a.php"; echo x > "$d/__MACOSX/.DS_Store"
run
expect 1 'ERROR \[meta.dev-leftovers\] __MACOSX: development leftover' "dev-leftovers: __MACOSX"
if [[ "$(grep -c 'meta.dev-leftovers\]' <<<"$out")" == 1 ]]; then note "ok: a directory is reported once"; else error "a directory is reported more than once:"$'\n'"$out"; fi
mk; echo x > "$d/a.log"; echo x > "$d/b.bak"
run
expect 1 'ERROR \[meta.dev-leftovers\] a.log: ' "dev-leftovers: every leftover is reported (1)"
expect 1 'ERROR \[meta.dev-leftovers\] b.bak: ' "dev-leftovers: every leftover is reported (2)"
# Correct input that must not fire.
mk; mkdir -p "$d/.git" "$d/node_modules/x" "$d/vendor/acme" "$d/tests" "$d/includes/log" "$d/backup"
echo x > "$d/.git/gc.log"; echo x > "$d/node_modules/x/npm-debug.log"; echo x > "$d/vendor/acme/a.bak"
printf '<?php\n' > "$d/includes/log/class-logger.php"; printf '<?php\n' > "$d/includes/catalog.php"
printf '<?php\n' > "$d/includes/class-error_log.php"; echo x > "$d/src/app.test.js"; echo x > "$d/backup/blog"
echo x > "$d/.gitignore"; echo x > "$d/composer.json"; echo x > "$d/tests/test-a.php"; echo x > "$d/changelog.txt"
run; passes meta.dev-leftovers "dev-leftovers: source-tree files, skipped directories and near names"
mk; mkdir "$d/tmp-data"; echo x > "$d/tmp-data/run.log"
run
expect 1 'ERROR \[meta.dev-leftovers\] tmp-data/run.log' "dev-leftovers: found before --exclude"
run --exclude tmp-data
passes meta.dev-leftovers "dev-leftovers: --exclude tmp-data"

# ---------------------------------------------------------------------------
# 13. Levels: a rule is skipped by name.
# ---------------------------------------------------------------------------
mk; set_line "$d/$MAIN" ' License:' ' * License: Proprietary'; rm -f -- "${d:?}/LICENSE"
run --rule-level meta.license=off
expect 0 '^meta\.license +off +off$' "--rule-level meta.license=off skips the rule"
refute 'ERROR|WARN' "an off rule prints nothing"
run --level warn
expect 0 'WARN \[meta.license\] ' "--level warn reports and does not block"
( cd "$(dirname "$d")" && printf 'rules:\n  meta.license: off\n' > .wp-guards.yml && "$SCRIPT" --dir my-plugin ) > "$tmp/cfg.out" 2>&1; rc=$?
out="$(cat "$tmp/cfg.out")"
expect 0 '^meta\.license +off +off$' ".wp-guards.yml in the current directory skips the rule"
printf 'rules:\n  meta.license: off\n' > "$d/.wp-guards.yml"
run
expect 1 'ERROR \[meta.license\]' "a .wp-guards.yml in the plugin is not read when it is not the current directory"

# ---------------------------------------------------------------------------
# 14. --json
# ---------------------------------------------------------------------------
mk; set_line "$d/$MAIN" ' License:' ' * License: Say "no" \\ thanks'; mit_text > "$d/LICENSE"; rm -f -- "${d:?}/uninstall.php"
echo x > "$d/a.log"; echo x > "$d/b.log"
run --json "$tmp/report.json" --rule-level meta.pot=off
expect 1 '^JSON: ' "--json: written on a failing run"
j="$(cat "$tmp/report.json" 2>/dev/null)"
jhas() {         # <fixed string> <label>
  if grep -F -- "$1" <<<"$j" >/dev/null; then note "ok: $2"; else error "$2: no '$1' in:"$'\n'"$j"; fi
}
jhas '"slug": "my-plugin"' "json: the slug"
jhas '"ok": false,' "json: overall not ok"
jhas '"meta.text-domain": {"ok": true, "level": "error", "status": "pass", "message": ""}' "json: a passing rule"
jhas '"meta.license": {"ok": false, "level": "error", "status": "fail", "message": "my-plugin.php: License: '"'"'Say \"no\" \\ thanks'"'"' is not a known GPL-compatible license"}' "json: a failing rule, quote and backslash escaped"
jhas '"meta.uninstall": {"ok": true, "level": "warn", "status": "fail", "message": "my-plugin.php: no uninstall.php' "json: a warn failure is ok:true, status fail"
jhas '"meta.pot": {"ok": true, "level": "off", "status": "off", "message": ""}' "json: an off rule"
jhas '"meta.dev-leftovers": {"ok": false, "level": "error", "status": "fail", "message": "a.log: development leftover; b.log: development leftover"}' "json: every message of a rule"
if command -v jq >/dev/null 2>&1; then
  if [[ "$(jq -r '.checks | keys | length' "$tmp/report.json" 2>&1)" == 11 ]] \
     && [[ "$(jq -r '.checks["meta.license"].message' "$tmp/report.json" 2>&1)" == *'Say "no" \ thanks'* ]]; then
    note "ok: json: jq parses it, 11 rules, the message round-trips"
  else
    error "json: jq cannot read the report:"$'\n'"$j"
  fi
else
  note "jq is not installed: the JSON was checked as text only"
fi
mk
run --json "$tmp/clean.json"
expect 0 '^JSON: ' "--json: written on a clean run"
if grep -F '"ok": true,' "$tmp/clean.json" >/dev/null && ! grep -E '"(ok": false|status": "fail)' "$tmp/clean.json" >/dev/null; then
  note "ok: json: the clean plugin is ok with no failure"
else
  error "json: the clean report is wrong:"$'\n'"$(cat "$tmp/clean.json")"
fi
run --json "$tmp/no such dir/report.json"
expect 2 'bad --json' "--json: a missing directory is exit 2"
echo keep > "$tmp/json-target"; ln -s "$tmp/json-target" "$tmp/json-link"
run --json "$tmp/json-link"
expect 2 'bad --json' "--json: a symlink is refused"
if [[ "$(cat "$tmp/json-target")" == keep ]]; then note "ok: the symlink's target is unchanged"; else error "--json wrote through a symlink"; fi
# A directory in the plugin that leads out of it.
mkdir "$tmp/json-outside"; ln -s "$tmp/json-outside" "$d/out"
run --json "$d/out/report.json"
expect 2 'bad --json' "--json: through a symlinked directory in the plugin is refused"
if [[ ! -e "$tmp/json-outside/report.json" ]]; then note "ok: nothing was written outside the plugin"; else error "--json wrote outside the plugin"; fi
rm -f -- "${d:?}/out"; mkdir "$d/out"
run --json "$d/out/report.json"
expect 0 '^JSON: ' "--json: a real directory in the plugin is fine"

# ---------------------------------------------------------------------------
# 15. Untrusted input.
# ---------------------------------------------------------------------------
# A control character in a file name is refused before any rule runs.
mk; printf x > "$d/includes/"$'a\nb.php'
run
expect 2 'control character in a file name: ./includes/a\?b.php' "a newline in a file name is exit 2"
refute '^rule ' "no rule ran"
mk; printf x > "$d/src/"$'tab\there.js'
run
expect 2 'control character in a file name' "a tab in a file name is exit 2"
mk; mkdir "$d/vendor"; printf x > "$d/vendor/"$'a\nb.php'
run
expect 0 '^meta\.pot +error +pass$' "a skipped directory's names are not read"

# File text that tries to start a workflow command, locally and in Actions.
mk
printf '<?php\n/*\n * Plugin Name: My Plugin\n * Version: 1.2.3\n * License: x\r::error::pwned\n * Text Domain: ::add-mask::y\n * Requires at least: %%0A::warning::z\n * Requires PHP: 7.4\n */\n' > "$d/$MAIN"
run
expect 1 "ERROR \\[meta.license\\] $MAIN: License: 'x\\?:\\?error:\\?pwned'" "a CR in a value is printed as ?, :: as :?"
refute '^[[:space:]]*::' "plain output: no line starts a workflow command"
out="$(GITHUB_ACTIONS=true "$SCRIPT" --dir "$d" 2>&1)"; rc=$?
expect 1 '^::error file=my-plugin.php,title=meta.license::License: ' "Actions: failures are annotations"
if grep -E '^[[:space:]]*::' <<<"$out" | grep -Ev '^::(error|warning) (file=[^:]*,)?(line=[0-9]+,)?title=meta\.[a-z-]+::' >/dev/null; then
  error "Actions: a line starts a workflow command that is not this script's annotation:"$'\n'"$out"
else
  note "ok: Actions: every workflow command is one of this script's annotations"
fi
refute $'\r' "Actions: no CR reaches the output"
expect 1 "title=meta.requires::Requires at least: '%250A:\\?warning:\\?z' is not a version number" "Actions: a %0A in a value is escaped"

# Values are text: nothing in them is evaluated.
mk
set_line "$d/$MAIN" 'Requires at least:' " * Requires at least: a[\$(touch $tmp/pwned1)]"
set_line "$d/$MAIN" 'Version:' " * Version: \$(touch $tmp/pwned2)"
set_line "$d/readme.txt" '^Stable tag:' "Stable tag: \`touch $tmp/pwned3\`"
set_line "$d/readme.txt" '^Tested up to:' 'Tested up to: x[$(id)]'
run --json "$tmp/eval.json"
expect 1 'ERROR \[meta.requires\]' "command text in a value is reported as a bad value"
if [[ -e "$tmp/pwned1" || -e "$tmp/pwned2" || -e "$tmp/pwned3" ]]; then error "a value from the plugin was evaluated"; else note "ok: no value was evaluated"; fi

# Non-ASCII bytes in a value or a file name never reach the JSON.
mk; echo x > "$d/includes/"$'caf\xc3\xa9.log'
run --json "$tmp/name.json"
expect 1 'ERROR \[meta.dev-leftovers\] includes/caf' "a non-ASCII file name is reported"
if LC_ALL=C grep '[^ -~]' "$tmp/name.json" >/dev/null; then error "json: a non-ASCII file name reached the report"; else note "ok: json: a non-ASCII file name is printed as ?"; fi
mk; printf '<?php\n/*\n * Plugin Name: My Plugin\n * Version: 1.2.3\n * License: \xff\xfe caf\xc3\xa9\n */\n' > "$d/$MAIN"
run --json "$tmp/bytes.json"
if LC_ALL=C grep '[^[:print:]]' "$tmp/bytes.json" >/dev/null; then error "json: a non-ASCII or control byte reached the report"; else note "ok: json: printable ASCII only"; fi
jbytes="$(cat "$tmp/bytes.json")"
if grep -F "License: '?? caf??' is not" <<<"$jbytes" >/dev/null; then note "ok: json: other bytes are ?"; else error "json: bytes not replaced:"$'\n'"$jbytes"; fi

# The main file and the readme are not read through a symlink.
mk; cp "$d/readme.txt" "$tmp/outside-readme"; rm -f -- "${d:?}/readme.txt"; ln -s "$tmp/outside-readme" "$d/readme.txt"
run
expect 1 'ERROR \[meta.requires\] readme.txt: readme.txt not found' "a readme symlink is not followed"
mk; cp "$d/$MAIN" "$tmp/outside-main.php"; rm -f -- "${d:?}/$MAIN"; ln -s "$tmp/outside-main.php" "$d/$MAIN"
run
expect 2 'no main plugin file' "a main file symlink is not followed"
# Source behind a symlinked directory is not scanned.
mk; mkdir "$tmp/outside-src-$n"; printf '<?php\ncurl_init();\n' > "$tmp/outside-src-$n/api.php"; ln -s "$tmp/outside-src-$n" "$d/includes/linked"
ln -s "$tmp/outside-src-$n/api.php" "$d/includes/api-link.php"
run; passes meta.external-services "source behind a symlink is not scanned"

# Only the first 8 KB of the main file is the header.
mk
{ sed '/Text Domain:/d' "$d/$MAIN"; awk 'BEGIN { for (i = 0; i < 300; i++) print "// padding padding padding padding" }'; echo '// Text Domain: my-plugin'; } > "$d/m.new"
cat "$d/m.new" > "$d/$MAIN"; rm -f -- "${d:?}/m.new"
run
expect 1 'ERROR \[meta.text-domain\] .*no Text Domain: header' "a header line after the first 8 KB is not read"

# ---------------------------------------------------------------------------
# 16. Annotation paths are relative to the workspace.
# ---------------------------------------------------------------------------
mk; set_line "$d/readme.txt" '^Tested up to:' ''; printf '<?php\nwp_remote_get( $u );\n' > "$d/includes/api.php"
out="$(cd "$(dirname "$d")" && GITHUB_ACTIONS=true "$SCRIPT" --dir my-plugin 2>&1)"; rc=$?
expect 1 '^::error file=my-plugin/readme.txt,title=meta.tested-up-to::' "Actions: path relative to the current directory"
expect 1 '^::error file=my-plugin/includes/api.php,line=2,title=meta.external-services::' "Actions: file and line of a source hit"
out="$(cd "$d" && GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp" "$SCRIPT" 2>&1)"; rc=$?
expect 1 "^::error file=case $n/my-plugin/readme.txt,title=meta.tested-up-to::" "Actions: path relative to GITHUB_WORKSPACE, --dir defaults to ."
out="$(GITHUB_ACTIONS=true GITHUB_WORKSPACE="$tmp/cwd" "$SCRIPT" --dir "$d" 2>&1)"; rc=$?
expect 1 '^::error file=readme.txt,title=meta.tested-up-to::' "a plugin outside the workspace: path in the plugin"
out="$(cd "$d" && GITHUB_ACTIONS=true GITHUB_WORKSPACE="$d" "$SCRIPT" --repo-root "$tmp" 2>&1)"; rc=$?
expect 1 "^::error file=case $n/my-plugin/readme.txt,title=meta.tested-up-to::" "--repo-root beats GITHUB_WORKSPACE and the current directory"
expect 1 "^::error file=case $n/my-plugin/includes/api.php,line=2,title=meta.external-services::" "--repo-root: file and line of a source hit"
out="$("$SCRIPT" --dir "$d" --repo-root "$tmp/cwd" 2>&1)"; rc=$?
expect 2 '--repo-root .* does not hold ' "a --repo-root without the plugin is exit 2"

# ---------------------------------------------------------------------------
# 17. Bad input is exit 2.
# ---------------------------------------------------------------------------
mk
out="$("$SCRIPT" --dir "$tmp/no-such-dir" 2>&1)"; rc=$?
expect 2 '--dir not found' "a missing --dir"
run --bogus
expect 2 'unknown option: --bogus' "an unknown option"
run --json
expect 2 '--json needs a value' "an option without its value"
run --level loud
expect 2 'invalid level' "a bad --level"
run --rule-level meta.pot=loud
expect 2 'invalid level' "a bad --rule-level"
out="$(WP_GUARDS_RULE_LEVELS='meta.pot=loud' "$SCRIPT" --dir "$d" 2>&1)"; rc=$?
expect 2 'invalid level' "a bad WP_GUARDS_RULE_LEVELS"
run --slug 'my plugin'
expect 2 'bad slug' "a bad --slug"
run --main-file includes/class-my-plugin.php
expect 2 'bad --main-file' "--main-file with a directory"
run --main-file nope.php
expect 2 'main plugin file not found' "a --main-file that is not there"
for e in '../x' '/abs' 'a*' '.' ''; do
  run --exclude "$e"
  expect 2 'bad --exclude' "--exclude '$e'"
done
run --exclude $'a\nb'
expect 2 'control character in an argument' "a control character in an argument"
mk; rm -f -- "${d:?}/$MAIN"
run
expect 2 'no main plugin file' "no main plugin file"
out="$("$SCRIPT" --help 2>&1)"; rc=$?
expect 0 'Usage: scripts/ci_wp_plugin_meta_check.sh' "--help"
out="$("$SCRIPT" --dir "$d" --help 2>&1)"; rc=$?
expect 2 '--help is read only as the first argument' "--help after another option is exit 2"
out="$("$SCRIPT" --dir "$d" --main-file --help 2>&1)"; rc=$?
expect 2 "--main-file needs a value, and '--help' starts with '-'" "--main-file --help is exit 2, not help"
# The main file is found by its Plugin Name: header when it is not <slug>.php.
mk; mv "$d/$MAIN" "$d/loader.php"; printf '<?php\n// not a plugin file\n' > "$d/a.php"
run
expect 0 'main file: loader.php' "the main file is found by its header"
# The slug defaults to the directory name.
mk; mv "$d" "$(dirname "$d")/other-name"; d="$(dirname "$d")/other-name"
run
expect 1 "ERROR \\[meta.text-domain\\] $MAIN: Text Domain: 'my-plugin' is not the slug 'other-name'" "the slug defaults to the directory name"

# The clean plugin was not changed by any run.
if [[ -z "$(find "$clean_dir" -newer "$clean_dir/src/style.css" -type f 2>/dev/null)" ]]; then
  note "ok: the checked tree is not written to"
else
  error "the checked tree was written to"
fi

if [[ $failures -ne 0 ]]; then
  note "$failures failure(s)"
  exit 1
fi
note "all checks passed"
