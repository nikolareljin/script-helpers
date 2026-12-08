# Stacks

Which scripts run which kind of project. Each one takes `-h` or `--help` and
prints its options and exit codes. The full list is in the
[command reference](commands.md).

Two kinds of runner:

- **CI runners** (`ci_wp_*`, `ci_laravel.sh`, `ci_django.sh`,
  `ci_pimcore_bundle_check.sh`, `ci_gitleaks_report.sh`) run the same way in CI
  and on a laptop. ci-helpers workflows call them.
- **Local runners** (`ci_node.sh`, `ci_go.sh`, `ci_python.sh`, `ci_flutter.sh`,
  `ci_gradle.sh`, `ci_security.sh`) run the steps in a pinned Docker image for
  local use. They exit 1 under `CI=true`. The `local_test_*.sh` scripts run the
  same checks on the host, and the git hooks call them.

The checked project is untrusted input to both kinds. What its tools print
(installs, builds, tests, docker compose, scanners) goes to stderr while the
step runs, each line behind a prefix such as `test: `, `gradle: ` or
`phpunit: `, and no line of it runs as a GitHub workflow command (see
[guards](modules/guards.md#untrusted-text)). Exit codes and report files are
as before. `ci_gitleaks_report.sh` runs no tool and prints only its own lines.

| Stack | Scripts | Guide |
|---|---|---|
| WordPress | `ci_wp_build.sh`, `ci_wp_verify_dist.sh`, `wp_version_bump.sh`, `ci_wp_release_gate.sh`, `ci_wp_make_pot.sh`, `ci_wp_plugin_meta_check.sh`, `ci_wp_block_asset_deps.sh`, `ci_wp_smoke.sh`, `ci_wp_phpunit.sh`, `ci_wp_plugin_check.sh` | [below](#wordpress) |
| Laravel and PHP | `ci_laravel.sh`, `local_test_php.sh` | [Usage](usage.md#reusable-workflow-helper-scripts) |
| Pimcore | `ci_pimcore_bundle_check.sh` | [below](#pimcore) |
| Django | `ci_django.sh` | [Usage](usage.md#reusable-workflow-helper-scripts) |
| Python | `ci_python.sh`, `local_test_python.sh`, `ps/scripts/ci_python.ps1` | [Usage](usage.md#reusable-workflow-helper-scripts) |
| Node | `ci_node.sh`, `local_test_node.sh`, `ps/scripts/ci_node.ps1` | [below](#node-go-and-rust) |
| Go | `ci_go.sh`, `local_test_go.sh`, `ps/scripts/ci_go.ps1` | [below](#node-go-and-rust) |
| Rust | `local_test_rust.sh`, `ps/scripts/ci_rust.ps1` | [below](#node-go-and-rust) |
| Flutter | `ci_flutter.sh`, `local_test_flutter.sh` | [below](#mobile) |
| Android and Gradle | `ci_gradle.sh`, `local_test_gradle.sh`, `generate-android-keystore.sh` | [below](#mobile) |
| iOS | `ci_ios.sh` | [macOS, iOS and bash 3.2](usage.md#macos-ios-and-bash-32) |
| Security scans | `ci_security.sh`, `ci_gitleaks_report.sh`, `foxguard_report.sh` | [Security gates](security-gates.md) |
| Packages | `build_deb_artifacts.sh`, `build_rpm_artifacts.sh`, `build_arch_artifacts.sh`, `build_brew_tarball.sh` | [Packaging](packaging.md) |

## WordPress

Ten scripts cover a plugin: build the package, verify what it ships, check
its metadata, POT, version and block asset dependencies, run its PHPUnit
suite, plugin-check and a smoke test, and bump its version. They run
unchanged in CI and on a laptop.

### Arguments and file paths

Every `ci_wp_*.sh` script and `wp_version_bump.sh` reads its arguments the
same way:

- `-h` or `--help` prints the help and exits 0 only as the first argument.
  Anywhere else it is exit 2, so a check never ends with exit 0 because of a
  stray `--help`.
- The value of an option does not start with `-`. `--main-file --help` is
  exit 2, not a file named `--help`, and `--slug --dir .` is exit 2, not a
  slug named `--dir`. An empty value (`--readme ""`) is a value. The message:

    ```text
    ci_wp_release_gate.sh: --main-file needs a value, and '--help' starts with '-'
    ```

- A password may start with `-`: `--db-password` (`ci_wp_phpunit.sh`,
  `ci_wp_plugin_check.sh`) and `--admin-password` (`ci_wp_plugin_check.sh`)
  take any value. For a rule levels file with such a name, write
  `--config=-name.yml`.

With the plugin in a subdirectory of the repository, `ci_wp_release_gate.sh`,
`ci_wp_plugin_meta_check.sh`, `ci_wp_make_pot.sh` and `ci_wp_verify_dist.sh`
(with `--dir`) name a failing file by its path from the repository root, so a
GitHub annotation attaches to the file:

```text
::error file=plugins/my-plugin/readme.txt,line=5,title=release.version::Stable tag: is '1.2.3', release is '1.2.4'
```

| Repository root | Used when |
|---|---|
| `--repo-root <dir>` | given. The plugin directory must be inside it, else exit 2. |
| `GITHUB_WORKSPACE` | set, and the plugin directory is inside it (symlinks resolved). |
| the current directory | `ci_wp_plugin_meta_check.sh` and `ci_wp_make_pot.sh` only, when the plugin directory is inside it. |

A plugin that is the root, or outside every root, is named by the path in the
plugin (`readme.txt`), in annotations and in plain text alike. `--repo-root`
is for a checkout that is not `GITHUB_WORKSPACE`, such as `actions/checkout`
with `path:`. A path that leaves the plugin is resolved: with
`--changelog ../CHANGELOG.md` under `plugins/my-plugin` the file is
`plugins/CHANGELOG.md`. With `--zip`, `ci_wp_verify_dist.sh` names the path in
the zip.

### Build the package: `ci_wp_build.sh`

Stages what ships into `<out-dir>/<slug>/` and zips it as
`<out-dir>/<slug>-<version>.zip`.

```bash
scripts/ci_wp_build.sh --workdir . --out-dir build
scripts/ci_wp_build.sh --workdir . --slug my-plugin --zip false
```

- Production dependencies: `composer install --no-dev --optimize-autoloader
  --prefer-dist` (`--composer-command`, empty skips it).
- Front-end assets: `npm ci && npm run build` when `package.json` exists
  (`--asset-command`, empty skips it).
- Excludes come from `.distignore` (or `--exclude-from`). Without one, a default
  list drops `.git`, `node_modules`, `tests`, PHPUnit and PHPCS config, lock
  files and `build`, and the log names it. `.git` and `.distignore` are always
  excluded.
- The version comes from the `Version:` header of the file with `Plugin Name:`,
  unless `--version` is given.
- `--php-image` and `--node-image` run those steps in a container, so a laptop
  needs neither toolchain. The image must have bash.
- A symlink that leaves the plugin or points at nothing fails the build (exit 1).
  Links inside the plugin become regular files.
- `--out-dir` may be inside the plugin; it is left out of the package. It may
  not be the plugin directory or contain it (exit 2).
- The plugin is untrusted input. The output of composer, the asset build,
  rsync and zip is printed on stderr while the step runs, each line behind
  `composer: `, `assets: `, `rsync: ` or `zip: `, and no line of it, and no
  version, slug or symlink name in a message, runs as a GitHub workflow
  command (see [guards](modules/guards.md#untrusted-text)).

Exit codes: 0 built; 1 a packaging step failed; 2 bad arguments; N a failing
composer or asset command's own code.

### Verify the package: `ci_wp_verify_dist.sh`

Checks a built plugin directory or release zip before it ships and reports
every violation, not only the first. A zip is unpacked to a temporary
directory; with `--dir` and `--zip` together the zip is checked and both must
hold the same files.

```bash
scripts/ci_wp_verify_dist.sh --zip build/my-plugin-1.2.3.zip
scripts/ci_wp_verify_dist.sh --dir build/my-plugin --allow-entry vendor --min-pot-strings 10
```

| Rule | Fails on |
|---|---|
| `dist.forbidden` | VCS and CI files, `node_modules`, `vendor`, `tests`, `bin`, `scripts`, `docs`, `dist`, IDE dirs, manifests, lockfiles, linter configs, `.env` at the top level, in any case. A block plugin's `build/` is allowed. Any path with a control character (a newline, a tab) anywhere. `--allow-entry vendor` removes a default, `--extra-forbidden <glob>` adds one. |
| `dist.dotfiles` | a dotfile or dot-directory anywhere, `vendor/` included (a directory is reported once). |
| `dist.symlinks` | a symlink. |
| `dist.strays` | `*.log *.bak *~ *.orig *.rej *.test.js .DS_Store Thumbs.db`. |
| `dist.required` | no main file (`<slug>.php`, `--main-file`, or a root PHP file with `Plugin Name:`), no `readme.txt` (any case), a missing `--required` path. |
| `dist.version` | main file `Version:` differs from readme `Stable tag:`; `trunk` only with `--allow-trunk`. |
| `dist.size` | above `--max-size-kb` (default 10240). Above `--warn-size-kb` (default 5120) it only warns. |
| `dist.pot` | `languages/<slug>.pot` missing or under `--min-pot-strings` strings (off at 0, the default). |
| `dist.secrets` | a gitleaks finding (`dir`, default rules, a `.gitleaks.toml` in the payload is ignored), including the printable strings of every file and of the `--zip` itself, its comment included (binaries and paths the default rules skip, such as `*.svg` or `*.min.js`) and archives nested up to 3 deep (`--max-archive-depth 3`, gitleaks 8.19 or newer), or a `check_sensitive.sh --binary` hit (machine identifiers, home paths, personal terms; author emails do not block). |
| `dist.manifest` | the manifest cannot be written, or lies inside the payload; with `--dir` and `--zip`, the two do not list the same files. Default path: `<zip without .zip>.manifest.txt`; `--manifest` sets it. |

- Levels come from `lib/guards.sh`: `--level`, `--rule-level id=level`, a
  `.wp-guards.yml` in the current directory (or `--config`), then
  `WP_GUARDS_RULE_LEVELS` / `WP_GUARDS_LEVEL`. A `.wp-guards.yml` inside the
  payload is not read: a package does not relax its own checks.
- `--max-size-kb` is a hard stop. No level, not even `off`, lowers it. Raising
  it above 25600 needs `--allow-oversize`.
- The payload is untrusted input. No file name, header value or line of
  `unzip` output runs as a GitHub workflow command: `unzip` output is printed
  with an `unzip: ` prefix (in Actions between `::stop-commands::` and a
  random token), and names and values in messages have control characters
  as `?` and `##[` as `##?`. See [guards](modules/guards.md).
- `dist.secrets` fails closed: no gitleaks, or a file whose strings cannot be
  read, fails the rule with "credentials NOT checked". Install the pinned release with
  `scripts/ci_security.sh --install-gitleaks`. Only file and rule are printed,
  never the value. In CI one line says only that something was found, and the
  run points to a local scan.

Exit codes: 0 every error-level rule passed; 1 an error-level rule failed or
the size limit was exceeded; 2 bad arguments, a missing input, or `unzip`
missing.

### Bump the version: `wp_version_bump.sh`

Sets the version in every place a plugin keeps it: the main file `Version:`
header, readme `Stable tag:`, an optional PHP constant, and the top-level
`"version"` of `package.json` and `composer.json` when they have one.

```bash
scripts/wp_version_bump.sh --bump minor --version-constant MY_PLUGIN_VERSION
scripts/wp_version_bump.sh --bump 2.0.0-beta.1
scripts/wp_version_bump.sh --show
```

- `major`, `minor` and `patch` need every source to agree and `Version:` to be
  `X.Y.Z`; otherwise pass the new version, which also puts a drifted source right.
- A source found twice (two `Version:` lines, two `"version"` keys, two
  constants), a missing one, a symlink or a UTF-16 file is refused and nothing
  is written. `Stable tag: trunk` is left as it is.
- `Version:` is read from the first 8 KB of the main file and `Stable tag:`
  from the readme header (before the first `== Section ==`), as WordPress does.
  A path with a control character (a tab, a newline) is refused with exit 2.
- Only the version bytes change: CRLF, trailing spaces, a missing final newline
  and the file mode stay. Each file is written to a temp file next to it and
  moved over the original.
- Changelogs are not written; `ci_wp_release_gate.sh` checks them.
- The plugin is untrusted input. File names and version values in messages
  have control and non-ASCII bytes as `?`, `::` as `:?` and `##[` as `##?`, so
  none runs as a GitHub workflow command. `--show` changes only `##[`.

Exit codes: 0 bumped or nothing to change; 1 a source is missing, duplicated,
disagrees or cannot be written; 2 bad arguments.

### Check a release: `ci_wp_release_gate.sh`

Run on a `release/X.Y.Z` pull request and again on the tag. The version comes
from `--ref` (`release/1.2.3`, `v1.2.3`, `refs/tags/1.2.3`) or `--version`; a
leading `v` is dropped. The sources are read by `wp_version_bump.sh --show`.

```bash
scripts/ci_wp_release_gate.sh --ref "$GITHUB_HEAD_REF" --version-constant MY_PLUGIN_VERSION
scripts/ci_wp_release_gate.sh --ref "$GITHUB_REF" --rule-level release.upgrade-notice=warn
```

| Rule | Fails on |
|---|---|
| `release.version` | `Version:`, `Stable tag:`, the `--version-constant`, or a `package.json` / `composer.json` `"version"` differs from the release; a required source is missing or found twice. `trunk` only with `--allow-trunk`. |
| `release.changelog` | `CHANGELOG.md` (`--changelog`) has no `## [X.Y.Z]` (or `## X.Y.Z`) heading. |
| `release.readme-changelog` | readme `== Changelog ==` has no `= X.Y.Z =` entry (`= X.Y.Z - date =` counts). |
| `release.upgrade-notice` | readme `== Upgrade Notice ==` has no `= X.Y.Z =` entry. |

Each failure names the file, the line and both values. Versions are compared
as strings, so `1.2.30` never matches `1.2.3`. Levels as for
`ci_wp_verify_dist.sh`. `--no-readme` skips the readme rules and `Stable tag:`.
With the plugin in a subdirectory the file is named from the repository root
(see [Arguments and file paths](#arguments-and-file-paths)).

The plugin is untrusted input. When the sources cannot be read, the errors of
`wp_version_bump.sh` are printed with a `sources: ` prefix (in Actions between
`::stop-commands::` and a random token), and file names and version values in
messages have control characters as `?` and `##[` as `##?`, so none runs as a
GitHub workflow command.

Exit codes: 0 every error-level rule passed; 1 an error-level rule failed or
the sources could not be read; 2 bad arguments or a ref with no version.

### Generate the POT: `ci_wp_make_pot.sh`

Runs `wp i18n make-pot` with `--no-location` and rewrites the header so an
unchanged tree gives the same bytes: no year in the copyright line and no
e-mail after the author, `Project-Id-Version` is `--name` with no version,
`Report-Msgid-Bugs-To` is `--bugs-url`, `Last-Translator` and `Language-Team`
are placeholders with no e-mail shape, no `POT-Creation-Date` or
`PO-Revision-Date`, and `X-Generator: WP-CLI`. The POT is written only when
its bytes change.

```bash
scripts/ci_wp_make_pot.sh --slug my-plugin --name "My Plugin" \
  --bugs-url https://github.com/me/my-plugin/issues --exclude build,assets/vendor
```

| Rule | Fails on |
|---|---|
| `pot.min-strings` | the new POT has fewer than `--min-strings` strings (default 10; 0 turns it off). At `error` the committed POT is kept; at `warn` it is replaced. |
| `pot.headers` | an e-mail address or a date left in the header block after the rewrite, for example from `--name`. Strings in the body are not checked: a msgid may hold an address. |

- wp-cli runs from `wp` on `PATH`, else in docker with
  `CI_DEFAULT_WP_CLI_IMAGE` from `lib/ci_defaults.sh` (`--image` overrides),
  as the host user with the source mounted read-only. `--runner wp|docker`
  picks one. wp runs from an empty directory with an empty `WP_CLI_CONFIG_PATH`,
  so a `wp-cli.yml` in the plugin (and its `require:` PHP) is never loaded.
  For a `block.json`, `make-pot` downloads `block-i18n.json` from
  WordPress trunk, so the run needs network access.
- Default output: `<dir>/languages/<slug>.pot`; `--pot` sets it. The POT must
  resolve inside `--dir` with symlinks followed, end in `.pot` and have no `..`
  part; otherwise exit 2.
- In GitHub Actions the step outputs `changed=true|false` and `strings=<N>`
  are set, and failures are annotations with the POT's path from the
  repository root (see [Arguments and file paths](#arguments-and-file-paths)).
- wp-cli's output holds file names and strings of the plugin. It is printed
  with a `make-pot: ` prefix and `##[` as `##?`, in Actions between
  `::stop-commands::` and a random token that is always a line of its own, so
  no line of it runs as a GitHub workflow command.
- Levels come from `lib/guards.sh`, as for `ci_wp_verify_dist.sh`.

Exit codes: 0 the POT is current or was replaced; 1 an error-level rule
failed and the POT was not replaced; 2 bad arguments; 3 the POT could not be
generated or written (no wp and no docker, or `make-pot` failed), at any
level.

### Check the plugin metadata: `ci_wp_plugin_meta_check.sh`

Checks the plugin header, `readme.txt` and the tree against the plugin
directory requirements Plugin Check does not cover, and reports every
violation. No PHP runs and no WordPress is needed: the header (the first 8 KB
of the main file) and the readme are parsed as text.

```bash
scripts/ci_wp_plugin_meta_check.sh --dir . --json build/meta-check.json
scripts/ci_wp_plugin_meta_check.sh --dir . --exclude tests --rule-level meta.uninstall=off
```

| Rule | Default | Fails on |
|---|---|---|
| `meta.text-domain` | error | `Text Domain:` missing or not the slug; `Domain Path:` set to anything but `/languages`, or missing while `languages/` exists. |
| `meta.requires` | error | `Requires at least:` or `Requires PHP:` missing from the header or the readme, not a version number, or different in the two. |
| `meta.tested-up-to` | error | no `Tested up to:` version in the readme. |
| `meta.stable-tag` | error | readme `Stable tag:` missing or different from header `Version:`. `trunk` passes. |
| `meta.license` | error | header `License:` missing or not a known GPL-compatible license (GPL, LGPL, AGPL, MIT, BSD 2/3-clause, Apache 2.0, MPL 2.0, ISC, Unlicense, CC0, zlib, WTFPL, Artistic 2.0, Boost, public domain) in any common spelling; the same for a readme `License:` line. |
| `meta.license-file` | warn | a root `LICENSE`, `LICENSE.txt`, `LICENSE.md` or `COPYING` (any case) holds another license than the header names, for example an MIT text under `License: GPLv2 or later`, or a GPL 3 text under a GPL 2 header. A text it does not recognize passes. |
| `meta.readme-sections` | error | no `== Description ==`, `== Installation ==` or `== Changelog ==` (`## Title` counts). |
| `meta.external-services` | error | PHP calls `wp_remote_get/post/head/request/fopen`, `wp_safe_remote_*`, `curl_init` or `curl_multi_init`, and the readme has no heading that starts with "External services" or "Third-party services". The first call is named with file and line. |
| `meta.uninstall` | warn | no `uninstall.php` and no `register_uninstall_hook()` call. |
| `meta.pot` | error | the plugin has translatable strings (`__()`, `_e()`, `_n()`, `esc_html__()` and the like in PHP, or a script that names `@wordpress/i18n` or `wp.i18n`) and `languages/<slug>.pot` is missing or holds only its header. |
| `meta.dev-leftovers` | error | `*.log *.bak *~ *.orig *.rej *.swp *.swo *.tmp .DS_Store Thumbs.db error_log __MACOSX` anywhere. |

- The slug is the directory name; pass `--slug` when the checkout has another
  name. The main file is `<slug>.php`, else the first root PHP file with a
  `Plugin Name:` header, or `--main-file`.
- `.git`, `node_modules` and `vendor` are never scanned. `--exclude <dir>`
  (repeatable, relative to `--dir`) skips more for `meta.external-services`,
  `meta.uninstall`, `meta.pot` and `meta.dev-leftovers`. These rules match
  text: a line that starts as a comment is left out, a call inside a string
  is not.
- `meta.dev-leftovers` holds what is wrong in a repository checkout and a
  package alike. Names that are fine in a repository (`tests/`,
  `composer.json`, `*.test.js`, dotfiles) are left to `dist.forbidden`,
  `dist.dotfiles` and `dist.strays` of `ci_wp_verify_dist.sh`, which checks
  the package.
- Levels come from `lib/guards.sh`, as for `ci_wp_verify_dist.sh`;
  `--rule-level meta.uninstall=off` skips a rule by name. The `.wp-guards.yml`
  read is the one in the current directory: one in `--dir` is read only when
  the script runs from there.
- `--json <file>` writes `{"tool", "slug", "ok", "checks"}`. `checks` maps each
  rule id to `ok`, `level`, `status` (`pass`, `fail`, `off`) and `message`
  (every failure, joined with `; `). `ok` is false only for a failure at
  `error`. The text is printable ASCII: other bytes are `?`.
- The plugin is untrusted input. No symlink is read or followed (a symlinked
  readme, `LICENSE` or `languages/` counts as missing), a file name with a
  control character is refused (exit 2), and a value from a file is printed
  with control and non-ASCII bytes as `?`, cut to 80 characters, so it cannot
  start a workflow command. In GitHub Actions failures are annotations with a
  path from the repository root (see
  [Arguments and file paths](#arguments-and-file-paths)).

Exit codes: 0 every error-level rule passed; 1 an error-level rule failed;
2 bad arguments, a missing `--dir`, no main plugin file, a control character
in a file name, or a `--json` file that cannot be written.

### Check block assets: `ci_wp_block_asset_deps.sh`

Checks, in a running WordPress, that every script and style handle of the
plugin's blocks is registered, with every dependency. WordPress drops a script
whose dependency is not registered and prints nothing: the block is then
missing in the editor, and Plugin Check, PHPUnit and a front-end test still
pass. Run it on every WordPress version the plugin supports, the lowest
included.

```bash
scripts/ci_wp_block_asset_deps.sh --plugin my-plugin --path /var/www/html
scripts/ci_wp_block_asset_deps.sh --plugin my-plugin --container my-wpcli
scripts/ci_wp_block_asset_deps.sh --plugin my-plugin --wp test/bin/wp --path /var/www/html
```

| Rule | Default | Fails on |
|---|---|---|
| `block.asset-deps` | error | a block type of the plugin names an `editorScript`, `script`, `viewScript`, `editorStyle`, `style` or `viewStyle` handle that is not registered, or one that depends, directly or through other handles, on a handle that is not registered. Also a plugin that registers no block type, unless `--allow-no-blocks`. |

A failure names the block, the field, the handle, the missing dependency and
the WordPress version:

```text
ERROR [block.asset-deps] block my-plugin/chart: editorScript handle 'my-plugin-chart-editor-script' depends on 'react-jsx-runtime', which is not registered on WordPress 6.5.5; core registers it from WordPress 6.6: register a fallback handle, or raise Requires at least
```

- The WordPress install is the caller's, with the plugin installed and active.
  The script starts no container and installs nothing. `wp` runs on the host
  (`--wp <command>`, default `wp`) or with `docker exec` in a running container
  that has wp-cli (`--container <name>`, optional `--container-user`).
  `--wp` takes any command that accepts wp-cli arguments and PHP on stdin, such
  as a two-line wrapper around `docker compose run --rm -T <service> wp "$@"`.
  `--path` is the WordPress root: the current directory by default,
  `/var/www/html` with `--container`. `--url` selects a site of a multisite.
- Which blocks are the plugin's: `wp eval-file` runs
  `scripts/wp_block_asset_deps.php` twice, first with `--skip-plugins=<slug>`,
  then with the plugin loaded. A block type present only in the second run is
  the plugin's. Core's blocks and those of other plugins and the theme are not
  checked, whatever their handles look like. A block that another plugin
  registers only while this one is loaded counts as this plugin's. A must-use
  plugin is not in the active plugins and is refused (exit 3).
- The registries are read as they are after `init` in a wp-cli request, where
  `is_admin()` is false. A handle the plugin registers later, such as on
  `enqueue_block_editor_assets`, or only when `is_admin()`, is reported as not
  registered: register it on `init`, or set the rule to `warn`.
- Not checked: script modules (`viewScriptModule`), which live in another
  registry. A block of the plugin that has one is named in the output. Blocks
  registered only in JavaScript are not in the PHP registry and are not seen.
- The PHP file prints one JSON document: `wp_version`, `plugin`, `active`,
  `loaded`, `blocks` (every registered block type) and `findings` (`problem`,
  `block`, `field`, `handle`, `missing`, `via`). It reads the registries and
  changes nothing.
- Levels come from `lib/guards.sh`, as for `ci_wp_verify_dist.sh`. At `off`
  wp is not run.
- The plugin runs inside that WordPress, so everything wp prints is untrusted.
  wp runs from an empty directory with an empty `WP_CLI_CONFIG_PATH`
  (`docker exec`: from `/`, with `/dev/null`), so a `wp-cli.yml` in the
  caller's checkout or the container's working directory is not read; a
  `--wp` wrapper decides this for the command it runs. wp's output is printed
  with a `wp: ` prefix, CR as LF, and in GitHub Actions between
  `::stop-commands::` and a random token, which is printed on a line of its
  own. Report values are matched as text, never evaluated, and printed with
  control and non-ASCII bytes as `?`, `::` as `:?` and `##[` as `##?`. A block
  name that is not `namespace/name` in lower-case letters, digits and `-`, or
  a version with other characters than letters, digits, `.` and `-`, is
  exit 3 and is not printed.

Exit codes: 0 no error-level failure (also when the rule is `off`); 1 an
error-level failure; 2 bad arguments; 3 the check could not run: `wp` or
`docker` is missing, wp failed, the plugin is not active or not loaded, or the
report is incomplete or holds a bad block name or version. No level lowers 3.

#### A missing `react-jsx-runtime` before WordPress 6.6

A block built with a current `@wordpress/scripts` imports `react/jsx-runtime`,
and its `index.asset.php` lists the `react-jsx-runtime` script handle. Core
registers that handle from WordPress 6.6. On 6.5 and earlier the editor script
is dropped and the block is missing in the editor. Two remedies:

1. Register a fallback handle when core has none. Ship a copy of
   `wp-includes/js/dist/vendor/react-jsx-runtime.min.js` from WordPress 6.6 or
   later in the plugin (it sets `window.ReactJSXRuntime`, which the built
   script reads, and depends on `react`):

    ```php
    add_action( 'init', function () {
    	if ( ! wp_script_is( 'react-jsx-runtime', 'registered' ) ) {
    		wp_register_script(
    			'react-jsx-runtime',
    			plugins_url( 'assets/react-jsx-runtime.min.js', __FILE__ ),
    			array( 'react' ),
    			'18.3.1',
    			true
    		);
    	}
    } );
    ```

2. Raise `Requires at least:` to 6.6 in the plugin header and `readme.txt`,
   and drop the older versions from the test matrix.

### Smoke-test the plugin: `ci_wp_smoke.sh`

Starts a throwaway WordPress, activates the plugin and checks what every
plugin has to get right: it activates, its pages load without a PHP error,
its REST namespace answers, uninstall cleans up, and the same holds on
multisite. The plugin's own assertions run against the same stack.

```bash
scripts/ci_wp_smoke.sh --dir . --rest-namespace my-plugin/v1 --option-prefix my_plugin_
scripts/ci_wp_smoke.sh --dir . --wp-image wordpress:6.5.5-php8.3-apache --assert test/bin/assert.sh
scripts/ci_wp_smoke.sh --dir . --rule-level smoke.multisite=off
```

| Rule | Default | Fails on |
|---|---|---|
| `smoke.activate` | error | `wp plugin activate` fails, or the plugin is not active after it. |
| `smoke.pages` | error | the front page, `wp-admin/` or an admin page the plugin registers (`add_menu_page()`, `add_submenu_page()` and the wrappers) answers anything but HTTP 200. |
| `smoke.php-notices` | error | `debug.log` has a PHP fatal error, warning or notice, or a database error, between activation and uninstall. The message holds the log line. |
| `smoke.php-deprecated` | warn | the same for `PHP Deprecated:` lines. |
| `smoke.rest` | error | a `--rest-namespace` does not answer 200 at `/wp-json/<namespace>`. Not run without the option. |
| `smoke.assert` | error | the `--assert` script exits non-zero. Not run without the option. |
| `smoke.uninstall` | error | `wp plugin deactivate` or `wp plugin uninstall` fails, or an option or transient whose name starts with an `--option-prefix` is left. |
| `smoke.multisite` | error | after `wp core multisite-convert`: network activation fails, the front page, `wp-admin/`, `wp-admin/network/` or an admin page of the plugin is not 200, or `debug.log` has a PHP error. |

A failure names what was seen, and that part of `debug.log` follows:

```text
ERROR [smoke.php-notices] debug.log: PHP Notice:  Undefined index: tab in /var/www/html/wp-content/plugins/my-plugin/admin.php on line 41
debug.log: [07-Dec-2026 10:00:03 UTC] PHP Notice:  Undefined index: tab in /var/www/html/wp-content/plugins/my-plugin/admin.php on line 41
```

- Every rule runs, also after another failed, and the summary lists them all.
  A rule that is `off` is skipped: `smoke.multisite=off` leaves the multisite
  part out, `smoke.uninstall=off` only deactivates. Levels come from
  `lib/guards.sh`, as for `ci_wp_verify_dist.sh`.
- The stack is three services (`db`, `wordpress`, `wpcli`) in a compose
  project with a unique name, from the images pinned in `lib/ci_defaults.sh`:
  `CI_DEFAULT_WP_IMAGE`, `CI_DEFAULT_WP_DB_IMAGE` and
  `CI_DEFAULT_WP_CLI_IMAGE`. `--wp-image` takes another WordPress version: run
  the script once for the lowest version the plugin supports and once for the
  latest. The image is an apache variant of the official `wordpress` image.
- Order: install, pretty permalinks (`/%postname%/`), activate, load the
  pages, REST, `--assert`, deactivate and uninstall, then the multisite part.
  `wp plugin uninstall` runs with `--skip-delete`: the uninstall code runs and
  the files stay.
- Whose line is it: the front page and `wp-admin/` are loaded once before
  activation, and again after the multisite conversion. A `debug.log` line
  seen then, time stamp aside, is core's and is not reported, for example a
  deprecation of an old WordPress on a new PHP. Core's "Something may be
  wrong with WordPress.org" warning is left out too: it says api.wordpress.org
  did not answer. `DISABLE_WP_CRON` is set, so no scheduled task of core
  writes to the log behind a page load.
- The admin pages are read in an admin request, from a file the script copies
  into `wp-content/mu-plugins` (`scripts/wp_smoke.php`): a plugin that loads
  its admin code only when `is_admin()` is true is covered. A page registered
  only for the network admin is not loaded.
- The `--assert` script runs on the host while the plugin is active on the
  single site, with these variables:

    | Variable | Value |
    |---|---|
    | `WP_SMOKE_WP` | wp in the stack: `"$WP_SMOKE_WP" option get blogname` |
    | `WP_SMOKE_CURL` | curl in the `wordpress` container |
    | `WP_SMOKE_URL` | the site URL for `WP_SMOKE_CURL`: `http://localhost` |
    | `WP_SMOKE_COOKIES` | a cookie file in that container, logged in as the administrator: `"$WP_SMOKE_CURL" -b "$WP_SMOKE_COOKIES" "$WP_SMOKE_URL/wp-admin/"` |
    | `WP_SMOKE_SLUG`, `WP_SMOKE_PROJECT`, `WP_SMOKE_COMPOSE_FILE` | the slug, and the compose project and file of the stack |

- The plugin is untrusted input, and its PHP runs in the containers. No port
  is published: pages are loaded with curl inside the `wordpress` container.
  The only host mount is the plugin directory, read-only. Containers and
  volumes are removed on exit, also after a failure or a cancelled job. The
  containers keep their outbound network. wp runs from `/` with an empty
  `WP_CLI_CONFIG_PATH`, so no `wp-cli.yml` of the plugin is read. Text from
  the plugin (wp output, `debug.log`, the output of `--assert`) is printed
  with a prefix and, in GitHub Actions, between `::stop-commands::` and a
  random token; a value in a message is ASCII without control characters,
  `::` or `##[`. An image, slug, namespace or prefix that could be read as an
  option or as YAML is refused (exit 2). The `--assert` script itself runs on
  the host, as any other script of the checkout would.

Exit codes: 0 no error-level rule failed; 1 an error-level rule failed; 2 bad
arguments; 3 the stack could not run (no docker or docker compose, the stack
did not start, WordPress did not install, or WordPress without the plugin did
not answer), at any level.

### Run the tests: `ci_wp_phpunit.sh`

Provisions the WordPress test library and core from one `wordpress-develop`
release, writes `wp-tests-config.php`, and runs the plugin's tests. A plugin
needs no `bin/install-wp-tests.sh` of its own. The release tag is cloned
shallowly and its commit checked against `config/wordpress_develop_pins.tsv`.
`latest` (the default) and a minor like `7.1` mean the newest matching tag in
that file, so a release that is not yet pinned is not picked up. A full X.Y.Z
that the file does not list is refused (exit 2) unless `--wp-commit <sha>`
names the commit or `--allow-unpinned-wp true` accepts it unchecked.

```bash
# start a database in Docker, and remove it afterwards
scripts/ci_wp_phpunit.sh --workdir . --db-image mysql:8.0 --wp-version 6.5

# a database that already exists, as in a CI service container
scripts/ci_wp_phpunit.sh --workdir . --db-host 127.0.0.1 --db-port 3306
```

- `--wp-version` takes `X.Y.Z`, `X.Y` (the newest release of that minor) or
  `latest`.
- `--wp-tests-dir` and `--wp-core-dir` are removed and rewritten, so each must
  be an absolute path with no `.` or `..` component that is not, and does not
  contain, the plugin, the working directory or `$HOME` (symlinks are
  resolved first). Defaults: `/tmp/wordpress-tests-lib`, `/tmp/wordpress`.
- `--skip-provision true` reuses a library already there.
- `--php-image` runs the tests in that image. The database must then be one a
  container can reach.
- `--multisite 1` runs the suite as multisite.
- The plugin is untrusted input. The output of the test command is printed on
  stderr while it runs, each line behind `phpunit: `, and no line of it runs
  as a GitHub workflow command. The same goes for git and cp (`git: `,
  `cp: `) and for a tag name from upstream (see
  [guards](modules/guards.md#untrusted-text)).

Exit codes: 0 passed; 1 the database did not start or provisioning failed;
2 bad arguments; N the test command's own code.

### Run plugin-check: `ci_wp_plugin_check.sh`

Starts WordPress from the caller's Docker Compose file, installs it, activates
the plugin, installs the
[plugin-check](https://wordpress.org/plugins/plugin-check/) plugin, and runs
`wp plugin check`. Reports land in `--out-dir` as `plugin-check.json` and
`meta-check.json`.

```bash
scripts/ci_wp_plugin_check.sh \
  --compose-file test/docker-compose.yml \
  --plugin-slug my-plugin \
  --plugin-src . \
  --exclude-directories "vendor,node_modules,test" \
  --fail-on-findings true
```

- The compose file is the caller's. It needs a database, a WordPress and a
  WP-CLI service (`--db-service`, `--wordpress-service`, `--wpcli-service`).
  The plugin source path reaches it in the `PLUGIN_SRC` variable
  (`--plugin-src-env`).
- `--php-lint-command`, `--phpcs-warning-command` and `--phpunit-command` run on
  the host first. PHPCS warnings never fail the run.
- Findings fail the run only with `--fail-on-findings true` (exit 4). The
  default reports them and exits 0.
- `--multisite` and `--activate-network` default to `true`.
- `--cleanup false` keeps the containers for inspection.
- The plugin is untrusted input: its code runs in the lint, PHPCS and PHPUnit
  commands and inside WordPress. Their output and that of docker compose and
  wp-cli is printed on stderr while they run, each line behind `php-lint: `,
  `phpcs: `, `phpunit: `, `compose: ` or `wp: `, and the verdict of the report
  behind `plugin-check: `. No line of it runs as a GitHub workflow command
  (see [guards](modules/guards.md#untrusted-text)). The JSON reports are
  written as wp printed them.

Exit codes: 0 clean or report-only; 1 the database did not become ready;
2 bad arguments; 4 errors found, or plugin-check unavailable, with
`--fail-on-findings true`; 5 a report could not be parsed; N a failing lint,
PHPUnit or setup command's own code. More on the excludes in
[Usage](usage.md#reusable-workflow-helper-scripts).

## Pimcore

`ci_pimcore_bundle_check.sh` checks a Pimcore bundle. Optional host-side lint,
PHPCS and PHPUnit commands run first, after `composer install` on the host.
Then `composer install`, PHPCS, PHPStan and PHPUnit run inside the PHP service
of the caller's compose file.

```bash
scripts/ci_pimcore_bundle_check.sh \
  --compose-file test/docker-compose.yml \
  --phpstan-command "vendor/bin/phpstan analyse"
```

Findings fail the run by default (`--fail-on-findings true`, exit 1).

## Node, Go and Rust

```bash
scripts/ci_node.sh --workdir web          # install, lint, test, build in Docker
scripts/ci_go.sh --skip-build             # lint and test in Docker
bash scripts/local_test_node.sh --quick   # the same checks on the host
bash scripts/local_test_go.sh --quick
bash scripts/local_test_rust.sh --quick   # rustup's stable, not the first cargo on PATH
```

Each `--skip-*` flag drops one step, and `--no-docker` runs on the host. There
is no Bash `ci_rust.sh`: `local_test_rust.sh` is the Rust gate.
`ps/scripts/ci_node.ps1`, `ci_go.ps1` and `ci_rust.ps1` run the same checks
natively on Windows, or in Docker Desktop with `-UseDocker`. More in
[Git hook setup and local test runners](usage.md#git-hook-setup-and-local-test-runners).

## Mobile

```bash
scripts/ci_flutter.sh --workdir app                   # analyze, test, build
scripts/ci_gradle.sh --workdir android                # build, test, lint, detekt
bash scripts/local_test_gradle.sh --dir android --android
bash scripts/generate-android-keystore.sh ./release.jks
scripts/ci_ios.sh --skip-build                        # macOS with Xcode only
```

`ci_ios.sh` runs on the host and exits 3 anywhere without Xcode. The `adb`,
`android`, `flutter`, `gradle`, `ios` and `screencap` modules hold the functions
these scripts use; see the [API index](api.md).
