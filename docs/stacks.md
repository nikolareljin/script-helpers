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

| Stack | Scripts | Guide |
|---|---|---|
| WordPress | `ci_wp_build.sh`, `ci_wp_verify_dist.sh`, `wp_version_bump.sh`, `ci_wp_release_gate.sh`, `ci_wp_phpunit.sh`, `ci_wp_plugin_check.sh` | [below](#wordpress) |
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

Four scripts cover a plugin: build the package, verify what it ships, run its
PHPUnit suite, and run WordPress plugin-check against it. They run unchanged in CI and on a laptop.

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
  are set, and failures are annotations.
- Levels come from `lib/guards.sh`, as for `ci_wp_verify_dist.sh`.

Exit codes: 0 the POT is current or was replaced; 1 an error-level rule
failed and the POT was not replaced; 2 bad arguments; 3 the POT could not be
generated or written (no wp and no docker, or `make-pot` failed), at any
level.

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
