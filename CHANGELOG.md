## Unreleased

## 2026-12-21 — v0.68.2

### Fixed

- **`check_scan_output.py` decodes UTF-16 without a byte order mark and NUL-padded input.** Data with NUL bytes is read a second and third time: as UTF-16, with the byte order taken from where the NUL bytes sit, and with the NUL bytes removed (padding, UTF-32). Every reading gets every check, and the notice names the tool. Outside `.py`, `.sh`, `.ps1`, `.yml` and `.yaml` files, report content also counts after other text on its line: JSON, the CSV header, the report marker and a local report path anywhere; two different native field names, or a native status line, after at most 256 printable characters. A file with one of those suffixes is read as source only without NUL bytes or with a byte order mark; its other readings get the rule for every other file. In `.js`, `.cjs` and `.mjs` files the report marker counts only alone on its line, as in those five, so a statement that writes it passes; every other rule there is unchanged. The marker's line ends at any line-ending character (carriage return, form feed, U+2028 and the like), not only at a line feed. In a file above 64 MiB the report-key scan reads UTF-16 and NUL-padded data too. A failed JSON decode is tried on a short piece first, so data that only looks like JSON costs no line count of the whole file. A JSON value printed over several lines also counts when each of its lines starts with the same number of other characters, as in a quoted reply or a log with timestamps. A long line that repeats a column name, digits and colons, or brackets that never close is read in time linear in its length, and so is a long run of empty lines; a CSV header after a column name in single quotes on its line counts, and a column name with any line-ending character before its comma starts no header; text with more unclosed JSON values than 16 times its length plus 4 MiB of decoding covers is not checked (exit 2); a line of a value printed after other characters counts whole, and as 16 characters at least. Data with NUL bytes takes up to twice as long to check. Tests: `test_utf16_without_bom_and_nul_padded_reports_are_refused`, `test_utf16_without_bom_report_names_its_tool`, `test_report_after_other_text_on_its_line_is_refused`, `test_source_suffix_does_not_cover_data_with_nul_bytes`, `test_json_report_with_a_prefix_on_every_line_is_refused`, `test_long_lines_of_repeated_report_text_take_linear_time`, `test_marker_in_a_script_statement_passes_and_alone_on_its_line_is_refused` and `test_report_keys_in_utf16_or_nul_padded_data_are_incomplete` in `tests/scan_output_test.py`, each of which fails without the fix, and `test_ordinary_text_and_binary_data_with_nul_bytes_pass`.
- **The gh wrapper now scans text passed after global options and in `--comment`, merge bodies and workflow inputs.** `scripts/guard_gh.py` runs a gh command only when it lists it: `completion`, `help`, `version` and the subcommands of `auth`, `config` and `secret` run unchecked; a read-only command (`pr list`, `issue view`, `release download`, `gh search` and the like) has its arguments checked, a `--search` query for example, and its output shown as it comes; `api` and every other listed subcommand has its arguments, named files and file operands checked and its output captured, so `pr close --comment`, `pr merge --body`, `workflow run -f`, `label create --description`, `variable set` and `repo create --description` are checked, with `-R`/`--repo` before the subcommand too. Refused: an alias, an extension or a subcommand the wrapper does not know, in every group (gh runs an alias set inside `auth`, `search` or `repo deploy-key` like one at the top), `alias set`, `alias import`, `extension exec`, every `codespace` subcommand except `list`, `view`, `logs`, `stop`, `delete` and `rebuild`, any option but `-R`, `--repo` and `--hostname` between a group and its subcommand (gh hands it to the subcommand: `gh release --clobber 1.0 upload notes.txt` uploads the file), a value given as an argument of its own or an operand after `--` that is written like an option that reads a file or takes the text from the commits, the tag or a local repository (`--title -Fnotes.md`, `--body --fill`, `--description -s.` in `repo create`; write `--title=-Fnotes.md`), grouped short options (`-sd`; write `-s -d`) and `-x=value`, `--help`, `-h` or `--version` before a command (gh still runs an alias after them, and `gh repo -h x create` is `repo create --homepage x`), `gh help` with an option or with a name that is not a help topic or a group every gh has (`gh help <extension> <arguments>` runs the extension), the short forms `-w`, `-e`, `-T` and `-f` of the options that take the body from a browser, an editor, a template or the commits, `repo create --source` and `--push`, a value gh would read from standard input without an option naming it (`workflow run --json`, `variable set` without `--env-file` or a `--body` that is not empty, `gist create` and `ssh-key add` without a file, a typed field `key=@-`), and a path that is not a regular file (a pipe, a terminal, a directory); `-` stays the way to pass standard input. gh reads a private copy of every checked file, under the same name, so a file that changes after the check is not sent, and it gets no standard input of its own. A body that links to a file `--attach` names (`--body '![shot](shot.png)' --attach shot.png`, a body file, a document of `issue artifact create`) is refused with a message: gh finds that link by the file's path, the copy has another one, so the link would stay as written and the upload be added at the end. A body option with an empty value (`release create --notes ""`) still counts as a body, and `pr comment --delete-last` needs none. Text is checked as the bytes passed, whatever the locale's encoding. Also checked: the files of `issue artifact create`, `-Fkey=@file` written as one argument, `pr review --attach`, `variable set --env-file`, a `release create` asset after `-d`, and the key file of `ssh-key add`, `gpg-key add` and `repo deploy-key add`. A raw field (`-f body=@name ...`) is text and no longer refused as a missing file, and `api` takes an empty array field (`-F 'labels[]'`). Docs: `docs/security-gates.md`. Tests: `tests/scan_output_test.py` (fail without the fix).

## 2026-12-08 — v0.68.1

### Fixed

- **WordPress guard scripts read help only as the first argument and name files from the repository root.** In every `ci_wp_*.sh` and in `wp_version_bump.sh`, `-h`/`--help` prints the help and exits 0 only as the first argument; anywhere else it is exit 2. `ci_wp_release_gate.sh --main-file --help` printed the help and exited 0, so the step passed with nothing checked. An option value that starts with `-` is exit 2 (`--main-file needs a value, and '--help' starts with '-'`), through the new `guards_require_value` in `lib/guards.sh`; the exceptions are the passwords `--db-password` and `--admin-password`, and `--config=FILE` for a levels file with such a name. With the plugin in a subdirectory, `ci_wp_release_gate.sh` and `ci_wp_verify_dist.sh --dir` name a failing file by its path from the repository root (`::error file=plugins/my-plugin/readme.txt`, not `file=readme.txt`), so the annotation attaches to the file; `ci_wp_make_pot.sh` now also takes the root from `GITHUB_WORKSPACE` when the step runs in another directory. The root is `--repo-root <dir>` (new, on these three and on `ci_wp_plugin_meta_check.sh`), else `GITHUB_WORKSPACE` when the plugin is inside it; new `guards_set_repo_root`, `guards_file_prefix` and `guards_repo_file` in `lib/guards.sh`. A plugin at the repository root is named as before. Bash 3.2 compatible. Docs: `docs/stacks.md`, `docs/modules/guards.md`. Tests: `tests/wp_guard_args_test.sh`, `tests/guards_test.sh`, `tests/wp_version_bump_test.sh`, `tests/ci_wp_verify_dist_test.sh`, `tests/ci_wp_make_pot_test.sh`, `tests/ci_wp_plugin_meta_check_test.sh` (fail without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/342
- **`rm -rf` refuses an empty path and `/`.** New `lib/safe_rm.sh`: `safe_rm_rf [--under <parent>] <path>...` checks every path before `rm -rf --` runs and exits 2 with nothing removed for an empty path, `/` or `//`, and with `--under` for a path not below the parent or with a `..` component. The `ci_*`, `ci_wp_*`, `build_brew_tarball.sh`, `publish_homebrew.sh`, `docs_site.sh`, `signing_secrets.sh`, `wp_version_bump.sh`, `preflight.sh` and `prepare_public.sh` removals go through it; the hook scripts, which run without the library, test the path in place. `setup-hooks.sh --global --uninstall` with `SCRIPT_HELPERS_HOOKS_HOME=/` ran `rm -rf` on `//lib` and `//scripts`; it now exits 1 before changing anything. `trap_stack_push` and `dir_arg` also refuse `//`. A valid path is removed as before. Bash 3.2 compatible. Docs: `docs/modules/safe_rm.md`. Tests: `tests/safe_rm_test.sh`, `tests/setup_hooks_args_test.sh`, `tests/trap_stack_test.sh` (fail without the fix).

## 2026-12-07 — v0.68.0

### Added

- **`scripts/ci_wp_smoke.sh`: WordPress plugin smoke test.** Starts a compose stack (`db`, `wordpress`, `wpcli`) from pinned images, installs WordPress with pretty permalinks and checks eight rules, each with a level from `lib/guards.sh`: `smoke.activate`, `smoke.pages` (the front page, `wp-admin/` and every admin page the plugin registers answer 200), `smoke.php-notices` (no PHP fatal error, warning or notice and no database error in `debug.log`; the message holds the log line), `smoke.php-deprecated` (default `warn`), `smoke.rest` (`--rest-namespace` answers 200), `smoke.assert` (the plugin's own `--assert` script, run against the same stack with `WP_SMOKE_WP`, `WP_SMOKE_CURL` and `WP_SMOKE_URL`), `smoke.uninstall` (no option or transient with an `--option-prefix` is left) and `smoke.multisite` (network activation, pages and log after `wp core multisite-convert`). Every rule runs and the summary lists them all. Example: a notice on a settings page fails with `ERROR [smoke.php-notices] debug.log: PHP Notice: ...`. A `debug.log` line also written before activation is core's and is not reported. `--wp-image` takes the WordPress version; the default is the new `CI_DEFAULT_WP_IMAGE` (`CI_DEFAULT_WP_DB_IMAGE` for the database) in `lib/ci_defaults.sh`. No port is published, the plugin directory is the only host mount and is read-only, the compose project name is unique per run, and containers and volumes are removed on exit. wp runs from `/` with an empty `WP_CLI_CONFIG_PATH`; text from the plugin is printed with a prefix and, in GitHub Actions, between `::stop-commands::` and a random token; an image, slug, namespace or prefix that could be read as an option or as YAML is exit 2. A stack that cannot run is exit 3 at any level. Bash 3.2 compatible. Docs: `docs/stacks.md`. Tests: `tests/ci_wp_smoke_test.sh` (stand-ins, and a real stack when the images are pulled; fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/250
- **`scripts/ci_wp_block_asset_deps.sh`: WordPress block asset dependency check.** In a running WordPress with the plugin active (`--path`, with host `wp`, a `--wp` command, or `docker exec` in a `--container`), `wp eval-file` runs the new `scripts/wp_block_asset_deps.php`, which walks `WP_Block_Type_Registry` and the script and style registries and prints JSON. Rule `block.asset-deps` (default `error`, levels from `lib/guards.sh`) fails when an `editorScript`, `script`, `viewScript`, `editorStyle`, `style` or `viewStyle` handle of one of the plugin's blocks is not registered, or depends, directly or through other handles, on one that is not; the message names block, field, handle, dependency and WordPress version. Example: a block built with a current `@wordpress/scripts` depends on `react-jsx-runtime`, which core registers from 6.6, so on 6.5 the block is missing in the editor. The plugin's blocks are those absent from a first run with `--skip-plugins=<slug>`; core's and other plugins' blocks are not checked. A plugin with no block type fails unless `--allow-no-blocks`; wp missing or failing, an inactive plugin or an incomplete report is exit 3 at any level. Script modules (`viewScriptModule`) are not checked. wp runs from an empty directory with an empty `WP_CLI_CONFIG_PATH`, and its output is printed with a prefix and, in GitHub Actions, between `::stop-commands::` and a random token. The script starts no WordPress. New test image pins in `lib/ci_defaults.sh`: `CI_DEFAULT_WP_TEST_FLOOR_IMAGE`, `CI_DEFAULT_WP_TEST_IMAGE`, `CI_DEFAULT_WP_TEST_DB_IMAGE`. Bash 3.2 compatible. Docs: `docs/stacks.md`, with the remedies for `react-jsx-runtime`. Tests: `tests/ci_wp_block_asset_deps_test.sh` (stand-ins, and real WordPress 6.5.5 and 6.6.2 when the images are pulled; fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/249
- **`scripts/ci_wp_plugin_meta_check.sh`: WordPress plugin metadata check.** Checks eleven rules on the plugin header, `readme.txt` and the tree, each with a level from `lib/guards.sh`: `meta.text-domain` (the slug, `Domain Path: /languages`), `meta.requires` (`Requires at least` and `Requires PHP` in header and readme, equal), `meta.tested-up-to`, `meta.stable-tag` (equals `Version:`, or `trunk`), `meta.license` (GPL-compatible), `meta.license-file` (a root `LICENSE` holds the license the header names; default `warn`), `meta.readme-sections` (Description, Installation, Changelog), `meta.external-services` (a `wp_remote_*` or `curl_init` call needs an "External services" heading in the readme), `meta.uninstall` (default `warn`), `meta.pot` (`languages/<slug>.pot` has strings when the plugin does) and `meta.dev-leftovers`. `--rule-level id=off` skips a rule; `--json <file>` writes rule id, level, status and message. It is bash and runs no PHP: the plugin is parsed as text, no symlink is followed, a file name with a control character is exit 2, and values from files are printed with control and non-ASCII bytes as `?`. Bash 3.2 compatible. Docs: `docs/stacks.md`. Tests: `tests/ci_wp_plugin_meta_check_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/248
- **`scripts/wp_version_bump.sh` and `scripts/ci_wp_release_gate.sh`: WordPress plugin version bump and release check.** `wp_version_bump.sh --bump major|minor|patch|X.Y.Z` sets the main file `Version:`, readme `Stable tag:`, an optional `--version-constant` and the `package.json` / `composer.json` `"version"`; a duplicated, missing or drifted source is refused and nothing is written, and only the version bytes change (CRLF, final newline, mode kept; temp file plus `mv`). `ci_wp_release_gate.sh --ref release/X.Y.Z` (or a tag, `v` prefix optional) checks four rules with `lib/guards.sh` levels: `release.version` (every source, with file, line and both values), `release.changelog` (`## [X.Y.Z]` in `CHANGELOG.md`), `release.readme-changelog` and `release.upgrade-notice` (`= X.Y.Z =` in the readme). Bash 3.2 compatible. Docs: `docs/stacks.md`. Tests: `tests/wp_version_bump_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/247
- **`scripts/ci_wp_make_pot.sh`: WordPress POT with stable headers.** Runs `wp i18n make-pot --no-location` (host `wp`, else the new `CI_DEFAULT_WP_CLI_IMAGE` in docker as the host user, source read-only) and rewrites the header: no years or author e-mail in the copyright line, `Project-Id-Version` from `--name`, `Report-Msgid-Bugs-To` from `--bugs-url`, placeholder `Last-Translator` and `Language-Team`, no `POT-Creation-Date`, plain `X-Generator`. Writes only when the bytes change, so a second run on an unchanged tree leaves no diff; in GitHub Actions sets `changed` and `strings` outputs. Rules `pot.min-strings` (default 10; at `error` a short POT does not replace the committed one) and `pot.headers` take levels from `lib/guards.sh`; no wp-cli, or a failed `make-pot`, is exit 3 at any level. wp runs from an empty directory with an empty `WP_CLI_CONFIG_PATH`, so a `wp-cli.yml` in the plugin is never loaded, and its output is prefixed and wrapped in `::stop-commands::` in Actions. Bash 3.2 compatible. Docs: `docs/stacks.md`. Tests: `tests/ci_wp_make_pot_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/246
- **`scripts/ci_wp_verify_dist.sh`: verify a WordPress plugin payload before it ships.** Takes `--dir` or `--zip` and reports every violation of ten rules (`dist.forbidden`, `dist.dotfiles`, `dist.symlinks`, `dist.strays`, `dist.required`, `dist.version`, `dist.size`, `dist.pot`, `dist.secrets`, `dist.manifest`), each with a level from `lib/guards.sh`. `--max-size-kb` (default 10240) is a hard stop no level lowers; above 25600 it needs `--allow-oversize`. `dist.secrets` runs the pinned gitleaks on the payload (nested archives 3 deep, and the printable strings of every file and of the zip itself, so binaries, the zip comment and paths the default rules skip are covered) and `check_sensitive.sh --binary`, fails closed without gitleaks, and prints file and rule only (in CI, one line with neither). Writes a sorted manifest next to the zip. Bash 3.2 compatible. Docs: `docs/stacks.md`. Tests: `tests/ci_wp_verify_dist_test.sh`, fixture `tests/fixtures/wp-plugin-clean` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/245
- **`lib/guards.sh`: rule ids, levels and reporting for guard scripts.** `guards_rule_register` takes an id and a default level (`error`, `warn`, `off`). The level of a rule comes from a per-rule setting (`--rule-level id=level`, then the `.wp-guards.yml` `rules:` map, then `WP_GUARDS_RULE_LEVELS`), then a global one (`--level`, then `.wp-guards.yml` `level:`, then `WP_GUARDS_LEVEL`), then the default; an invalid level is refused with exit 2. `guards_fail` prints `::error`/`::warning` annotations with file and line when `GITHUB_ACTIONS=true`, plain text otherwise; `guards_summary` prints rule, level and result, appends the table to `GITHUB_STEP_SUMMARY`, and exits 1 only when an `error`-level rule failed. Bash 3.2 compatible. Docs: `docs/modules/guards.md`. Tests: `tests/guards_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/244
- **CI lints workflows with actionlint.** `scripts/lint_actionlint.sh` (`make lint-actionlint`) downloads actionlint 1.7.12, refuses an archive whose SHA-256 does not match `lib/ci_defaults.sh`, and runs it on `.github/workflows`; `lint-and-examples` runs it. Exit 1 on a finding, 3 when the binary cannot be had or fails. Tests: `tests/lint_actionlint_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/226
- **preflight has a `django` stack.** A directory with `manage.py` is checked by the new `scripts/local_test_django.sh`, which runs `ci_django.sh` (install, `migrate`, `makemigrations --check`, `manage.py test`) on the host with a project venv or a pip-installable `python`, else in the python image from `lib/ci_defaults.sh` (PEP 668); without docker it is a `SKIP`. The directory is no longer also a `python` stack. Same in `preflight.ps1` (`-Stack django`). Tests: `tests/preflight_django_node_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/159
- **`setup-hooks.ps1 --print-bash`.** Prints the bash path `Find-GitBash` picks and exits 0, or exits 2 with the usual message when Git Bash is missing; with any other argument it exits 2. A tool that runs `setup-hooks.sh` itself uses this lookup instead of a copy. Tests: `ps/tests/setup_hooks_print_bash_test.ps1`, run under Windows PowerShell and pwsh on `windows-security-hooks` and on the `powershell` job (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/176

### Changed

- **CI runs the PowerShell behaviour tests from a file.** Fed to `pwsh -Command -` on stdin, the step ignored `exit $failed` and passed with a failing `ps/tests/*_test.ps1`. With this change and the new test alone the `powershell` job fails, as it should.
- **CI skips the shell steps and the Windows and PowerShell jobs on a docs-only pull request.** A change touching only `docs/**`, `site/**` or `*.md` (not `CHANGELOG.md` or the generated `docs/commands.md`, nor `*.md` under `tests/` or `templates/`) is classified by `scripts/ci_docs_only.sh`; jobs skip by a job-level `if:`, so the required `lint-and-examples` check still runs and reports. Push to `main` runs everything. Tests: `tests/ci_docs_only_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/227
- **`local_test_node.sh` runs the `lint` and `build` scripts.** Each runs when `package.json` declares it; `--quick` skips the build. Without a `test` script, install, lint and build still run and a failure fails the step; the SKIP reason names what passed. preflight's node step is `lint + test + build` (`lint + test` with `--quick`). Tests: `tests/preflight_django_node_test.sh`. https://github.com/nikolareljin/script-helpers/issues/159 `--quick` with dependencies declared and no `node_modules` is a SKIP, not a failed lint.

### Fixed

- **The other `ci_*` stack scripts print no tool output as a GitHub workflow command.** `ci_django.sh`, `ci_flutter.sh`, `ci_go.sh`, `ci_gradle.sh`, `ci_ios.sh`, `ci_laravel.sh`, `ci_node.sh`, `ci_pimcore_bundle_check.sh`, `ci_python.sh` and `ci_security.sh` streamed what the checked project's installs, builds, tests, docker compose and scanners print as it was, so a test that printed `::error::x`, `##[error]x` or a CR-split line ran a command in the caller's job. Every tool call now goes through `guards_run_untrusted` (and the foxguard error log of `ci_security.sh` through `guards_log_untrusted`): the output is on stderr, not stdout, each line behind a prefix (`lint: `, `test: `, `gradle: `, `Tests: `, `phpunit: `, `npm-audit: ` ...), and in Actions inside a `::stop-commands::` block. Exit codes are unchanged. A command given as an option (`--test-cmd`, `--test-command` ...) is logged as typed: `log_info` ran its backslash escapes. `ci_gitleaks_report.sh` was audited and is unchanged: it runs no tool and prints no report content. On bash 3.2 `ci_pimcore_bundle_check.sh` (always) and `ci_wp_plugin_check.sh` (with `--db-password ''`) stopped at the database wait with `db_exec_env_args[@]: unbound variable`; the empty array is now expanded with `${a[@]+"${a[@]}"}`. Docs: `docs/stacks.md`. Tests: `tests/ci_untrusted_output_test.sh`, one case per script and mode with `tests/fixtures/hostile_tool.sh` (fail without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/338
- **`ci_wp_build.sh`, `ci_wp_phpunit.sh` and `ci_wp_plugin_check.sh` print no plugin text as a GitHub workflow command.** The three scripts streamed composer, npm, PHPUnit, PHPCS, wp-cli, docker compose, rsync, zip and git output to the log as it was, so a test or a build that printed `::error::x`, `##[error]x` or a CR-split line ran a command in the caller's job. `log_info`, `log_warn` and `log_error` print with `echo -e`: a `Version:` header, a symlink name or an upstream tag name holding `\n\x3a\x3aerror\x3a\x3ax` started a line with `::error::`, and `##[` in one ran anywhere in the line. `lib/guards.sh` gets `guards_run_untrusted [--keep-stdout] <prefix> <command...>`: it runs the command and prints its output on stderr while it runs (`<prefix>: ` per line, CR as a line end, `##[` as `##?`, and in Actions `::stop-commands::` with a random token, opened at the first line and closed on a line of its own), and returns the command's exit code whatever `errexit` and `pipefail` are, when the command returns: a process it left in the background is not waited for. Live, not captured and replayed: a test run that hangs shows where it stopped. `guards_clean_e` is `guards_clean` with backslashes doubled, for a value in a `log_*` message; `guards_typed_e` only doubles them, and `ci_wp_build.sh` and `ci_wp_phpunit.sh` use it for the command they log, so `printf "a\nb"` is shown as typed, not split in two lines. Behaviour changes: the tool output of the three scripts is on stderr, not stdout, each line behind `composer: `, `assets: `, `rsync: `, `zip: `, `phpunit: `, `git: `, `cp: `, `php-lint: `, `phpcs: `, `compose: ` or `wp: `; the verdict of the plugin-check report is `plugin-check: ...` on stderr; `guards_log_untrusted` prints a CRLF line once, not followed by an empty line, and no longer needs `awk`. The JSON reports, exit codes and package contents are unchanged. Bash 3.2 compatible. Docs: `docs/modules/guards.md`, `docs/stacks.md`. Tests: `tests/guards_test.sh`, `tests/ci_wp_build_test.sh`, `tests/ci_wp_phpunit_test.sh`, `tests/ci_wp_plugin_check_test.sh` with `tests/fixtures/hostile_tool.sh` (fail without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/335
- **WordPress guard scripts print no plugin text as a GitHub workflow command.** `ci_wp_verify_dist.sh` echoed the `unzip` log and `ci_wp_release_gate.sh` the errors of `wp_version_bump.sh` (two leading spaces, which the runner trims), so a zip member or file named `::add-mask::x` ran as a command. `ci_wp_make_pot.sh` printed the `::stop-commands::` resume token right after the wp-cli log: a log without a final newline left the token behind the prefix and commands off for the rest of the job. New in `lib/guards.sh`: `guards_log_untrusted <prefix> <file>...` (CR as LF, a prefix per line, `##[` as `##?`, a final newline, and in Actions `::stop-commands::` with a random token closed on a line of its own) and `guards_clean <text> [max]` (control and non-ASCII bytes as `?`, `::` as `:?`, `##[` as `##?`). The three scripts, `wp_version_bump.sh`, `ci_wp_plugin_meta_check.sh` and `ci_wp_block_asset_deps.sh` (in place of its own `clean` and `show_log`) use them for logs, paths, slugs, version values and usage errors; `wp_version_bump.sh --show` prints `##[` as `##?`. `guards_fail` without `GITHUB_ACTIONS=true` prints one line, with control characters as `?` and `##[` as `##?`: a file name with a newline started a line of its own, also from a container that was not handed `GITHUB_ACTIONS`. The `[guards]` usage errors, which quote `.wp-guards.yml` of the checked repository, go through `guards_clean`. Visible changes: the gate's prefix is `sources: `, an empty log prints nothing, and `ci_wp_plugin_meta_check.sh` shows `::` in a value as `:?`. Docs: `docs/modules/guards.md`, `docs/stacks.md`. Tests: `tests/guards_test.sh`, `tests/ci_wp_verify_dist_test.sh`, `tests/wp_version_bump_test.sh`, `tests/ci_wp_make_pot_test.sh` with `tests/fixtures/workflow_commands.awk` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/330
- **`make test-bash32` passes on `main` again.** `scripts/lint_actionlint.sh` checked the archive with `shasum` or else `openssl`, so a host with only `sha256sum` (Alpine, the bash 3.2 image) failed with exit 127; it now uses `foxguard_sha256` (shasum, sha256sum, openssl) and exits 3 when none exists. `tests/lint_actionlint_test.sh` computed its fixture checksum with bare `shasum`; it uses the same helper and covers a sha256sum-only `PATH` (fails without the fix). The `publish_homebrew_test.sh` failure reported in the issue was fixed by https://github.com/nikolareljin/script-helpers/pull/242 (it runs from its temp directory). Closes https://github.com/nikolareljin/script-helpers/issues/156
- **`./dev` overrides of shared verbs see the words after the verb.** `parse_dev_options` takes `backend`, `frontend`, `web` ... as `DEV_TARGET`, a second one replacing the first, so `./dev start backend frontend` reached `project_start` and compose as `DEV_TARGET=frontend` with nothing else. The template now keeps the words as typed in `DEV_VERB_ARGS` (`$DEV_VERB_ARGS` in `cli.ps1`), and with `SVC_BACKEND=compose`, `start`, `stop`, `restart` and `logs` pass them to compose as service names. `svc_start`, `svc_stop`, `svc_restart` and `svc_logs` take compose service names; a named `svc_stop` runs `compose stop`, never `down`. Tests: `tests/dev_service_verbs_test.sh`, `tests/service_test.sh` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/160
- **`setup-hooks.sh` keeps a POSIX-style previous `core.hooksPath` on Windows.** Git Bash rewrote `/opt/employer-hooks` to `C:/Program Files/Git/opt/employer-hooks` when the script saved it, so `--uninstall` and `--global --uninstall` restored the wrong path. The `git config` calls that save or restore a hooks path now set `MSYS2_ARG_CONV_EXCL` to the value, so Git Bash leaves that one argument alone. Tests: `tests/setup_hooks_chain_test.sh` case 7a, run on `windows-hooks-chain` (fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/177

## 2026-12-03 — v0.67.6

### Fixed

- **The foxguard push gate no longer refuses a push that changes `gradlew`.** Since 0.67.5 a file foxguard does not read for its name is scanned by its `#!` line, and one with no extension that foxguard could not parse was a skip that refused the push. foxguard 0.14.2 does not parse `for arg do`, which Gradle's stock `gradlew` (`#!/bin/sh`) has, so every wrapper update was refused. Such a file is now printed as `not scanned: warning: skipping gradlew (parse error)` and counted, and does not refuse the push, as a script with an extension that does not parse already is (`entry.sh.j2`); as a base copy it is unscanned, so a finding in the new file blocks as `the base copy could not be scanned`. Only a parse error, and only in a file told by its `#!` line: one that is too large or not UTF-8 refuses, as does any file foxguard reads by its name. At `off` nothing changes: `not scanned: gradlew (script)`, counted in the `foxguard did NOT read N of M` warning. Tests: `tests/foxguard_block_test.sh` (fail without the fix), fixture `tests/fixtures/gradlew_for_arg_do`. Closes https://github.com/nikolareljin/script-helpers/issues/317

## 2026-12-03 — v0.67.5

### Fixed

- **`signing_secrets.sh` reports a wrong password on a .p12 without a MAC every time.** About 1 run in 200 the wrong password decrypted the key bag to valid padding, openssl printed an ASN.1 decode error instead of `bad decrypt`, and the script exited 2 with `openssl cannot read --apple-p12: Warning: MAC is absent!`. A decode error after the missing-MAC warning now reads as a wrong password, and any other failure names the first line that is not a warning. Tests: `tests/signing_secrets_test.sh` (fail without the fix).
- **The foxguard push gate applies the paths of the remote's config.** foxguard reads `scan.ignore_rules[].path` and `scan.baseline` relative to the directory of the config, and the gate wrote the config one level above the scanned tree, so a path-scoped ignore or a baseline never matched and the push was refused for findings the config allows. The base's config is now written into the scanned tree (as `.git`, a path git never tracks), and the baseline it names is read from the same base commit and given as `--baseline`, so a baseline in the pushed files is never used. `scan.rules` is read from the base commit too and given as `--rules`: with the config in the scanned tree, foxguard would read rules from the pushed files, and a push could empty them. `scan.sca_db` and `scan.sca_cache` are read from the base the same way and given as `--sca-db` and `--sca-cache`, so a push cannot empty the advisories; a `scan.sca_db` the base does not have refuses the push with that reason. `scan.rules: .` (or `''`) is the whole base tree, not unset; a number, a boolean or a date, which foxguard reads as a path, refuses the push; a symlink in the base's rules refuses it instead of being dropped, and so does a base config, `scan.baseline`, `scan.rules`, `scan.sca_db` or `scan.sca_cache` that is a symlink or lies under one (git gives the link's target name, not the file foxguard reads); a config or a `scan:` that is not a mapping refuses it too. Without PyYAML, a config the gate cannot read in full (flow style, a quoted key, a value on the next line) refuses the push instead of being read as unset. A file scanned as a copy (noise path, noise name, upper-case extension) is a symlink to the file at its real path, so a path-scoped ignore matches it too. A pushed config still does not apply. Tests: `tests/foxguard_block_test.sh` (fail without the fix), `tests/foxguard_push_compare_test.sh`.
- **The foxguard push gate names a changed path with a tab or newline.** At `security.foxguardBlock off` such a file was left out with no word: it is now printed as `not scanned: <path> (tab or newline in the name)` and counted in the `foxguard did NOT read N of M` warning. At a blocking level the refusal printed the remedy for a missing foxguard: it now prints the path (`foxguard: tab or newline: a\tb.py`) and says `Rename each file named above`; a push that renames such a file is not refused for its old name. Tests: `tests/foxguard_block_test.sh` (fail without the fix).
- **The foxguard push gate scans a script foxguard does not read for its name.** foxguard tells a language by the extension, so `bin/deploy` (`#!/usr/bin/env bash`) and `tool.cgi` (`#!/usr/bin/env python3`) were an unsupported extension, which the gate does not count as a skip: a new finding in such a script passed the push with no message. At a blocking level, a file foxguard does not read for its name is now told by its first line: `sh`, `bash`, `dash` and `ash` are scanned as a copy named `<name>.sh`, `python*` and `pypy*` as `.py`, `ruby` as `.rb`, `node` and `nodejs` as `.js`, `php` as `.php`, each reported under its own name; `env`, its options and its assignments are passed over (`#!/usr/bin/env -S python3 -u`, `-iu NAME`, `-Spython3`, `--split-string=python3`). A file whose first line cannot be read is a skip that refuses the push (at `off`: `not scanned: <path> (cannot read)`), not "no script". A `#!` line whose interpreter cannot be told (none named, `#!/usr/bin/env -i`, or `-S` text with quotes, `\` or `$`) is named as `not scanned` and counted, not refused and not passed silently; a bare `-` is an option of `env` (`#!/usr/bin/env - bash`). One with no extension that it cannot parse (`bin/deploy`) is a skip like any other. One with an extension that does not parse (`entry.sh.j2`, `run.erb`) is a template as often as not: it is printed as `not scanned` and counted, and does not refuse the push (only a parse error, and only in such a script: one that is too large or not UTF-8 refuses, as does any file foxguard reads by its name); as a base copy it is unscanned, so a finding in the new file blocks as `the base copy could not be scanned`. At `off` no copy is scanned: such a script is printed as `not scanned: <path> (script)` and counted, and the push goes on. A script in a language foxguard has no rules for (`zsh`, `perl`) and a file with no `#!` line are not skips, as before. Tests: `tests/foxguard_block_test.sh` (fail without the fix).

## 2026-11-25 — v0.67.4

### Changed

- **foxguard pin 0.14.1 -> 0.14.2.** `CI_DEFAULT_FOXGUARD_VERSION` and its five SHA-256 values in `lib/ci_defaults.sh`, copied from the release's `checksums.txt`; the asset digests and a local download agree. `ci_security.sh` now treats a foxguard older than 0.14.2 on `PATH` as out of date. The test stubs that stand for the pinned version report 0.14.2.

### Fixed

- **The foxguard push gate refuses a push when one of its working files cannot be written.** `sec_foxguard_scan` built the list of skipped files with `{ grep | grep -v > <out>.skipped; } || true`: a failed write left the list empty, and a pushed file foxguard could not parse passed as "nothing skipped". The other lists had the same gap. An empty map of the pushed files scanned nothing, so a new finding passed with no message; a changed file that could not be added to the file list was never scanned; a base lost from the base list was not scanned and not counted as missing. Each of these writes is now checked, and so are the sort of the file list, the real name of a file scanned from its own directory, the `noise path` skip line and the base config. A failure refuses the push and says `Check that <directory> is writable and has free space`, not to install foxguard. A write that fails while a file is scanned (the skip list, the real name, the `noise path` line) refuses as `the foxguard scan failed`, which names both remedies: install the pinned foxguard, and check that the directory is writable and has free space. The skip list is written by the shell, one checked write per file. A rerun of a file from its own directory that writes no report is no longer read as the empty report of the first run. A write that fails without an error is caught too: the base list, the base file maps and the map of the pushed files are counted after the write, and each copy of a file to scan is read back and compared (`sec_foxguard_tree` trusted `sed` to report a failed write). The copy of the base config and the read of a pushed config are checked: under `set -e` a failure there ended the hook with no message. Tests: `tests/foxguard_block_test.sh` (fail without the fix).
- **The foxguard push gate refuses two pushed paths that are one file where it writes its copies.** On a case-insensitive file system (the default on macOS and Windows) `App.py` and `app.py` are one file: the second copy replaced the first in the scanned tree, so the first was never scanned and a new finding in it passed. `sec_foxguard_tree` returns 2 when the name it is about to write is already there, and the push is refused with the name and `Rename one of them, or point TMPDIR at a case-sensitive file system`. On a case-sensitive file system both files are scanned as before. A file where a directory of the next path must be (`A` and `a/x.py`) is the same clash and gets the same refusal; it used to say `the pushed files could not be read` and to check that the directory is writable. Tests: `tests/foxguard_block_test.sh` (fail without the fix).
- **The foxguard push gate scans a file whose extension is not in lower case.** foxguard reads `app.py` and leaves `app.PY` or `x.Js` out as an unsupported extension, which the gate does not count as a skip: a new finding in such a file passed the push with no message, and the file runs all the same (`python app.PY`). `sec_foxguard_scan` now scans it as a copy named with the extension in lower case and reports it under its own name; one it cannot parse is a skip like any other. `.C` and `.H` are scanned as C, so `system(argv[1])` in `Util.C` blocks. One that does not parse as C is C++, which foxguard does not read: it is printed as `not scanned` and counted, and does not refuse the push (a push refused for another file it could not read names it too); as a base copy it is unscanned, so a finding in the new file blocks as `the base copy could not be scanned`. Tests: `tests/foxguard_block_test.sh` (fail without the fix).
- **The foxguard push gate scans a file foxguard tells by its path, in a noise path.** foxguard reads an nginx or Apache config for its path (`nginx/`, `conf.d/`), and drops `nginx/build/site.conf` as noise. The gate scanned such a file again from its own directory, where `site.conf` is an unsupported extension: a new finding in it passed the push with no message. A file in a noise path is now scanned as a copy that keeps its directories, each with `d_` in front (`d_nginx/d_build/site.conf`), never from its own directory: there `nginx/build/apache.conf` was read as an Apache config, and an nginx finding in it passed. The copies made for a noise name and an upper-case extension keep the directories too. The prefix is `d_`, not `_`: `_tests__` became the noise path `__tests__`, and a new finding in `src/_tests__/Loader.PY` passed with no message. Tests: `tests/foxguard_block_test.sh` (fail without the fix).
- **The foxguard push gate scans a file foxguard tells by its name, with a noise name.** foxguard reads `nginx.conf`, `my-nginx.conf`, `Dockerfile.dev` and `haproxy.cfg` for their name, and drops `nginx.min.conf` as noise. The gate scanned such a file as a copy named `<n>.conf`, an unsupported extension, which it does not count as a skip: a new finding in it passed the push with no message, at `off` too. A copy now keeps its name but for the noise part (`nginx._min.conf`, `app._min.js`), and one made for an upper-case extension keeps it too (`Cargo.LOCK` as `Cargo.lock`); `<n>.<extension>` is the name of last resort. foxguard calls only a file type it knows noise, so a file that no copy got read is listed as skipped (`noise path`) and refuses the push, whatever the last copy was left out for. A test pushes every name foxguard 0.14.2 reads (50 extensions, the files told by their name and by their path) as it is, in a noise path, with a noise name and with an upper-case extension, 466 files, and checks that foxguard read each one, at `high` and at `off`. Tests: `tests/foxguard_block_test.sh` (fail without the fix).
- **At `security.foxguardBlock off` the foxguard warning leaves no changed file out without a word.** `sec_foxguard_warn` gave each file to foxguard as it is: one in a noise path (`a/build/x.py`), with a noise name (`app.min.js`) or with an upper-case extension (`app.PY`) was not read, and one foxguard could not parse printed nothing. Each is now printed as `not scanned: <path> (<reason>)` and counted in a warning: `noise path`, `upper-case extension`, `parse error`, or foxguard's own reason (over 1 MB). No copy is scanned at `off`: every file is scanned where it is, under the foxguard config of the working tree, so a rule the config turns off (`disable_rules`) is not reported for any file; a blocking level scans those files. Whether foxguard reads an extension in lower case is asked of an empty file of that name under `TMPDIR` (nothing of the file is copied), so `NOTES.TXT` and `logo.PNG` are not named. A name that starts with a dash is given as `./-x.py`, not read as an option. Why a file was left out is read from foxguard's summary line (`Skipped 1 file: 1 parse error.`), not from a line that carries a file name or a line of code: a file named `Skipped 1 file: 1 unsupported extension..py` that does not parse is named as `not scanned`, and one with a finding on a line that holds `Skipped 1 file: 1 noise path.` is not. The push goes on as before. Tests: `tests/foxguard_block_test.sh` (fail without the fix).
- **The foxguard push gate says why it refuses a path that is not valid UTF-8.** foxguard takes no such argument, so the scan failed and the refusal advised installing foxguard. The names are now checked first (`foxguard_push_compare.py --names <list>`, exit 4): the refusal prints the path with its odd bytes as `\xNN` and says to rename it. A push that renames such a file is not refused: the old name is never given to foxguard. Tests: `tests/foxguard_block_test.sh` and `tests/foxguard_push_compare_test.sh` (both fail without the fix).
- **The foxguard push gate does not send a control character in a file name to the terminal.** A carriage return or an escape sequence in the name of a skipped or flagged file was printed as it is, and drew the name over the `[pre-push] BLOCK` or `WARNING` in front of it. A skip line now shows it as `?`, and a finding as `\xNN` (`a\x0db.py`). The same is done for the C1 controls (U+009B starts an escape sequence on some terminals) and the characters that reorder, hide or break text (U+202E, U+200E, U+200F, U+200B, U+2028, U+2029, U+FEFF and the like): `?` in a skip line, `\x9b` or `\u202e` in a finding. Both sides hide the same ones: a test gives every code point from U+0080 to U+2FFFF to both. The comparison still uses the real name. `foxguard_push_compare.py` prints its lines as UTF-8 whatever the locale: under a Windows Python a file name outside cp1252 failed the print, and the push was refused with `the foxguard reports could not be compared`; its lines end in a line feed there too, not in a carriage return and a line feed. A finding with no rule prints `-` for it, so the hook does not read the reason as the rule. At `off` the lines of foxguard's own report, which carry the file name as it is, and the first lines of a failed scan are shown the same way (`a?b.py`); its progress, which starts with a carriage return, is left out, and a message of its own that follows it on the same line (`Warning: unknown rule id in config`) is still shown. Tests: `tests/foxguard_block_test.sh` and `tests/foxguard_push_compare_test.sh` (both fail without the fix).
- **The foxguard push gate scans a file whose name is pathspec magic.** `sec_foxguard_tree` asked git for each file with `git ls-tree -- <path>`, which reads a name such as `:(top)x.py` or `:!x.py` as pathspec magic, found nothing, and left the file out: it was never scanned, and a new finding in it passed the push with no message. The path is now literal (`git --literal-pathspecs`), and a failing `git ls-tree` refuses the push instead of dropping the file. A changed file under a directory whose name starts with a dash (`-z/app.py`) refused every push with `the pushed files could not be read`, because `dirname` took the path for an option; it is scanned like any other file. Test: `tests/foxguard_block_test.sh` (fails without the fix).
- **The foxguard push gate says why a file whose remote copy it could not scan blocks, and takes an opt-in override.** When the copy on the remote was skipped (a parse error, or over 1 MB), it had no findings to compare with, so every finding in the newly readable file counted as new and the push was refused as `(new)`, with no way through short of turning foxguard off. Those findings still block by default, now as `the base copy could not be scanned (<reason>)`, with the base skip printed and a hint to review the file. `SCRIPT_HELPERS_FOXGUARD_ALLOW_UNSCANNED_BASE=1` on that push turns them into warnings that name the override. It covers only files whose base copy was skipped, and with several bases only files that every base having them skipped (a base without the file does not count against it; a file no base has is new); a new finding in any other file still blocks, and once the readable copy lands the file is compared as usual. `foxguard_push_compare.py` takes `--base-unscanned <list>` and `--base-absent <list>` (the files that base does not have) after the `--base` they belong to and `--allow-unscanned`, and exits 2 on a list it cannot read or one with no `--base` before it, with or without the override. When a base is not scanned at all (its scan failed, its files could not be read or listed, or it is past the 8 bases the gate reads), no file counts as skipped by every base: the hook passes `--base-incomplete`, the finding blocks with `another base was not scanned, so SCRIPT_HELPERS_FOXGUARD_ALLOW_UNSCANNED_BASE=1 does not apply`, and the refusal does not advise the override. A skipped file is listed under its real path: one scanned from its own directory (`src/dist/app.py`) used to be listed as `app.py`, which named the `app.py` at the root instead. A carriage return in a file name no longer splits a skip line in two, and outside Windows `a\b.py` and `a/b.py` are two files, in the skip list and in the comparison; Python under MSYS or Cygwin counts as Windows. The real name of a file scanned from its own directory keeps a carriage return too, so `vendor/x.py<CR>` is not read as a skipped `vendor/x.py`. A parse error in a file with `noise path` in its name is listed once, not also as a noise path. Tests: `tests/foxguard_block_test.sh` and `tests/foxguard_push_compare_test.sh` (both fail without the fix).
- **`setup_traps` prints the exit code of a failed script.** The EXIT handler read `$?` after its own `[[ ]]` guard, so `cleanup` always saw 0 and "Script failed with exit code N" never printed. The handler now passes `$?` to `cleanup` before the guard runs; the script still exits with its own status, also when `trap_stack` chains onto the trap. On INT and TERM the handler now also prints "Script failed with exit code 130" (or 143) after "Script interrupted" (or "Script terminated"). `ci_pimcore_bundle_check.sh` and `ci_wp_plugin_check.sh` had the same pattern in their `cleanup_stack` traps; there the status only fed `return`, which bash ignores in an EXIT trap, so their exit status was never wrong. Covered by `tests/traps_test.sh` (exit 0, 1, 3, `set -e`, a failing subshell, INT, TERM; fails without the fix).

## 2026-11-24 — v0.67.3

### Fixed

- **`tests/claude_hook_destinations_test.sh` no longer fails under CPU load.** Its two latency checks wanted the hook to finish in under 2000 ms, and a busy machine missed that on `main` too. They now count the shell commands the hook and its child scripts run (an xtrace on `BASH_XTRACEFD`): a hit must run the same number against 5,000 names as against 10, and an out-of-scope call must also never reach `private_name_candidate` or `check_private_names.sh`. A per-name loop in `check_private_names.sh` or a name scan before the scope decision fails it (both checked by reverting locally). bash older than 4.1 skips the count.
- **Ctrl-C leaves no temp directory behind.** An interrupt during `fetch_verified_gpg_key` or the Node.js step of `deps` left a 0700 directory in `TMPDIR`: the INT/TERM helper in `lib/fetch.sh` kept one path in a global, so `fetch_to_file` inside it replaced the outer registration. The new `lib/trap_stack.sh` (`trap_stack_push <path>`, `trap_stack_pop [--keep]`) keeps a stack: every registered path is removed on `EXIT`, `HUP`, `INT` and `TERM`, newest first, then the caller's own trap runs, or the shell exits 129, 130 or 143. The caller's traps are put back after the last pop, an ignored signal stays ignored, and a subshell never removes its parent's paths. Registered now: `fetch_to_file` (the partial file), `fetch_verified_gpg_key`, the `deps` Node.js directory, `gitleaks_install`, `foxguard_install`, `ollama_install`, the three `docker_install` directories, `docs_site_check`, the chunk directory of `screencap_record`, the keystore `android_sign` decodes, `resolve_wp_tag` in `scripts/ci_wp_phpunit.sh`, and the stage and probe directories of `scripts/setup-hooks.sh`. `scripts/build_brew_tarball.sh` and `scripts/build_rpm_artifacts.sh` get an `EXIT` trap. PowerShell: the chunk directory of `screencap_record` is removed in a `finally`. The mount point of the macOS Docker Desktop download is registered with `trap_stack_push --run`: it is detached (`hdiutil detach`, then `-force`) before it is removed, and a directory still mounted is never removed. A path is removed once: the `EXIT` trap after a signal, or a signal during the removal itself, does not run it again. `--run` takes only a shell function defined at the push (exit 2 otherwise); in a trap it runs in a subshell, so one that calls `exit` does not skip the older paths. bash 3.2, in a subshell: a trap the subshell set itself before the first push is not chained (see `docs/modules/trap_stack.md`). Tests: `tests/trap_stack_test.sh` sends INT, TERM and HUP to a script that registers two directories, one inside the other, and to `fetch_verified_gpg_key`, `_deps_install_node_linux` and `gitleaks_install` mid-download, and a `--run` path on INT and pop; `tests/docker_install_test.sh` checks detach before removal on a failed install and on TERM, and that the mount dir is kept when detach fails; `tests/setup_claude_hook_test.sh` checks the no-`lib/` fallback of `setup-hooks.sh`; `ps/tests/screencap_test.ps1` (both fail without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/296.
- **`ci_wp_plugin_check.sh` and `ci_pimcore_bundle_check.sh` no longer hand `sh -lc` to containers.** Their nine `docker_compose run|exec ... sh -lc` calls now use `sh -c`; a login shell sources `/etc/profile`, which can replace the image `PATH`. `tests/ci_docker_shell_test.sh` matched only `bash -lc` and only `docker run`/`DOCKER` lines, so it missed them; it now matches `bash` or `sh` as a whole word (bare, quoted or `/bin/sh`, not `zsh`) and also reads `docker_compose`, `docker compose` and `docker exec` lines. It catches a login shell in any flag form (`-l -c`, `--login -c`, `-cl`, `-lic`, `-o pipefail -lc`), not only `-lc`, follows a multi-line array literal opened on a docker line until the `)` that balances it, and reads `docker container run|exec`; `sh -c 'ls -l'` is not a hit. The scanner is checked against 38 labelled samples. Measured on `wordpress:cli`, `pimcore/pimcore:php8.2-latest` and `php8.3-latest`: `PATH` and the location of `wp`, `composer` and `php` are the same under `-c` and `-lc`. Test: `tests/ci_docker_shell_test.sh` (fails without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/87.
- **`preflight.sh` detects a shell repository.** A root `Makefile` (or `makefile`, `GNUmakefile`) with a `test` target and no other stack anywhere is the new `make` stack, and runs `make -C <root> test`. Before, `preflight --quick` exited 3 ("no stack detected") in such a repo, script-helpers included, so the pre-push hook ran none of its own tests through preflight. A repository with any other stack, at the root or nested, is checked as before. `--stack make` and `make .` in `.preflight` work too, beside another stack (`--stack make --stack node` runs both). `--list` and `-List` now print what `--stack`/`-Stack` selects rather than every detected project. `ps/scripts/preflight.ps1` does the same (`-Stack make`); `-Stack make,node` no longer drops `node`. An assignment such as `test ::= x` is not a test target. Tests: `tests/preflight_make_test.sh` and `ps/tests/preflight_test.ps1` (both fail without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/84.
- **`make test` runs every test file and lists the failures.** It stopped at the first failing file, so every file sorted after it never ran. It now runs all of them, prints `FAILED: <n> of <m> test file(s):` with each failed file, and exits 1; a clean run prints `All <m> test file(s) passed.`. `tests/screencap_test.sh` takes a real screenshot only with `SCREENCAP_TEST_REAL=1`: it ran one whenever a device was attached and failed there, so a developer with a phone plugged in got a red suite. Tests: `tests/make_test_all_test.sh` and `tests/screencap_device_test.sh` (both fail without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/83.
- **ShellCheck findings fail CI.** `ci.yml` ran `xargs shellcheck || true` over `*.sh` only, so a finding never failed a run and `scripts/git-hooks/*`, `bin/*` and `templates/dev-cli/dev` were never checked. CI now runs `make lint-shell` (`scripts/lint_shell.sh`): every tracked `*.sh` file plus every tracked file with a `sh` or `bash` shebang, failing at severity `warning` (`SHELLCHECK_SEVERITY` overrides; an unknown value exits 2). Files with a `dash` or `ksh` shebang are checked too. The 20 existing warnings in `tests/` are fixed: `cd || exit 1` in six tests, `find` instead of `ls | grep` in `dev_service_verbs_test.sh`, an unused local in `lint_docs_test.sh`, and a scoped `SC2034`/`SC2154` disable where a variable is set or read by name. `lint-and-examples` and `powershell` in `ci.yml` and `macos` in `ci-macos.yml` now set `timeout-minutes` (40, 15, 120). Test: `tests/lint_shell_test.sh` (fails without the fix; skips its behaviour checks where shellcheck is absent, as on the bash 3.2 image and macOS).

## 2026-11-21 — v0.67.2

### Fixed

- **`install_dependencies_ai_runner` no longer pipes a remote script to a root shell.** `lib/deps.sh` ran `curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -`. Node.js `CI_DEFAULT_NODE_APT_MAJOR` (24) now comes from the distribution's `nodejs` when apt offers that major, else from NodeSource's apt repository: the key is fetched to a temp file and used only when it holds exactly one primary key with the fingerprint `CI_DEFAULT_NODESOURCE_APT_FPR` (checked in a throwaway `GNUPGHOME`), then written to `/etc/apt/keyrings/nodesource.gpg` with a `signed-by=` source list. A failed `apt-get update` puts those two files back as they were, including ones an earlier NodeSource setup left. `scripts/install_ollama_model.sh -D` warns and goes on when a dependency fails, instead of exiting under `set -e`. A key that does not match returns 1, prints how to install by hand and writes nothing. macOS installs and links `node@24`. A missing `node` no longer prints a bash `integer expression expected` error. The key rule is the new `fetch_verified_gpg_key` in `lib/fetch.sh`, which `docker_install` now calls too. `scripts/ci_wp_phpunit.sh` reads the upstream WordPress version through `fetch_to_file` and parses the file, not a pipe; `check_sensitive.sh --refresh-public-ip` passes `--proto =https --proto-redir =https --retry 3 --retry-delay 2`. Docs: `docs/modules/ci_defaults.md` lists the gitleaks SHA-256 pins and `CI_DEFAULT_BASH32_*`. Tests: `tests/deps_node_test.sh`, `tests/check_sensitive_public_ip_test.sh` `tests/install_ollama_model_deps_test.sh` and the lookup cases in `tests/ci_wp_phpunit_test.sh` (all fail without the fix); `tests/machine/node_key_check.sh` checks the pin against the key NodeSource serves. Closes https://github.com/nikolareljin/script-helpers/issues/293.

## 2026-11-20 — v0.67.1

### Changed

- **Windows CI runs its long Git Bash steps as parallel jobs.** `windows-security-hooks` (37-39 min of a 40 min limit) and `windows-ollama-endpoint` (up to 36 min) ran every step in sequence. Each long step now has a job of its own (`windows-scan-output`, `windows-hooks-chain`, `windows-security-gate`, `windows-hook-destinations`, `windows-hook-destinations-native`); every step that ran before still runs, unchanged.
- **`lib/ollama_endpoint.sh` trims settings and reads the models file without starting `sed`, `tr` or `tail`.** Under Git Bash each process costs tens of milliseconds and these ran once per setting or name. The results are the same; `tests/ollama_endpoint_trim_test.sh` compares them with the old commands.

### Fixed

- **Release downloads retry transient errors, and a failed one says why.** `gitleaks_install`, `foxguard_install`, `ollama_install`, the Docker key and Docker Desktop downloads, `download_file` and `dialog_download_file` tried once, so one network error failed the install (`install-publication-hooks.sh --ci` on a fresh runner). They now go through the new `lib/fetch.sh` (`fetch_to_file`): `curl --retry 3 --retry-delay 2`, plus `--retry-all-errors` on curl 7.71 or newer; `wget --tries=3 --waitretry=2`. A failure deletes the partial file and prints the host, the tool, its exit code and a reason, for example `gitleaks: download failed from github.com: curl exit 7 (could not connect)`. The checksum still runs on the file that arrives. PowerShell: `ps/lib/fetch.ps1`, 3 attempts, used by `ollama_install.ps1`, `docker_install.ps1`, `download_file` and `dialog_download_file`. wget also retries 429 and 5xx (`--retry-on-http-error`, wget 1.19.1 or newer) and runs under `timeout FETCH_MAX_TIME` when `timeout` is there; PowerShell does not retry a 4xx other than 408 and 429. Redirects keep to the URL's scheme (`curl --proto =https --proto-redir =https`; for `wget`, which applies `--https-only` only in recursive mode, `fetch_wget_follow` follows each redirect itself, to https only, at most 5), also in `download_file` and `dialog_download_file`. INT or TERM during `fetch_to_file` deletes the partial file and then runs the caller's trap. `FETCH_MAX_TIME` that is not a positive whole number means 300. The macOS and Windows Docker Desktop downloads no longer leave their temp directory behind. URLs with user info are never printed, and a query prints as `?(not shown)` with the fragment left out, so a signed URL's token stays out of logs; bash and PowerShell name the same host, with `(unknown host)` for an authority with a backslash such as `https://evil.example\@good.example/`. Tests: `tests/fetch_test.sh` and `ps/tests/fetch_test.ps1`, with shared URL cases in `tests/fixtures/fetch_url_cases.txt` (both fail without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/291.

## 2026-11-18 — v0.67.0

### Changed

- **A gitleaks or foxguard on `PATH` runs only at the pinned version or newer.** Any gitleaks on `PATH` was run, also one far older than `CI_DEFAULT_GITLEAKS_VERSION`, so an old distribution package scanned with an older rule set and the push reported clean. A foxguard on `PATH` was used only at exactly `CI_DEFAULT_FOXGUARD_VERSION`, so a newer one was passed over. One rule for both now (`lib/scanner.sh`, with `version_at_least` and `version_same_series` in `lib/version.sh`):
  - Equal or newer in the same series: used. Newer in a breaking series (another major; another minor of a `0.x` pin, such as foxguard 0.15.x for 0.14.1): used, with a `WARNING` naming the found version, the pin and the install command.
  - Older, or a version that is not `[v]X.Y.Z` (prerelease, dev build, no output): not used. The pinned release is installed into `~/.cache/script-helpers/` (SHA-256 checked; the copy on `PATH` is not touched) with a message naming the found version and the minimum, and that one runs. Not in CI, nor with `SCRIPT_HELPERS_NO_AUTO_INSTALL=1` (`PREFLIGHT_NO_INSTALL=1` for preflight); when the install is off or fails, the result is the one for a missing scanner: refused, naming the binary passed over.
  - `gitleaks_bin` prefers the cached pinned binary to a newer-major gitleaks on `PATH`, so installing the pinned release ends the warning. New: `gitleaks_missing_reason`, `gitleaks_version_warning`, `gitleaks_resolve`, `foxguard_version_warning`, `foxguard_resolve`, `ci_security.sh --check-gitleaks` (used by `preflight.ps1` instead of `Get-Command gitleaks`).
  - `preflight.sh` and `preflight.ps1` run `ci_security.sh` with installs off: preflight installs what it may before the scan, and a scanner it reports as `SKIP` is not downloaded and run after all.
  - `preflight.ps1` installs a missing or older scanner as `preflight.sh` does (`PREFLIGHT_NO_INSTALL=1` turns it off); it only reported a `SKIP` before. `ci_security.sh --check-gitleaks` and `--check-foxguard` print the reason on stderr when they exit 3.
  - `check_sensitive.sh` reads the lookup from `lib/gitleaks.sh`; a copy with no `lib/` beside it has no pin and refuses instead of running whatever gitleaks is on `PATH`.
  - `GITLEAKS_BIN` and `FOXGUARD_CMD` stay explicit overrides, run as given at any version; `docs/security-gates.md` ("Which scanner runs") says so.

  Tests: `tests/scanner_min_version_test.sh`, the `PATH` cases in `tests/scanner_pin_test.sh` and case 8 of `ps/tests/preflight_test.ps1` (all fail without the change). Closes https://github.com/nikolareljin/script-helpers/issues/287.

### Fixed

- **foxguard parses `templates/packaging/brew/app.rb`, so a change to it can be pushed.** foxguard 0.14.1 skipped it with "(parse error)" and the pre-push hook refuses a changed file it skips. Lines that are not Ruby until filled in (`class @BREW_FORMULA_CLASS@ < Formula`, the closing `end`, the dependency, install and test lines) now start with the comment marker `#@ `, which `render_brew_formula.sh` and `packaging_init.sh` (for `.rb` templates only) remove before substitution. The rendered formula is byte-identical for the same inputs. Tests: `tests/foxguard_parse_test.sh` now scans every tracked file on its own, templates and hidden paths included, and fails on any skip but an unsupported extension (fails without the fix), and runs the pinned foxguard (`foxguard_bin`), so CI runs it under `FOXGUARD_REQUIRE=1` instead of skipping; `tests/brew_packaging_test.sh` checks both renderers give the same formula. Closes https://github.com/nikolareljin/script-helpers/issues/282.
- **Only the pinned foxguard runs, and from the cache only the pinned gitleaks.** The pre-push hook (`sec_foxguard_cmd` in `scripts/security_hooks.sh`) took the first `~/.cache/script-helpers/foxguard/*/foxguard`, so with `0.14.0/` and `0.14.1/` cached it scanned with 0.14.0 while the pin was 0.14.1, and refused pushes over shell files only 0.14.0 skips. `check_sensitive.sh` took the first cached gitleaks the same way. Now:
  - `foxguard_bin` (`lib/foxguard.sh`) returns the cached binary of `CI_DEFAULT_FOXGUARD_VERSION` only when its SHA-256 is the pinned one, else a `foxguard` on `PATH` only when `foxguard --version` reports the pinned version. The hook, `ci_security.sh`, `foxguard_report.sh`, `preflight.sh` and `setup-hooks.sh --status` all use it. `FOXGUARD_CMD` is still run as given.
  - Another cached version, a cached binary with another SHA-256 and another version on `PATH` count as missing: the pinned release is installed where installs are allowed, otherwise the push is refused at every level but `off`, naming the binary passed over (`foxguard_missing_reason`) and `setup-hooks.sh --install-foxguard`. `ci_security.sh` ran another version with a warning; it now skips the scan and names it.
  - `check_sensitive.sh` reads a cached gitleaks only from the `CI_DEFAULT_GITLEAKS_VERSION` directory. `GITLEAKS_BIN` and a gitleaks on `PATH` are used as before.

  Test: `tests/scanner_pin_test.sh` (fails without the fix). Closes https://github.com/nikolareljin/script-helpers/issues/281.
- **Installed hooks carry `foxguard_push_compare.py`.** `stage_common` in `scripts/setup-hooks.sh` left it out of every hook copy (per repository, `--global`, `--claude`, `--agent`), so with foxguard blocking (any level but `off`) the copied pre-push refused every push, clean or not, with "foxguard_push_compare.py is missing". `scripts/global-hooks/dispatch.sh` also skipped hygiene, lint and tests without a word when `push_checks.sh` was missing from the copy; it now refuses the push. Test: `tests/setup_hooks_bundle_test.sh` (fails without the fix) checks every script a copied hook names is in the copy. Closes https://github.com/nikolareljin/script-helpers/issues/285.

## 2026-11-17 — v0.66.0

### Changed

- **The pre-push hook now blocks a push that adds a HIGH or CRITICAL foxguard finding.** Before, every foxguard finding was a warning. The level is `git config security.foxguardBlock` or `SCRIPT_HELPERS_FOXGUARD_BLOCK` (`off`, `critical`, `high`, `medium`, `low`; default `high`; with both set the stricter applies). Only findings the push introduces block: one already at the remote's base, also when it moved lines, or below the level, is a warning. At any level but `off` a missing foxguard, a failed scan or a changed file it skips refuses the push; a value that is not a level refuses every push. The foxguard config is read from the base the remote already has, not from the pushed commits, so a push cannot disable its own check; a changed config gets a warning. An inline `foxguard: ignore` comment in the pushed code does not hide a new finding either, nor does a hidden path or one foxguard treats as noise (`vendor/`, `node_modules/`, `build/`, a minified `app.min.js`): each changed file is scanned on its own. A changed file foxguard skips is named with its cause and a fix, not advice to install foxguard. To keep the old behaviour: `git config security.foxguardBlock off`. `setup-hooks.sh --status` shows the level (`foxguard_block=` with `--porcelain`). Tests: `tests/foxguard_block_test.sh` (fails without the change; its finding cases skip when foxguard is not installed, `FOXGUARD_REQUIRE=1` makes that a failure).

## 2026-11-16 — v0.65.4

### Fixed

- **foxguard 0.14.1 parses every shell file again.** It skipped 20 files with "(parse error)", `scripts/setup-hooks.sh` among them, and a diff gate refuses a changed file it cannot parse, so vendoring them failed. Rewrites that bash reads the same way: `10#$v` as `10#${v}`; `${s%%\]*}` as `${s%%']'*}`; `${v:+ (x $y)}` in double quotes as `${v:+" (x $y)"}`; case patterns with several double-quoted parts (`*"a"*"b"*`) single-quoted or as `[[ == ]]`; `[d]:'${HOME}/'*` as `[d]:\$\{HOME\}/*`; `~0$(umask)` as `~8#${um}`; a here-document in an `if` with `then` on its own line; `<<<` before other redirections. Tests: `tests/foxguard_parse_test.sh` (fails without the fix; skips when foxguard is not installed, `FOXGUARD_REQUIRE=1` makes that a failure), the `${HOME}/` cases in `tests/setup_claude_hook_test.sh` and the umask 077 case in `tests/file_test.sh`. Closes https://github.com/nikolareljin/script-helpers/issues/276.
- **Arguments that reach `curl`, `eval`, `rm` or `mv` are checked first.**
  - `download_file` returns 2 for an empty URL or one that starts with `-`; curl and wget read `--config=...` as an option. An output name that starts with `-` is written as `./-name`.
  - `ollama_endpoint_models` and `ollama_endpoint_pull` return 1 for such a URL (`-K<dir>` made curl read a config file); `ollama_endpoint_models` also returns 1 for a timeout that is not a whole number.
  - `_svc_timeout` reads the variable by name (`${!name}`) and returns 2 for a name that is not a variable name; it used `eval`, so `X:-$(cmd)}` ran `cmd`. `_svc_fingerprint` reads `/proc/<pid>` only for a whole-number pid.
  - `setup-hooks.sh` refuses an empty or `/` install directory before `rm -rf "$dir/..."`, and a state key that is not a plain file name. `lib/ollama.sh` refuses an empty models directory, models JSON or export path. `ollama_update_env` and `ollama_prepare_model_menu_cache` write a file named `-x` as `./-x`; `touch` and `mktemp` read it as an option before.

  Tests: the `-` URL cases in `tests/file_test.sh` and `tests/ollama_endpoint_test.sh`, the timeout-name and fingerprint cases in `tests/service_test.sh`, the `-name` and empty export path cases in `tests/ollama_test.sh`, and `tests/setup_hooks_args_test.sh`; each fails without the fix. `docs/security-gates.md` describes the check-then-`printf -v` convention these use.

## 2026-11-15 — v0.65.3

### Fixed

- **`check_sensitive.sh --push-refs --remote` no longer re-checks commits the remote already has when a branch moves.** An update push checked every commit in `old..new`, so moving a `production` branch to a new release re-checked history already on `main`, and one old finding there blocked the move for good. It now excludes the commits held by `refs/remotes/<remote>/`, for new branches and updates, only when the push URLs equal the fetch URL (after `insteadOf`/`pushInsteadOf`) and only that remote's fetch refspecs write into that namespace. Otherwise, or without a named remote, it checks a new branch whole and an update as `old..new`. Test: the update-push cases in `tests/security_gate_test.sh`; the first fails without the fix.
- **`check_scan_output.py --push-refs` and the pre-push hooks (`security_hooks.sh`) use the same rules.** Both excluded `--remotes=<remote>`, a prefix that also matched another remote's refs (`origin/x`, or one fetching into `refs/remotes/*`), and trusted them whatever the push URL, so a commit only on that other remote, or never sent to the push URL, was waved through. `scripts/remote_excludes.sh` is now the one definition all three gates use. Tests: `test_destination_exclusion_uses_only_trusted_tracking_refs` in `tests/scan_output_test.py` and the `sec_push_head_line` cases in `tests/security_gate_test.sh`; each fails without the fix.

## 2026-11-15 — v0.65.2

### Fixed

- **`check_publication.sh` passes Flutter release bundles (AAB) and Tauri AppImages again.** Five member checks failed on real bundles:
  - A home path in Inkscape metadata of a bundled SVG blocked. GTK's theme SVGs carry `inkscape:export-filename="/home/<artist>/..."`, so every AppImage that bundles `libgtk-3.so.0` was refused, also in the shortened form left in its compressed payload. A home path after `export-filename="`, `docbase="` or `absref="` no longer blocks in a built binary; any other attribute still does.
  - gitleaks `generic-api-key` matched across two printable runs of a binary (`RawKeyEventDataIos.==` and the next Dart symbol in `libapp.so.sym`). In `--binary` mode such a match no longer blocks; other rules, and a match in one run, still do.
  - Flutter's gzip-compressed `NOTICES.Z` was checked as plain text with every pattern, and the third-party addresses in it blocked. A compressed member is named without its `.gz`/`.Z`/`.bz2`/`.xz`/`.zst` suffix, so it gets the license-text profile (deb `changelog.Debian.gz` too).
  - On Python 3.14 the decoded zstd blocks of an AppImage's squashfs payload got the full text profile, so library license text blocked. They get the secrets-only profile, as the undecoded payload does.
  - An APK/AAB under 64 MiB whose members total more (a Flutter AAB with debug symbols) exited 2 unchecked. Its members are streamed one at a time, as for a larger package.

  Tests: `test_svg_authoring_home_path_in_an_executable_passes`, `test_compressed_license_in_a_package_skips_personal_data_patterns_only` and `test_package_whose_members_expand_past_the_limit_is_streamed`, `test_decoded_appimage_payload_gets_the_secrets_only_profile` (Python 3.14) in `tests/scan_output_test.py`, and the symbol-name case in `tests/machine/publication_check.sh` (real gitleaks). Each fails without the fix.

## 2026-11-15 — v0.65.1

### Fixed

- **Release notes cut from the changelog, and the ci-helpers vendor sync, no longer refuse it.** The 0.64.2 entry quoted an email-shaped example, which `check_sensitive.sh` blocks in release notes. It is reworded, and `make lint-docs` now runs `check_sensitive.sh --file CHANGELOG.md` so the next one fails in CI.

- **`check_sensitive.sh` no longer counts a CI runner's home as this machine's home directory in text.** On a GitHub runner `HOME` is `/home/runner`, so release notes naming `/home/runner` were refused by `check_publication.sh` and the 0.65.0 release step failed. The runner homes the binary check already skipped (`runner`, `runneradmin`, `github` under `/home`, `/Users` or `C:\Users`, and `/root`) are now skipped for every input; a personal home still blocks. Test: `test_ci_runner_home_in_text_is_not_a_machine_identifier` in `tests/scan_output_test.py`.

## 2026-11-14 — v0.65.0

### Upgrade notes

- **Behavior change: built binaries get a secrets-only check in `check_publication.sh`, and deb and rpm packages are decoded.** Files are sorted by magic bytes and validated headers: ELF, Mach-O, PE, AppImage, deb/ar, rpm, APK/AAB/JAR, dmg, and `<name>.split-NNN` parts; a decodable container is always decoded first. In a built binary, and in binary data inside a package, credentials (gitleaks), personal terms, machine identifiers and a local home path such as `/home/<name>/` still block; email, phone, SSN and card patterns and a CI runner's home path (`/home/runner`, `/Users/runner`) no longer do. Text members of a package keep every check, except license and documentation text (members named exactly `LICENSE`, `COPYING`, `NOTICE`, `COPYRIGHT`, `ThirdPartyNotices` and similar, or document formats under `usr/share/doc/` and `usr/share/licenses/`), where only email, phone, SSN and card patterns are skipped, and a deb `control` file's maintainer fields. A loose `LICENSE` file keeps every check. Before, every Flutter APK/AAB was refused for strings in `libflutter.so`, every Tauri AppImage exited 3 on Python older than 3.14 ("no zstd decoder"), Rust binaries were refused for the runner's `.cargo/registry` paths, and deb and rpm passed without their members being read. Undecodable data inside a built binary (squashfs, dmg, split parts, zstd without Python 3.14, 7z) gets a raw-bytes secrets check from the checker itself, in hooks and CI too, instead of exit 3; other undecodable data still exits 3, and a small `.zst` file without a decoder now exits 3 instead of passing unread. Each downgrade is named on stderr (`NOTICE: security policy:`), never with a value. New: `check_sensitive.sh --binary`, `check_scan_output.sh --classify` and `--strings`. Tests: `BinaryPolicyTests` in `tests/scan_output_test.py`.

### Fixed

- **`check_sensitive.sh --file` gives gitleaks the printable runs of a binary file too.** gitleaks skips a file it reads as binary, so a private key appended to an unrecognised binary passed. Test: new case in `tests/machine/publication_check.sh` (real gitleaks; fails without the fix).

## 2026-11-14 — v0.64.2

### Fixed

- **`check_scan_output.py` reads gzip files under the large-file limit instead of crashing.** `gzip.GzipFile` took the in-memory buffer as a filename and raised `TypeError`, so `check_publication.sh` refused every small `.tar.gz` or `.gz` (release tarballs included) whatever it held. bz2 and xz were not affected. Test: `test_small_compressed_files_are_read` in `tests/scan_output_test.py`.
- **A tarball inside a tarball is read instead of refused.** Every decompression and archive layer counts toward the nesting limit, so a `.tar.gz` inside a `.tar.gz` put its members at depth 4, past the limit of 3, and exited 2. The limit is 4; one level deeper still exits 2. Tests: `CompressedInputTests` in `tests/scan_output_test.py` (clean, planted token and address, nested, too deep, truncated and corrupt `.gz`/`.tar.gz`/`.tar.bz2`/`.tar.xz`).
- **`check_sensitive.sh` refuses binary noise as an email address less often.** 60 MB of random bytes held about one short email-shaped match (a 1-3 character name and short domain labels), so large binaries and compressed members were refused. A match with a local part of at most 3 characters and domain labels of at most 3 is skipped when every occurrence on its line has non-text bytes on both sides, ignoring one boundary byte at each end (a length prefix). Each skip is named on stderr. Longer addresses, and short ones beside text, are still refused. About 1 in 4 runs of 60 MB random data still hits (before: about 2 hits per run). Tests: `BinaryNoiseEmailTests` in `tests/scan_output_test.py`.
- **`check_sensitive.sh --file` and `--stdin` read text after a NUL byte on macOS.** NULs were stripped after awk labelled each line, and the macOS awk ends a record at a NUL, so the rest of that line (an address in a binary's string table, for one) was never checked. NULs are now stripped first. Tests: `test_text_after_a_nul_is_read`, and the NUL-separated case of `test_addresses_in_text_are_still_found`, which failed on the macOS leg, in `tests/scan_output_test.py`.

## 2026-11-13 — v0.64.1

### Upgrade notes

- **`refresh_private_names.sh` without `--out` writes `PRIVATE_NAMES_FILE` when that is set**, the file `check_private_names.sh` reads, instead of `~/.config/script-helpers/private-names.tsv`. Its loss guard and `--check` compare against that file too. Re-stage the global hooks (`scripts/setup-hooks.sh --global`) so the pre-push refresh uses this version.

### Fixed

- **The pre-push hook's background refresh writes the list it checked.** It read the age of `PRIVATE_NAMES_FILE`, then ran `refresh_private_names.sh` without `--out`, which wrote the default `~/.config/script-helpers/private-names.tsv`. A custom list was never refreshed, so it was found stale on every push, and the default list was overwritten instead. The hook now passes `--out`, and `refresh_private_names.sh` defaults `--out` to `PRIVATE_NAMES_FILE` when that is set. The hook does not refresh, and says so, when the list or the per-owner cache directory is not an absolute path (`PRIVATE_NAMES_FILE`, `PRIVATE_NAMES_CACHE_DIR`, a relative `XDG_CONFIG_HOME` or `HOME` behind their defaults, or `TMPDIR`): hooks run at the top of the working tree, so the list, its log and lock, the caches or the temporary files would land in the repository being pushed. Drive-letter and UNC paths count as absolute on Windows only. Tests: new cases in `tests/private_names_autorefresh_test.sh` and `tests/refresh_private_names_test.sh` (both fail against 0.64.0).

- **A push from 0.63.0 or 0.64.0 is no longer refused by its own tree check.** A test method in `tests/scan_output_test.py` began with a private repository name; it is renamed.

## 2026-11-13 — v0.64.0

### Upgrade notes

- **Large executables are checked, and an incomplete check exits 3 locally.** `check_scan_output.py` used to refuse ELF, Mach-O and PE files above 64 MiB; it now scans them, and one that cannot be fully checked exits 3 with a warning on a workstation. In CI (`GITHUB_ACTIONS=true`) or with `--non-blocking` it exits 0 with a `::warning` annotation. Callers that treated any nonzero exit as a found result should handle 3.
- **`install_docker` refuses a Docker repository key that does not match the pinned fingerprint.** The apt and dnf/yum keys are checked before use. A failure here means Docker rotated its key: verify the new fingerprint from Docker's documentation and update `SHLIB_DOCKER_APT_FPR` or `SHLIB_DOCKER_RPM_FPR` in `lib/docker_install.sh`.
- **The production pin step in `auto-tag-release.yml` pushes with an explicit token header.** Checkouts keep no token (`persist-credentials: false`); the `pin_production.sh` step sets `http.https://github.com/.extraheader` from `github.token` in its own env.

### Changed

- **Workflows check out without a stored token, and `scripts/check_workflow_actions.sh` keeps it that way.** Every `actions/checkout` sets `persist-credentials: false`; the one step that pushes (`scripts/pin_production.sh` in `auto-tag-release.yml`) gets `github.token` in its own env as an auth header. The gate refuses a `uses:` outside `actions/*` or `github/*` at a 40-hex SHA and `nikolareljin/ci-helpers/...@production`, a checkout without `persist-credentials: false`, `secrets: inherit`, and a flow-style `{uses: ...}` step it cannot read. It runs as `make lint-workflows` in CI on Linux and macOS. Test: `tests/workflow_actions_test.sh` (fails against 0.63.0: seven checkouts kept the token).

### Fixed

- **`install_docker` checks Docker's repository signing key against a pinned fingerprint.** The apt key was piped from curl into `gpg --dearmor` and the dnf/yum repo fetched its key by URL, both unchecked. The key is now downloaded to a temp file and used only when it holds exactly one primary key with Docker's published fingerprint (`9DC8...CD88` deb, `060A...9F35` rpm); dnf/yum `rpm --import` the verified file and `docker-ce.repo` points `gpgkey` at it. A wrong key, an appended second key, an empty response or a curl failure returns 1 and leaves no keyring, key file or repository. Test: `tests/docker_install_keys_test.sh` (fails against main).

- **`check_scan_output.py` checks executables above 64 MiB instead of refusing them.** ELF, Mach-O and PE files are read in 8 MiB chunks with a 64 KiB carry-over, so a result line split across a chunk boundary is still found. Embedded gzip, bzip2, xz, zip and tar data, and zstd on Python 3.14+ (`compression.zstd`; older Pythons report a zstd frame as incomplete), is decoded in-process within bounds and scanned; signature bytes that do not decode (Go binaries carry them) are ignored. A file above 64 MiB that cannot be fully checked exits 3 with a warning locally, and exits 0 with a `::warning` annotation when `GITHUB_ACTIONS=true` or `--non-blocking`; `check_publication.sh` passes both through. Results still exit 1 everywhere: the whole file is scanned as text even when part of it could not be decoded, and the hooks in `security_hooks.sh` show the incomplete-check lines outside the private report. `CHECK_SCAN_OUTPUT_MAX_MIB` or `--max-mib` (1..2048, default 2048) caps the size. Tests: `LargeFileTests` in `tests/scan_output_test.py`.

## 2026-11-09 — v0.63.0

### Upgrade notes

- **`ci_wp_phpunit.sh` refuses a WordPress tag that `config/wordpress_develop_pins.tsv` does not list.** `latest` (the default) and a minor such as `7.1` resolve to the newest pinned tag, not upstream's newest, so they keep working; a minor with no pinned tag exits 2. An explicit X.Y.Z that is not pinned exits 2: add the line (`git ls-remote --tags https://github.com/WordPress/wordpress-develop refs/tags/X.Y.Z`), pass `--wp-commit <sha>`, or pass `--allow-unpinned-wp true` to accept it unchecked.
- **The commit and push gates read no committed `.gitleaksignore`.** `check_sensitive.sh` takes accepted gitleaks findings from `.git/gitleaksignore` of the clone only (`docs/usage.md`, "Secret scanning"); a fingerprint in a committed `.gitleaksignore` does not excuse a finding there. This repository's own `.gitleaksignore` is removed and ignored by `.gitignore`. `./dev preflight` and `ci_security.sh` still apply a committed one.

### Changed

- **`ci_wp_phpunit.sh` checks the commit of the WordPress release it provisions.** The test library and core came from a tag archive fetched with nothing to compare it against. The tag is now a shallow `git clone`, and its commit must match `config/wordpress_develop_pins.tsv` (6.6.0 to 7.1.4). `latest` and a minor like `7.1` are the newest matching tag in that file, not upstream's, so a release that is not yet pinned does not stop the default; a minor with no pinned tag exits 2. An explicit X.Y.Z the file does not list exits 2 unless `--wp-commit <sha>` gives the commit or `--allow-unpinned-wp true` accepts it unchecked, and a commit that differs from the pin exits 1 with nothing provisioned. `--wp-pins <path>` names another file. Tests: new cases in `tests/ci_wp_phpunit_test.sh`, with a stubbed git.

- **No committed `.gitleaksignore`.** The repository's own gate never read it, and a committed acceptance list is a way for a commit to excuse its own key; the file is now ignored by `.gitignore` and accepted findings live in `.git/gitleaksignore`. The two tree entries it carried are resolved in the files themselves: `tests/security_gate_test.sh` assembles its sample credentials from short pieces at run time, and a default in `ci_pimcore_bundle_check.sh` carries a comment so the line after it is not read as its value. `docs/usage.md` ("Secret scanning") says where acceptances go.

- Check archive member names, directories and link targets for credentials and PII. Refuse oversized member lists and JSON beyond the parser nesting limit.

- Refuse PII filenames and archive members even when an email address has a document suffix.

- Keep security diagnostics local and refuse scanner output before commit, push, or publication.

- Check filenames, branch names and annotated tag names for sensitive data. Empty files are checked, and CI hides branch text that cannot pass the publication checks.

### Fixed

- **`check_private_names.sh --only-public` looks the repository up as `namespace/name`.** The list holds several accounts, and it matched the name alone, first row wins: with `alpha/foo` private and `testns/foo` public, a push to `testns/foo` read as private and the check was switched off there. The namespace comes from the remote or `--for-repo` (`owner/name`, a URL); a bare `--for-repo name` skips the check only when every repository of that name is private, and a namespace/name the list does not hold is checked. Tests: new cases in `tests/private_names_test.sh` (4 fail against 0.62.0).

- **Every local `rm` in `scripts/` and `lib/` takes its paths after `--`.** Seven calls in EXIT and signal traps, and one in `refresh_private_names.sh`, were missed by 0.61.2. Test: `tests/rm_dashdash_test.sh` fails on any new one (an `adb shell rm` and `docker run --rm` are not counted).

## 2026-11-07 — v0.62.0

### Fixed

- **`refresh_private_names.sh` marks an organization's private repositories `never-name`.** The format documents that an organization's repository has no acceptable public reference, not even a code, but the refresh wrote those rows with no flag -- only the organization's `*` row had it -- so the gate offered "refer to it by its code" for them. Codes are matched by name, so one of an organization's repositories that shares a name with one of yours also took your code. Every private row outside the token's own account is now `never-name` with code `-`, and a refresh that cannot read the token's login (`gh api user`) refuses to write (exit 3) rather than produce a list that cannot tell the two apart. Logins are compared ignoring case, so `--owner Me` for login `me` is your own account, not an organization. Two owner caches that differ only in case (one from `--owner Me`, one discovered as `me`) are read once, newest first, and your own account is always written as GitHub spells your login, so its repositories are not listed twice and its namespace does not change case between runs. The loss guard counts each namespace/name once ignoring case and leaves out a `*` row for your own account, so merging an older list's case duplicates, or dropping that row, needs no `--force`. Alias rows are compared by name, not only counted: one that goes away, even while a new repository keeps the count level (the repository it follows renamed again, an organization's repository along its chain renamed, a public repository taking the freed name) refuses the refresh until it is checked and rerun once with `--force`. An alias chain ends at a name that a repository in the same namespace has now, rather than borrowing the code of the repository that left it -- unless that repository is public and the chain's end is private: the codes file cannot say which one the old name belonged to, so it stays refused. A public repository's old name is listed as a public row but, unlike a public current name, does not make a private namesake qualified-only. A list whose organization rows had borrowed a code holds fewer codes after this, so the loss guard refuses every refresh -- the background one included, which says so only in `private-names.tsv.refresh.log` -- until you check that the codes it names were an organization's and rerun once with `--force`. The ambiguous-tier warning in `check_private_names.sh` now says an organization's repository has no code to cite. Test: `tests/refresh_private_names_test.sh`.

### Added

- **`refresh_private_names.sh` keeps a renamed repository's old names.** GitHub lists a renamed repository under its new name only, so a refresh dropped the old name from `private-names.tsv` -- and with it the refusal of a name still in other repositories' history. The loss guard compares counts, so it refused that only when the old name carried a code; an unrecorded rename otherwise passed. The codes file (`--codes`, default `~/.config/script-helpers/private-names-codes.tsv`) takes an optional third column, `alias-of=<current-name>`: each such line adds the old name as a row in the repository's namespace, with its visibility and code, flagged `alias`. A repository renamed twice has two lines, which may form a chain (each pointing at the name that came next); chains are followed. The code may be left out of an alias line, which then takes its repository's code. `ambiguous` and `qualified-only` are decided for the alias itself. A name with an alias line of its own is followed as a former name even if another account's repository has that name now. An alias line names no namespace, so it is listed in every namespace that has a repository anywhere along its chain (under the first private one there), and when the repository's name is private in several namespaces the alias is listed under each (coded in your own account, never-name in an organization's) rather than guessed or dropped; a public namesake takes it only when no private one has the name. `check_private_names.sh --only-public` ignores alias rows when it reads the visibility of the repository you are in, so a former private name cannot switch the check off in a public repository that has that name now. An alias whose only listed repository is public becomes a public row (the refresh cannot see a private one in an account the token cannot read). One old name pointed at two repositories in one namespace keeps the private claim, with a warning. An alias that names a listed repository in the same namespace, whose repository is not listed, or whose `alias-of=` is empty is skipped with a warning; the same name in another namespace does not stop it; a public repository's alias carries no code. Two-column files read as before, and `check_private_names.sh` refuses an `alias` row like any other, citing its code. Documented in `docs/usage.md` ("Codes and renamed repositories"). Tests: `tests/refresh_private_names_test.sh`, `tests/private_names_test.sh`.

## 2026-11-06 — v0.61.2

### Fixed

- **`ci_wp_plugin_check.sh` checks the exit code of `wp plugin check`.** It was logged and ignored, so a run that failed after printing a `Success:` line or only warnings passed `--fail-on-findings true`. Plugin Check exits 0 with or without findings, so another exit code with no reported errors now exits 5. Reported errors still exit 4. Tests: new cases in `tests/ci_wp_plugin_check_report_test.sh`.
- **`ci_wp_phpunit.sh` refuses a scratch directory that is, or contains, the working directory, the plugin (`--workdir`) or `$HOME`.** `--wp-tests-dir` and `--wp-core-dir` are removed with `rm -rf`. The old check compared the text with `/` and `$PWD`, so `/tmp/..`, `/.`, `//`, the parent of the plugin, a symlink to it, `plugin//` and the plugin itself from another working directory all passed. Paths are now compared as physical paths, and a `.` or `..` component exits 2. Tests: new cases in `tests/ci_wp_phpunit_test.sh`.
- **`http_probe_json` and `http_check_key` contact only `http://` and `https://` URLs.** curl was given the URL as-is, so `http_probe_json file:///etc hostname` printed a local file. Tests: new cases in `tests/service_client_test.sh`.
- **`cloudflare_smoke_test` contacts only `http://` and `https://` URLs.** A base URL with another scheme exits 2, and curl runs with `--proto =http,https`. A base URL without a scheme is still read as `http`. Tests: new cases in `tests/cloudflare_test.sh`.
- **`cp`, `mv`, `rm`, `cat` and `head` get their paths after `--`** in every call in `lib/` and `scripts/` that runs on this machine (not inside `docker`, `adb shell` or a compose service), so a path that starts with `-` is not read as an option. `manifest_read_version` also reads a relative path that starts with `-`. Tests: a new case in `tests/manifest_test.sh`.
- **`refresh_private_names.sh` refuses an owner that is not a GitHub login.** Each owner names a file under the cache directory, so `--owner ../x` wrote and removed files outside it. Anything but ASCII letters, digits, hyphens and `_` now exits 2. Tests: new cases in `tests/refresh_private_names_test.sh`.
- **`refresh_private_names.sh` no longer runs the owner list as a command.** Two stray lines after the assembly loop expanded the list as a command line: the first owner was looked up on `PATH` and run with the others as arguments, and every run printed `EOF: command not found`. Tests: new cases in `tests/refresh_private_names_test.sh`.

## 2026-11-05 — v0.61.1

### Fixed

- **`ci_wp_plugin_check.sh` no longer fails a findings-free scan.** With no FILE sections `wp plugin check` prints a bare `Success:` line instead of JSON, which the report block read as "not valid JSON" and exited 5 — a perfectly clean plugin could never pass with `--fail-on-findings true`. A lone success line now counts as zero findings; empty, missing, and malformed reports still exit 5. Tests: new case 9 in `tests/ci_wp_plugin_check_report_test.sh` (fails against 0.61.0).

## 2026-10-29 — v0.61.0

### Changed

- **`check_private_names.sh` still checks an allowed word, in the shape of a repository reference.** A word on an allow list (the run's `PRIVATE_NAMES_ALLOW`, `.git/private-names-allow`, the machine's list) that is also a private repository's name was dropped from every tier, so "the beacon repo", `beacon.git` or `cd beacon` passed in silence while a boat beacon was the reason for the allow. The name is now moved to its own tier and matched only in those shapes: `name.git`, "the name repo", "name's repository", `repository: name`, `repo=name`, `project: name`, `cd name` (also `cd ../name`), `git -C name`, `--repo name`, a clone target, a projects-style path (`~/Projects/name/`, `repos/name`) and `host/owner/name` with or without a scheme (also `git@host:owner/name`); the plain word, "the project name", a longer name such as `name-ui`, a module path such as `app/name/`, `name` in back-ticks, `gcc -c name.c` and a deeper URL stay silent. Reported like an everyday-word name: a warning with the line, a failure under `--strict-ambiguous`, and in the tree as well. The override line now reads "allowed by override as a word; checked as a repository reference", and `prepare_public.sh` lists those names in its report as `names_allowed_as_words` (was `names_not_checked`), with its strict audit failing on a hit in that shape. The repository being audited is passed as `PRIVATE_NAMES_SELF`, not through the allow list, so its own README's clone line and its `owner/name` are still not a hit. Tests: new cases in `tests/private_names_test.sh` (26 fail against 0.59.0), the report and own-name cases in `tests/prepare_public_test.sh`, and the PreToolUse hook's handling in `tests/claude_hook_destinations_test.sh`.

## 2026-10-27 — v0.60.0

### Added

- **Model classes by usable capacity.** A models file may give floors as usable capacity: `NAME_LARGE_MIN_USABLE_VRAM_GB`, `NAME_XLARGE_MIN_USABLE_VRAM_GB`, `AI_TIER_LARGE_USABLE_RAM_GB` and `AI_TIER_SMALL_USABLE_RAM_GB`, judged after `AI_TIER_GPU_RESERVE_GB` (GiB off the largest GPU) and `AI_TIER_RAM_RESERVE_PERCENT` (off memory). The older `_VRAM_GB` and `_RAM_GB` fields still work and are not reduced by the reserves; a column with both uses the usable one. A reserve that is not a whole number, or a memory reserve of 100 or more, exits 2. `AI_MODEL_TIER=medium`, and a tier argument `medium`, name `standard`. New `ollama_models_file_roles` lists a models file's roles. Tests: new cases in `tests/ollama_endpoint_test.sh`, `tests/ollama_select_test.sh` and `tests/ollama_project_prepare_test.sh`.
- **`webshot_android_audit` checks a site on a real Android phone.** `webshot_android_audit <url>` (and `bin/webshot android-audit`) opens the URL in Chrome on a phone attached over adb and runs the `webshot_audit` checks (page wider than the screen, cut-off heading) through Chrome's DevTools socket, with Python's standard library: Playwright does not support CDP to Chrome on Android. A `localhost` or `127.0.0.1` URL reaches the phone by `adb reverse`, so the site is not opened to the network. `--path` checks several paths, `--shots DIR` saves a `screencap` PNG per page, `--serial` picks a device. Port forwards are removed on exit, INT and TERM; a reverse that was already set up is left alone. No ready device exits 3. Tests: `tests/webshot_android_test.sh`, with a fake adb and a headless Chromium standing in for the phone's Chrome.

### Fixed

- **`ollama_project_prepare --standard-tier` no longer warns about `AI_MODEL_TIER=Standard`.** The value was compared case-sensitively, so `Standard` (or now `medium`) was said to be "not used" although it is the standard tier. Tests: a new case in `tests/ollama_project_prepare_test.sh`.
- **`webshot_audit` no longer reports an image as a wide page.** A link to a large image (a 1920px JPG wallpaper) opened the image in the browser, and the audit measured it as a page wider than the phone. A response over HTTP whose `Content-Type` is not HTML is now listed in `downloads`. Tests: a new case in `tests/webshot_test.sh` (fails against 0.59.0).

## 2026-10-25 — v0.59.0

### Added

- **`webshot` emulates a named phone.** A `device` key, for the whole spec or one shot, takes a Playwright device name (`"iPhone 13"`, `"Pixel 7"`) and sets the viewport, scale factor, user agent, touch and mobile layout; before, a narrow `viewport` was a desktop browser in a small window. An explicit `viewport` or `device_scale_factor` at the same level still wins, and an unknown name exits 2 with the known ones. `manifest.json` records the device. Tests: new cases in `tests/webshot_test.sh` (3 fail against 0.58.1).
- **`webshot_audit` finds pages wider than a phone.** `webshot_audit <start_url>` (and `bin/webshot audit`) crawls same-host links and loads each page on `iPhone 13` and `Galaxy S8`, or the `--device` names given. A page fails when the document is wider than the viewport or an `h1`-`h3` is cut off inside its box; the JSON report names the overflowing elements, `--skip` drops path prefixes and `--shots DIR` saves a PNG per page and device; downloads (PDF, zip) are listed apart from load errors. Exit 1 on any finding. Tests: new cases in `tests/webshot_test.sh` with fixture pages under `tests/fixtures/webshot/audit/`.

### Fixed

- **`webshot_pdf` no longer hangs on a trailing option.** `webshot_pdf in.html out.pdf --format` (a value option with nothing after it) looped forever on a failing `shift 2` when called from a script without `set -e`; it now returns 2. Tests: a new case in `tests/webshot_test.sh` (times out against 0.58.1).

### Changed

- **CI runs once per push to a release branch.** `ci.yml` and `ci-macos.yml` ran on `push` to `release/*` and again on its `pull_request`, so every job ran twice (8 checks for 4 jobs on a release PR). `push` now covers only `main`, which still checks every merged commit. `ci.yml` also cancels a pull request's superseded run, as `ci-macos.yml` does; push runs are never cancelled. `ci-macos.yml` sets `CI=''` instead of `CI=` (actionlint SC1007).
- **Small hosts get a coding model for `code`.** `config/ollama_model_tiers.txt` names `granite4.1:3b` (2.1 GB, Apache-2.0) for the small tier of `code`, which fell back to the general-purpose `qwen3.5:4b`. Run CPU-only on ten tested functions and five code reviews with a planted bug, it passed 10 and named 4, at 10.0 tokens/s; `qwen3.5:4b` passed 9 and named 4 at 5.9. Standard, large and xlarge are unchanged. A small host that has only `qwen3.5:4b` gets `granite4.1:3b` from its next `select code`: pulled when `OLLAMA_PULL_MISSING` allows, otherwise exit 5 naming it; a `.env` that names a model keeps it. Tests: `tests/ollama_select_test.sh` (an 8 GiB host with no GPU gets `granite4.1:3b`; fails against 0.58.1).

## 2026-10-24 — v0.58.1

### Fixed

- **Packaging docs use the submodule path.** `docs/packaging.md`, `docs/usage.md` and `templates/packaging/README.md` ran `./vendor/script-helpers/scripts/...`, a path that existed only because ci-helpers' packaging workflows symlinked it; https://github.com/nikolareljin/ci-helpers/pull/309 removes that symlink. The commands now use `scripts/script-helpers`, where the README installs the submodule. https://github.com/nikolareljin/script-helpers/issues/219
- **Python test runs install `requirements-dev.txt`.** A project that keeps pytest in `requirements-dev.txt` got only `requirements.txt` installed: `local_test_python.sh` reported SKIP and `preflight.sh` passed without running the tests, and `ci_python.sh`, `ci_python.ps1` and `ci_django.sh` failed with "No module named pytest". Each now installs it after `requirements.txt` (or alone); an explicit `--requirements` still installs only the file it names. `preflight.sh` and the pre-push fallback in `run_repo_tests.sh` detect a Python project from it. Tests: `tests/local_test_python_requirements_test.sh` (stub venv; 4 of 5 cases fail against 0.58.0), new cases in `tests/ci_python_test.sh` and `tests/ci_django_test.sh`, and `ps/tests/ci_python_test.ps1` (Docker mode).
- **`build_rpm_artifacts.sh` works with a prebuild.** With `--prebuild`, it tarred the working tree into `packaging/rpm/build/SOURCES/`, inside that tree, so tar read its own growing output and failed with `file changed as we read it` (reproduced with a 30 MB tree), and the source carried the build directory. The tarball is now written outside the tree and moved in, and the build directory, an artifact directory inside the tree and every `.git` are left out. Tests: `tests/rpm_build_prebuild_test.sh` (the build and artifact directories are in the source against 0.58.0; skipped without GNU tar). Item 2 of https://github.com/nikolareljin/ci-helpers/issues/297
- **Node test runs set `CI=true`.** With no `CI`, `react-scripts test` and `vitest` (without `run`) started in watch mode and waited, so `preflight.sh` in a pre-push hook never returned. `local_test_node.sh`, the `npm test` fallback in `run_repo_tests.sh` (the pre-push path without script-helpers beside it), `ci_node.sh` (host, and `-e CI` into its container, which runs with `-t`) and `ci_node.ps1` now run the test step with `CI=true`. A `CI` the caller sets is kept, and an explicit `--watch` still watches. As in CI, Jest then writes no new snapshots: a test whose snapshot is missing fails. Tests: `tests/local_test_node_ci_test.sh` (stub npm, node and docker; 5 of 6 cases fail against 0.58.0) and `ps/tests/ci_node_test.ps1` (2 of 3 fail).
- **Scripts check out with LF on Windows.** With no `.gitattributes`, a clone under `core.autocrlf=true` (the Git for Windows default) checked every script out with CRLF, and bash failed with `set: pipefail: invalid option name` or `$'\r': command not found`. `.gitattributes` now sets `* text=auto eol=lf`, which also covers the hooks and `bin/` commands with no extension. Tests: `tests/line_endings_test.sh` clones with `autocrlf=true` (395 files with CRLF and a failing `commit-msg` hook against 0.58.0); CI runs it on Windows too. A checkout made before this keeps its CRLF files after a pull (389 of them); with no local changes, `git rm -r -q --cached . && git reset -q --hard` rewrites them with LF.

## 2026-10-24 — v0.58.0

### Changed

- **The Claude hook lets a private repository name private repositories.** A command that, as the hook reads it, stays inside one repository whose every remote is listed `private` skips the private-name check; credentials and PII are still checked. Containment is an allowlist: a leading `cd` picks the repository (only when `&&` or the end of the command follows it), every path and `gh -R` must stay in it (no write or `cd` after a `git` command that can rewrite the work tree, or after `cp` or `mv`), and only listed local commands, `git` subcommands and `gh pr|issue` subcommands count. Anything else gets the full check, including a private file as the body of an issue in a public repository. Inside a private repository, a command naming another private repository was refused. Tests: `tests/claude_hook_destinations_test.sh` (41 cases fail against the 0.57.0 hook).

## 2026-10-22 — v0.57.0

### Added

- `docs/stacks.md`: which script runs which stack, with a WordPress section for `ci_wp_build.sh`, `ci_wp_phpunit.sh` and `ci_wp_plugin_check.sh` (what each does, options, exit codes, local use) and short sections for Pimcore, Node, Go, Rust and mobile.
- `make lint-docs` fails on history in a published page (`README.md`, `docs/**/*.md`): "it used to", "no longer", "an earlier version", "previously", "formerly", "since this change", "there was none". History belongs in this file. Twelve such passages were rewritten as present-tense facts.
- `make lint-docs` now also fails when a module is missing from the module lists in `README.md` or `docs/README.md`, a `ps/lib` module has no row in the README PowerShell table, a script in `scripts/`, `scripts/<dir>/` or `ps/scripts/`, a `bin/` command or a `config/` file is not named by any guide (`docs/commands.md` does not count), or a "N Bash modules" / "N PowerShell mirrors" count disagrees with `lib/` and `ps/lib/`.
- `make lint-docs` fails on a typographic character in a published page: em or en dash, arrow, curly quote, ellipsis, middle dot, non-breaking hyphen or space. The literal `## <date> — v<version>` CHANGELOG header is allowed. The plain-text `docs/api.md` entry form is `- name - ./modules/name.md`.
- `scripts/signing_secrets.sh --group windows --windows-pfx <file>` sets
  `WINDOWS_CERTIFICATE` (base64 of the `.pfx`, no line wraps) and
  `WINDOWS_CERTIFICATE_PASSWORD`, the names ci-helpers `tauri-release.yml`
  reads for `windows_sign_mode: pfx`. The password comes from
  `--windows-password-file`, `WINDOWS_CERTIFICATE_PASSWORD` or a prompt, and
  reaches gh and openssl only on stdin or as a file. Before anything is set
  the `.pfx` must open with it (with the `-legacy` retry) and hold a private
  key whose certificate has the code-signing EKU (1.3.6.1.5.5.7.3.3) and is
  in date (a warning within 30 days); `--skip-pfx-check` skips this.

### Fixed

- `make lint-docs` read only the first 500 lines of a module, so functions further down were never checked. `ollama_runtime_local_env_assignment` was undocumented.
- The module counts on the home page and the hero image said 36 or 37 Bash modules and 29 PowerShell mirrors; there are 45 and 31. 21 modules were missing from the `README.md` list and 4 from `docs/README.md`; 7 PowerShell modules were missing from the README table.
- `scripts/install_ollama_model.sh`, `scripts/local_test_gradle.sh`, `scripts/ssh_keepalive.sh`, `scripts/gen_command_reference.py`, `ps/scripts/local_test_gradle.ps1`, `ps/scripts/example_logging.ps1`, `scripts/global-hooks/dispatch.sh`, `scripts/agent-hooks/merge_agent_hooks.py` and `scripts/claude-hooks/merge_settings.py` were in no guide.
- Exit codes: `ci_wp_build.sh` refuses an `--out-dir` that is the plugin directory or contains it, not one inside it; `ci_wp_plugin_check.sh` exits 1 only for a database that is not ready, and a failing lint, PHPUnit or setup command exits with its own code. The docs said only the Go, Node and Python local runners' exit 3 applied to every `local_test_*.sh`.
- `README.md` and `docs/**/*.md` used typographic characters (320 em dashes, arrows, en dashes, curly quotes); they are plain ASCII now, except the literal `## <date> — v<version>` CHANGELOG header format. The home page example called `check_required_ports_available 8000 5432`, which takes an env file and prints nothing; it shows `port_next_free` instead. The README opening line named the maintainer's workspace.

## 2026-10-22 — v0.56.0

### Added

- `config/ollama_model_tiers.txt` takes optional `size <model> <class> <GPU GiB> <memory GiB or ->` lines: a measured host under a model's floor gets the next lower tier's model for that type, so a 12 GB card is no longer offered a 19 GiB model. New `scripts/ollama_tiers_check.sh` refuses a malformed line, a second line for one threshold, type or model, a size line no type row names, a file with no type rows, a type name that is not lower case, a model above its cell's tier, and floors that disagree with the thresholds. The `code` large and xlarge picks are now `qwen3-coder:30b` and `qwen3.6:27b-coding`, `reasoning` large and xlarge `gemma4:26b` and `qwen3.6:27b`. Files without size lines read as before.
- `scripts/ollama_models.sh select <type>` and `ai_model_resolve` pick a local model by type of work and host tier from `config/ollama_model_tiers.txt` (generated data), ask once on a terminal when the project's own model differs, and store the answer in the project's `.env` when git ignores it, with the two models it was asked about (`NAME_CHOICE_FOR`, `NAME_CHOICE_PROJECT`), so a change to either asks again; never ask in CI. A `.env` that is a hard link, or in a directory that is not writable, is updated in place, and two runs storing at once take turns. A threshold in the tiers file that is not a whole number is an error, not a lower tier. A `NAME_CHOICE` set by hand is used as is. `class` now prints the tier.
- **`scripts/signing_secrets.sh`: the package-signing secrets on a list of
  repositories.** Sets the names ci-helpers `docs/packaging.md` uses
  (`--group gpg`: `GPG_PRIVATE_KEY`, `GPG_PASSPHRASE`, `GPG_KEY_ID`, per-repo
  `PPA_TARGET`, optional `LAUNCHPAD_SSH_PRIVATE_KEY`; `--group apple`: the six
  `APPLE_*` secrets and `APPLE_SIGNING_ENABLED`) with `gh secret set` /
  `gh variable set`. Values reach gh on stdin, never argv, and are never
  printed; passphrases come from the environment or a prompt, and the GPG one
  must unlock the key before anything is set. `--check` lists
  the missing names per repository and exits 1; `--dry-run` sets nothing.
  The bash 3.2 test image now has gnupg, so its test runs there too.
- `scripts/signing_secrets.sh` opens the Apple `.p12` with
  `APPLE_CERTIFICATE_PASSWORD` before anything is set, and needs a certificate
  and a private key in it; a wrong password exits 2. The password reaches
  openssl as a file. Legacy RC2/3DES files are retried with `-legacy` on
  OpenSSL 3. Without openssl it exits 2 unless `--skip-p12-check` is given.
  The `.p12` must hold the `--apple-identity` certificate with its own key,
  not expired (a warning within 30 days), and `--apple-identity` must end in
  `(<--apple-team>)`. A file with several identities, or with a renewed
  certificate next to the expired one, passes.
- `ps/lib/rust.ps1` resolves the selected rustup Cargo before native Rust checks run.
- `tests/machine/rust_resolver_check.sh` and `ps/tests/machine/rust_resolver_check.ps1` check the Rust resolver against the installed rustup and cargo: PATH order, the PATH-cargo-differs warning, `ErrorActionPreference = 'Stop'`, and preflight on a throwaway cargo project.

### Changed

- `ci_security.sh` pins foxguard 0.14.1 (was 0.14.0), with the five release checksums. 0.14.1 drops false-positive critical `js/no-sql-injection` findings on parameterized `sql` tags, and now scans C, Bash, JavaScript and TypeScript files that 0.14.0 skipped on a parse error, so such a file can report new findings; config file names, CLI flags, exit codes and the JSON `total` are unchanged.
- CI downloads the pinned foxguard on Linux, macOS and Windows with `tests/machine/foxguard_release_check.sh` and fails unless it matches its SHA-256 and reports the pinned version. The unit test stubs the download, so a wrong checksum used to pass CI.
- `docs/commands.md` now includes `ps/scripts`; Bash and PowerShell entry commands use the same structured header fields and publish their examples.
- Exit and return codes a caller can see changed. Check `if`, `|| true`
  and `$?` handling that depends on the old values:

  | Command or function | Before | Now |
  |---|---|---|
  | any script, option given without its value | 1 | 2 |
  | `check_release_version.sh`, unknown option | 1 | 2 |
  | `check_release_version.sh` target | the script-helpers checkout it lives in | `--repo`, default the cwd |
  | `ci_*.sh`, `preflight.sh`, `ci_*.ps1` `--help`/`-Help` under `CI=true` | 1 | 0 |
  | `local_test_*.sh --help` | 1 | 0 |
  | `ci_security.sh --check-foxguard`/`--install-gitleaks` | acted at once, later options ignored | all options parsed first; a bad later option exits 1 or 2 |
  | `manifest_sync_version` on a missing directory | 0 | 2 |
  | `version_bump`, VERSION not writable | 0 | 1 |
  | `pkg_build_*`, failed prebuild or series step | carried on | returns that step's code |
  | `ollama_install_model_flow`, failed env write | carried on | returns that code |
  | `generate-android-keystore.ps1` without `-OutputPath` | prompted | exits 1 |
  | `version_bump` relative `-f` | relative to the project root | relative to the cwd |
  | `docker_status` log lines | emoji markers | `[ok]`, `[failed]`, `[stopped]` |

### Fixed

- `lib/foxguard.sh`, `lib/gitleaks.sh` and `lib/ollama_install.sh` always load the pinned defaults from `ci_defaults`. Before, they loaded them only when one variable was empty, so a caller that set the version, or one platform's checksum, left the other checksums unset: an install aborted under `set -u` with "unbound variable", or compared against an empty value.
- `tests/docs_site_test.sh` no longer fails at random on a busy machine: its
  test listener picks its own port and the `port_choose` checks start only once
  it listens; it stays up until the test exits (#206).
- `tests/ports_test.sh` and `tests/service_test.sh` no longer fail at random
  on a busy machine: their test listener picks its own port, writes it only
  once it listens, and stays up until the test exits; a listener that never
  takes a port is a clear error (#208).
- `printf ... | grep -q` and `cmd | grep -q` returned 141 under `set -o
  pipefail` when grep matched early and the writer got SIGPIPE, so a present
  match read as missing (`check_docker`, `_docker_service_running`,
  `prune_branches` cherry check, the bash 3.2 runner's tool detection, and
  more). These now use here-strings, and `| head -n N` / `| grep -m1` use
  `sed -n 1,Np`, which reads all input; awk programs on a pipe no longer
  `exit` early. `tests/pipefail_sigpipe_test.sh` flags any `| grep -q`,
  `| grep -m`, `| head` or awk `exit` outside `END` (one-line or multi-line
  program) in `lib/` and in any file that sets pipefail.
  `changelog_has_entries` returned 141 on a section over 64 KiB.
- `source lib/android.sh` or `lib/screencap.sh` without `helpers.sh` aborted
  a `set -e` caller; both now load `adb`, `gradle` and `ios` from their own
  directory. `download_file` looked for `lib/lib/dialog.sh` when
  `SCRIPT_HELPERS_DIR` was unset. `ci_python.sh --env` without a value
  exited 1 on an unbound `$2`; it now exits 2.
- **Every script and library module documents itself and runs standalone.**
  All command scripts carry SCRIPT, DESCRIPTION, USAGE, PARAMETERS,
  EXIT_CODES and EXAMPLE, in order, with exit codes traced from the code;
  every public function in `lib/*.sh` and `ps/lib/*.ps1` has Usage, Returns
  and Output lines. `--help`/`-Help` now exits 0 everywhere, also under
  `CI=true` (`tag_release.sh --help` used to tag and push; `example_*.sh`
  ran the demo). Gates exit 2, not 1, on a missing option value;
  `check_release_version.sh` checks the cwd instead of the vendored copy;
  several functions returned 0 on failure or leaked output into return
  values. An option missing its value now exits 2 with a message
  (`require_value` in `help.sh`) instead of dying on an unbound `$2` with 1.
  New tests: `script_headers_test.sh`, `script_help_test.sh`,
  `script_missing_value_test.sh`, `lib_source_test.sh`.
- **`bump_version.sh` bumped the vendored copy, not the project.** Run as
  `scripts/script-helpers/scripts/bump_version.sh patch`, it wrote
  `scripts/script-helpers/VERSION`. The default is now `VERSION` at the top
  of the git work tree holding the cwd (the superproject when run inside the
  vendored submodule), or the cwd outside git; a relative `-f` is relative to
  the cwd. Same for `version_bump` in `version.sh` and `version.ps1`.

- `ps/scripts/preflight.ps1` checks Rust projects with the same preconditions as `preflight.sh`: a missing rustup or toolchain is a SKIP, not a failed step, and `PREFLIGHT_RUST_ANY_CARGO=true` passes `--any-cargo`.
- `rust_toolchain_ci_uses` and `preflight.ps1` trust `rustup which` only on exit 0, and a stderr notice no longer discards its output when the session sets `ErrorActionPreference` to `Stop`.

## 2026-10-17 — v0.55.0

### Added

- **Building blocks for a client of any JSON service.** `http.sh` (new):
  `http_probe_json URL PATH [TIMEOUT]` and `http_check_key URL PATH HEADER KEY`
  (0 accepted, 2 refused on 401/403, 1 otherwise; the key reaches curl on
  stdin, never argv). `json_get_field BODY KEY` in `json.sh`. `ui_mode`,
  `ui_menu`, `ui_input`, `ui_secret`, `ui_yesno`, `ui_note` in `dialog.sh`:
  dialog, plain and no-terminal renderers, never a prompt without a terminal,
  `SHLIB_UI` / `SHLIB_UI_PLAIN` to force one. `version_offer_update` in
  `version.sh`: offers an updater to a person, prints one line otherwise.
  `env_set_value` already covers writing a `.env` value.

### Fixed

- **`gitleaks dir .` and `gitleaks git` failed on this repository.** They
  flagged the fake AWS secret in `tests/security_gate_test.sh`, kept on purpose
  so the test can prove gitleaks blocks it. `.gitleaksignore` now lists its
  fingerprint at line 58 and in the two older commits; the test still commits
  it into a repo with no ignore file and expects a block.

### Changed

- `hub.sh` is rebuilt on those functions; its functions and variables
  (`HUB_UI`, `HUB_SETUP_PLAIN`) are unchanged. Three differences:
  `hub_write_env` also replaces an `export KEY=` line and collapses duplicate
  lines, as `env_set_value` does; `hub_offer_update` asks "Update available
  ... Run cd DIR && ./update now?"; and when that `cd` fails after a yes it
  returns the failure instead of 0.

## 2026-10-16 — v0.54.1

### Fixed

- **`ci_wp_plugin_check.sh` retried nothing when the plugin-check download
  failed.** It downloads inside the wp-cli container, where a DNS miss reads
  `Download failed. "A valid URL was not provided."`, and one attempt with
  `|| true` turned that blip into a failed check in strict mode. It now tries
  3 times with a 5s, then 10s pause (`PLUGIN_CHECK_INSTALL_ATTEMPTS`,
  `PLUGIN_CHECK_RETRY_DELAY`, 1-99 and 0-999, no leading zeros); a bad value
  exits 2 before any other work.
- **`ci_wp_plugin_check.sh --host-port 08` and `--db-wait-seconds 09` passed
  validation.** Bash read them as bad octal, printed an arithmetic error and
  carried on with the value. Numeric options now refuse leading zeros and exit 2.
  `ci_pimcore_bundle_check.sh --db-wait-seconds` had the same check and is
  fixed the same way.

## 2026-10-16 — v0.54.0

### Fixed

- **A Claude hook entry that pointed into a checkout read as healthy.**
  `--status` printed the installed copy's version, not what the entry runs, so
  an entry into a working checkout passed until a branch switch removed the
  file; the hook then failed open. `--status` now says `BROKEN` (file missing)
  or `STALE` (not the installed copy), `--doctor` fails on both, and
  `--status --porcelain --claude` reports `claude_user=ok|absent|broken|stale|unknown`.
  Entries are read the way the shell runs them (quotes, `~/`, `$HOME/`), and
  `--doctor` also fails on a broken or stale managed-settings entry, naming
  `--managed` as the fix when only that entry exists.
- **A setup whose hooks directory was gone was not reported.** When
  `core.hooksPath` names a missing directory, or our setup's directory has no
  `pre-push`, no push checks run and git says nothing. `--status --porcelain`
  adds `broken=yes`; `--repair` sets the repository up again, and keeps the
  repository's own hooks directory as the target, so its `pre-commit` still
  runs. A directory another tool took over is `taken_over`, not `broken`.
- **`--status --porcelain` with `--global`, `--all` or `--managed` installed.**
  Those flags fell through to the install. It now exits 2 and writes nothing;
  `--status --porcelain` takes only `--claude`.
- **`--doctor` failed a working hook on a qualified-only name.** It probed with
  the bare name, which the gate allows when the name is also public elsewhere.
  It now probes with `namespace/name`.

## 2026-10-15 — v0.53.1

### Fixed

- **`pre-push` judged an older release heading in a changelog that changed
  style.** The release check took the first dated heading (`## YYYY-MM-DD ...`)
  even below newer `## [X.Y.Z] - date` ones, so `release/0.10.0` was refused
  with "the newest CHANGELOG release is '0.8.2'". It now finds the newest
  release heading in either style and judges it only when it is dated.

## 2026-10-15 — v0.53.0

### Added

- **Adopt script-helpers in a repository** (`docs/adopt.md`): the submodule,
  the git hooks, what a push checks, the scanners, tests.
- **Command reference** (`docs/commands.md`): every script under `scripts/`
  with its usage, options and exit codes, generated from the script headers by
  `scripts/gen_command_reference.py`. `tests/command_reference_test.sh` fails
  when the page and the headers disagree.
- **`scripts/prepare_public.sh`: full-history audit and a cleaned copy of a
  repository.** `audit` mirror-clones it into a new work directory, archives the
  mirror and checks every ref and every commit: listed names, credentials,
  personal identifiers and PII, in added lines, file names, commit and tag
  messages and identities; foxguard on the default branch, advisory. `clean`
  builds `public.git` with `git filter-repo` from a plan (refs, dropped and
  renamed paths, replacements, mailmap) and writes a per-commit summary.
  `verify` re-runs the audit on it and exits 0 only with zero hits. It never
  writes to the source and never pushes, even with `GIT_DIR` exported. Names
  an allowlist skips are listed in the report as not checked. Branch and tag
  names and the text inside binary files are checked for names; Git LFS
  content and binary files over 50 MB are reported as not checked (exit 2).
  The work directory is owner-only. Each name hit says which name matched, and
  the report sums the names up with their codes. An author or committer email
  at a machine-local domain (`.local`, `localhost`) is a hit. Linux CI installs
  git-filter-repo.

### Fixed

- **`preflight.sh` and `ci_security.sh` keep their scratch files in one private
  directory per run, removed on exit.** Each made bare `mktemp` files with no
  trap, so an interrupt or a failed step under `set -e` left them in
  `$TMPDIR`. Without a temp file preflight also ran on and dropped every
  runner's skip reason; it now refuses (`--help`, `--list` and the install
  options still work without one). `tests/gate_tempdir_test.sh` checks
  that a commit, a refused commit, a push and a preflight run leave `$TMPDIR`
  empty, and so does a SIGTERM, SIGINT (Ctrl-C) or SIGHUP to either script
  mid-scan.
- **The security gates' temp directories honour `TMPDIR` on macOS.** Every
  gate's `mktemp -d` now passes a `${TMPDIR:-/tmp}/<gate>.XXXXXX` template:
  without one, BSD `mktemp` ignores `TMPDIR`, and the leftover checks above
  could not look in the right place on macOS.
- **`pre-push` names the tag when a tag message holds a private name.** It said
  "A commit message names a private repository"; it now says "The message of
  tag <tag> names a private repository". All tag messages are checked in one
  run; only on a hit is each tag checked alone to find it.
- **A push that updates no ref passes `pre-push`.** git runs the hook with no
  ref lines when every ref is already up to date or will be rejected
  (non-fast-forward); the hook refused it with "nothing could be checked". It
  now says "no ref to update; nothing to check" and exits 0 when `HEAD` has no
  commits the remote lacks; when it has some, those are checked, so a hook
  manager that drops git's stdin cannot wave a push through. The global hooks
  do the same, and treat a ref already at the remote's sha as sending nothing.
- **`run_repo_tests.sh` exit codes no longer collide with a runner's.** A
  failure is exit 1, with the runner's code in the message: a failing
  `make test` (exit 2) read as a usage error, and a runner exiting 4 read as
  "no tests found". A `preflight.sh` exiting 127 is a failure, not "no
  preflight". The push says which case refused it: no tests, or a failure.
- **`run_repo_tests.sh`: a failing phpunit, pint, pytest or inline `go test`
  failed the run.** They ran without passing their exit code on, so the run
  said "All checks passed"; `go test` in every module but the last was
  ignored.

### Changed

- `scripts/run_repo_tests.sh`: `-h`/`--help` prints its header, which now
  lists the exit codes (0, 1, 2, 4).

## 2026-10-13 — v0.52.0

### Added

- **Git hooks guide** (`docs/git-hooks.md`, on the site under Getting started):
  what runs on commit and push, setup and its options, what a push checks,
  settings and exceptions, opt-in tests on push, long pushes over SSH.
  `usage.md` points there.
- **A push installs a missing gitleaks or foxguard, and a skipped scan says
  so.** Both are pinned and SHA-256 checked. Every `setup-hooks.sh` install
  offers them, and `--install-foxguard` joins `--install-gitleaks`. When the
  install cannot happen (in CI, with `SCRIPT_HELPERS_NO_AUTO_INSTALL=1`, or a
  failed download), a missing gitleaks is an `ERROR` that refuses the push and
  a missing foxguard a framed `WARNING` that the scan did not run (it was one
  quiet line); both print how to install. `--status` reports foxguard.
- **foxguard scans every changed file and shows every finding.** It takes one
  path per run, so a push changing more than one file failed to scan at all
  and printed only "could not scan". It now runs per file; every line is shown
  (no 40-line cap), with a framed summary, the leak-lock link and the command
  for `scripts/foxguard_report.sh`, new: the findings as formatted JSON.
- **Your own GitHub account is in scope without configuring it.** Setup
  records the signed-in `gh` account as `script-helpers.github-user`;
  `script-helpers.owners` adds the organisations you count as your own.
- **gitleaks 8.30.1** (was 8.30.0), pins and SHA-256 updated.

### Changed

- **A push runs no tests, and blocks on fast checks of what it sends.** The
  test stage made a push take about 9 minutes (529 s here), and over SSH the
  idle connection was cut (exit 141). `pre-push` now blocks on security (as
  before), hygiene (conflict markers, files over 5 MB, secret-looking file
  names, the release CHANGELOG heading and VERSION on `release/X.Y.Z`, AI
  attribution trailers in the configured owners' repositories, and plain-ASCII
  commit messages with `script-helpers.ascii-commits`) and lint of the
  changed files (`bash -n`, shellcheck, ruff, eslint, gofmt, rustfmt, actionlint,
  JSON, YAML, PowerShell; each only when installed), reading the pushed
  commits, not the work tree, and writing nothing to disk, not even a temporary
  file (`scripts/push_checks.sh`). The global dispatcher
  runs the same checks. Every check runs to the end. The full suite is
  `make test` or `./dev test`; the old test stage is `scripts/run_repo_tests.sh`.
  `PRE_PUSH_SKIP_TESTS` is no longer needed and is ignored.
- **Quick tests on push, opt-in per repository**:
  `git config script-helpers.push-tests quick` makes `pre-push` (and the
  global dispatcher) run `scripts/run_repo_tests.sh`, the old test stage, after
  the checks, and refuse the push when it fails. For repositories with no CI
  test gate. Off by default; an unknown value refuses the push rather than
  turning the step off.

## 2026-10-13 — v0.51.0

### Added

- **A default allow list of ordinary English words.** `config/private-names-allow`
  holds words that appear in code and docs everywhere (`windows`, `repository`,
  `code`, `writing`, ...), never a repository name. `check_private_names.sh`
  copies it to `<config>/script-helpers/private-names-allow` when that file is
  missing or holds no terms, so a fresh machine does not refuse everyday words;
  a list someone wrote, or emptied on purpose, is left alone. Allow lists accept
  `#` comments. Installed hook copies carry the default.

### Fixed

- **pre-push says when an SSH push can be cut off.** git holds the push's
  connection open, idle, while pre-push runs the tests; GitHub closes it during
  a long run and the push exits 141 after the checks passed. Before the checks,
  for an SSH remote with no keepalive (ssh config, `GIT_SSH_COMMAND`,
  `core.sshCommand`), pre-push, or the dispatcher of a chained setup, prints the
  three ways to set one (`~/.ssh/config` for every repository,
  `git config core.sshCommand` for one, `GIT_SSH_COMMAND` for one push), once per
  push, in yellow on a terminal and plain in CI, with `NO_COLOR` or in a log.
  `setup-hooks.sh --status` lists the keepalive; `--help` and `docs/usage.md`
  explain it (`scripts/ssh_keepalive.sh`). Not shown for HTTPS or local remotes
  (Windows drive paths included), with a non-OpenSSH client (`GIT_SSH`), or to
  the tests the push runs.
- `setup-hooks.sh --status` inside a repository with no agent hooks stopped with
  exit 1 before the prerequisites (0.50.0).
- **A repository's own hooks no longer replace the security checks.** When a
  repository shipped hooks (`.githooks/`, or an older vendored script-helpers),
  `setup-hooks.sh` pointed git straight at them (`mode=direct`), so a clone was
  only as safe as that copy: one vendoring 0.22.0 committed a GitHub token. Only
  this copy's own bundled hooks are now used directly; any other hooks directory
  runs chained after the current checks, as its target, and still runs once.
  A clone set up that way before reports `unscanned=yes` in
  `--status --porcelain`, and `--repair` chains it.
- `--status` printed `-I` in place of the Python version.

## 2026-10-12 — v0.50.0

### Added

- **The security check for Codex, Gemini, Copilot CLI and Cursor.**
  `setup-hooks.sh --agent-repo <list|all>` (this repository) and
  `--agent <list|all>` (this user) add our entry to each agent's hook file:
  Codex `PreToolUse`, Gemini `BeforeTool`, Copilot CLI `preToolUse`, Cursor
  `beforeShellExecution`. `scripts/agent-hooks/agent_hook.sh` translates each
  payload for the Claude hook and answers with exit 2 and the agent's own deny
  JSON; a check that cannot run, or a payload that is empty or not a JSON
  object, is refused. Same rules as `--claude-repo`: only untracked files
  change, other hooks stay, uninstall removes only what it made. On Windows the
  command names Git Bash's `bash.exe` by full path and Copilot also gets the
  `powershell` command it runs there. `--status` lists the agent hooks and
  `--status --porcelain` adds `agents=`. Ran for real with Codex 0.162.

- **Hooks survive a takeover.** When another tool rewrites or removes
  `core.hooksPath` after the per-repository setup (husky on `npm install`), our
  hooks stopped with no sign. `setup-hooks.sh --status --porcelain` reports it
  (`taken_over=yes`; also `claude_repo`, read from the settings file, and
  `global` where the `--global` hooks run), `--status` warns, and `--repair`
  chains again: the new tool's hooks and ours
  both run, and `--uninstall` restores the new tool's value. The setup now
  records `script-helpers.mode` and `expected-hooksPath`; a 0.49.0 setup is read
  from the keys it wrote. `tests/hooks_coexistence_test.sh` covers each rule:
  an employer's hooks keep running, ours run too, hooks added later run, a
  takeover is repaired, uninstall leaves `.git/config` as it was.

### Fixed

- **A module in the project ran inside the security hooks.** The Claude hook
  (0.49.0), the new agent adapter, `check_private_names.sh`,
  `refresh_private_names.sh` and `setup-hooks.sh` ran `python3 -c` from the
  project directory, so a `json.py` committed to a cloned repository ran on
  `import json` inside the check. Every Python call there is now isolated
  (`-I`): no current directory on the path, no `PYTHON*` variables.
- **Linked worktrees: an uninstall in one broke another.** `--claude-repo`
  (0.49.0) and `--agent-repo` recorded "this script created the file" in
  `.git/config` and removed the `.git/info/exclude` line on uninstall; both
  are shared by every worktree, so removing the hook in one worktree left the
  main one's file unexcluded and never removed. The marker now lives in each
  worktree's own git directory, and the exclude line stays while another
  worktree still has its file.

## 2026-10-12 — v0.49.0

### Added

- **`ollama_project_prepare`: which Ollama, in one call.** Six projects carried
  their own copy of the start logic for `OLLAMA_RUNTIME=host|container`. The
  host's Ollama is the default; the container in `docker-ollama.yml` is used
  only with `OLLAMA_RUNTIME=container`. It exports `COMPOSE_FILE` and the app's
  address, creates the external volume, starts and waits for the container,
  and runs the model check. A host-mode address naming the container is 9;
  no host Ollama is 4 and names the host first, then `OLLAMA_RUNTIME=container`;
  Docker failing for the container is 10. Also `ollama_runtime` and
  `ollama_project_compose_files` (a stop includes the override).
  Closes https://github.com/nikolareljin/script-helpers/issues/161.

- **`setup-hooks.sh` per repository keeps the hooks that already ran, and
  `--claude-repo`.** A repository with a local `core.hooksPath` from another
  tool (husky, an employer's), a global one, or hooks in `.git/hooks` used to
  lose them on setup. Now the old value is saved in `.git/config` and chained
  after the checks and the committed hooks, for every git hook name;
  `--uninstall` restores it. `--claude-repo` puts the Claude Code hook in
  `.claude/settings.local.json`, listed in `.git/info/exclude`. Only untracked
  files change. Also: `check_private_names.sh --names` with one value checked
  nothing and exited 0.

- **`setup-hooks.sh --claude`, `--all`, `--doctor`, `--managed`, and
  `setup-hooks.ps1`: the Claude Code hook on Linux, macOS and Windows.** Copies
  the hook to the user data folder and merges one entry into `settings.json`
  (other keys and hooks kept, backup first, CRLF kept, invalid JSON refused),
  with `"onFailure": "block"` on Claude Code 2.1.295+.
  The hook acts only when the session's repository (payload `cwd`) has its
  origin under a configured owner, and there checks private names in every
  command (a hit now takes about 250 ms instead of 14 s); it fails closed when its name list cannot be read,
  keeps its temp files in a private directory, and prints a deny decision on
  stdout as well as exit 2. See docs/security-gates.md, "Set it up on a
  machine". `--doctor` probes a private name from your list, an SSN-shaped
  number, a hook-skipping push and `ls`, and fails a refusal that came for
  another reason (no name list, no gitleaks). `check_private_names.sh`,
  `check_sensitive.sh`, the `pre-push` hook and the global hook dispatcher keep
  scratch files in one `mktemp -d` per run and refuse when it cannot be made
  (`check_private_names.sh` used to pass over an empty list).
- **Pushes refuse credentials, personal identifiers and PII.** New
  `scripts/check_sensitive.sh` checks the added lines and messages of the
  commits being pushed (also `--staged`, `--file`, `--stdin`): gitleaks for
  credentials, a never-committed `sensitive-terms.txt` plus this machine's
  addresses, gateways, MACs, hostname and home path, and emails, phone
  numbers, SSNs and Luhn-valid card numbers. Exit 2 (gitleaks missing) refuses a
  push; `SECURITY_GATE_ALLOW_UNCHECKED=1` lets one through. `pre-push` then runs
  foxguard on the changed files, warnings only. The shared `pre-commit`,
  `commit-msg` and the Claude Code hook run the same check, and a repository's
  own `.githooks/pre-push` now runs after the checks instead of replacing them.
- **`setup-hooks.sh --global`** installs the hooks machine-wide for the
  repositories of the owners in `git config --global script-helpers.owners`,
  and chains to each repository's own hooks; `--global --uninstall` and
  `--status`. Scope fails closed (lookalike hosts, owner-looking mirrors, any
  remote under an owner), committed hooks run only in an owner's clone that
  opted in, and a check that could not run refuses unless
  `SECURITY_GATE_ALLOW_UNCHECKED=1`. See `docs/security-gates.md`.
  Merge commits' own lines (a conflict resolution) and annotated tag messages
  are checked; a pure rename adds nothing; a binary file is named as not
  checked. The Claude Code hook also sees `VAR=x gh ...`, `env gh ...`,
  `git -C <dir> commit`, `git tag -m`, attached `-b'text'`, `gh api
  --raw-field`/`-F key=@file`, `gh release --notes`, judges scope from a
  `cd <dir> &&` or `git -C <dir>` target, and ignores `sensitive:allow` in text
  the agent wrote (`check_sensitive.sh --no-inline-allow`). It refuses
  `git commit -n` as it refuses `--no-verify`. Every Bash call is now also
  checked as a whole (text, quotes removed, and files it names), so shapes
  the parser does not read (`bash -c`, `$(...)`, `g''it`) are covered; a
  command that sets the gate's overrides (`SECURITY_GATE_ALLOW_UNCHECKED=1 git
  push`, `HOME=`, `script-helpers.owners`) or publishes through `eval`,
  `xargs`, `source` or a variable is refused. Other tools' payloads, invalid
  or non-UTF-8 input and a missing python3 are scanned raw, never allowed
  unread. A committed `.gitleaksignore` no longer allows its own key in
  `check_sensitive.sh` (a local `.git/gitleaksignore` does).

### Changed

- **`pre-push` now refuses when a check cannot run.** Before, a missing
  private-name list, a missing checker script or unreadable commit messages
  printed "push allowed". Now each of these, and a missing gitleaks, refuses
  the push. One push goes through, with a warning, with
  `SECURITY_GATE_ALLOW_UNCHECKED=1 git push`. Fix: build the list
  (`refresh_private_names.sh`) and install gitleaks
  (`bash scripts/ci_security.sh --install-gitleaks`).

### Fixed

- **The commit-time credential check found nothing.** git runs `pre-commit`
  with `GIT_INDEX_FILE=.git/index`, relative; gitleaks runs in another
  directory, saw no index and passed every commit. `check_sensitive.sh` now
  makes that path absolute. The push-time check was not affected.

- **The reach check asks from a container.** `ollama_endpoint_container_reach`
  asked the default bridge's gateway from the host. A forwarder on that bridge
  passed it while a container on the project's compose network timed out.
  With an image already on the machine (busybox, alpine, curlimages/curl or
  `OLLAMA_REACH_IMAGE`; nothing is pulled) it now runs the probe in a
  container on `[network]`, or on a new network made for the probe when
  `[network]` does not exist yet (before the first start). Without one it
  keeps the bridge probe and says the project's network was not checked.
- **A secret blocks the push.** The pre-push run (`preflight --quick`) and a
  full `./dev preflight` ran gitleaks report only: a detected secret printed a
  WARN, the summary said `PASS  security scan (report only)` and the push went
  out. Gitleaks is now its own `secret scan` step in git mode with
  `--fail-on-findings`, so a committed secret fails the run. Git mode also stops
  the false positive the old `--no-git` scan hit in vendored submodules.
  It scans only commits no remote has yet: on the whole history, 10 of 34
  repositories had old test fixtures flagged, and every push would have failed.
  `./dev scan` still reads the whole history. New
  `ci_security.sh --gitleaks-log-opts`. foxguard and the dependency audits stay
  report only.
- **A missing gitleaks or foxguard is installed, not skipped.** A local
  preflight downloads the pinned release for Linux, macOS or Windows (Git Bash),
  checks its SHA-256 and caches it under `~/.cache/script-helpers/`; before, a
  machine without gitleaks pushed with no secret scan at all. New
  `lib/gitleaks.sh` and `ci_security.sh --install-gitleaks`.
  `PREFLIGHT_NO_INSTALL=1` turns it off. CI never runs preflight.
- **SHA-256 checks work on a minimal Linux.** The foxguard, gitleaks and
  Ollama installers and `gen_brew_formula.sh` needed `shasum` or `openssl`; an
  Alpine or slim image has only `sha256sum`, and the install failed there. They
  now fall back to it.

## 2026-10-10 — v0.48.0

### Added

- **The approved set is enforced, an override asked about.** A models file is
  a project's approved models, one per role and class of machine. A `NAME` that
  `.env` or the environment sets to another model is a manual override: on a
  terminal the start names it as not approved, with the approved models, and
  uses it only after a yes; with no terminal and in CI it refuses (exit 9).
- **The class of machine on Windows and macOS.** Windows (Git Bash) reads every
  display adapter's dedicated memory from the registry; an Intel Mac reads its
  card from `system_profiler`; Apple silicon counts two thirds of its memory as
  its GPU for the class (not for the budget, which would count it twice). A
  Windows CI job runs `tests/ollama_endpoint_test.sh` under Git Bash, and the
  Windows and macOS jobs print the runner's real class.
- **The model this machine gets, by its class** (`lib/ollama_endpoint.sh`).
  `ollama_model_for_class` picks each name's column of a models file by the
  machine's memory and largest GPU: xlarge, large, small or the default, by
  the fleet model registry's rule. A small machine with a good GPU is not small.
  `ollama_models_required` and `ollama_project_ensure_models` use it, so every
  project's start now checks and pulls the model its hardware can run. A model
  above the default that the disk or memory check refuses falls back one column.
  `AI_MODEL_TIER` names the class instead; a name in `.env` wins only as a
  confirmed override (above). An
  Ollama on another machine is not measured by this one: `AI_MODEL_TIER`, its
  stated memory, or the default column.
- `ollama_gpu_mem_largest_bytes` and `ollama_machine_figures`.
- `scripts/ollama_models.sh class|pick|ensure` for callers that cannot source
  the library (an Ansible task).

### Changed

- `ollama_gpu_mem_bytes` counts AMD GPUs (amdgpu sysfs) as well as NVIDIA.

## 2026-10-08 — v0.47.0

### Added

- **`ollama_endpoint_container_reach url`** (`lib/ollama_endpoint.sh`): for a
  project whose containers call this machine's Ollama, checks that the Docker
  bridge answers as an Ollama on the URL's port; 4 when it does not, naming the
  forwarder. The request goes out from `127.0.0.1`: from the host's own bridge
  address it was dropped on a machine whose containers were answered. A bridge
  that is not on this machine (Docker Desktop, a VM, rootless Docker, a remote
  `DOCKER_HOST`) is not checked, and it says so.

## 2026-10-08 — v0.46.0

### Added

- **`./dev start`, `restart` and `status`; `stop` and `logs` for services.** In
  both templates, each tries `project_<verb>`, then `lib/service.sh` when
  `SVC_BACKEND` is declared, then exits 3. `logs android|ios` stay device logs;
  `status` also prints `SVC_STATUS_URL`. `./dev.ps1` runs the service verbs
  through Git Bash, one implementation.
- **A repository's own verbs.** Any other verb runs `project_<verb>`
  (`Project-<Verb>` in PowerShell) with its arguments as typed, and `./dev
  --help` lists them.
- **`install_dev_cli.sh --shims service`** writes the `start stop restart status
  logs` root shims.

- **`env_set_value` in `lib/env.sh`:** set one key in an env file, quoted so the shell and
  python-dotenv read it the same, written in place so a symlinked `.env` stays one.

- **`OLLAMA_PULL_MISSING=ask`.** `ollama_endpoint_ensure_models` (and so
  `ollama_project_ensure_models`) checks the disk and memory first, then lists
  each missing model with its size and asks `Pull now? [y/N]` on the terminal.
  No, or no terminal to ask on (a launcher, a service, CI), is exit 5 and nothing
  is pulled. For start scripts that must not download gigabytes unasked.
- **`lib/docs_site.sh` and `scripts/docs_site.sh` for any repository.** `check`,
  `build`, `serve`, `preview` and `verify` for a MkDocs site, or for a
  repository's own builder (`DOCS_SITE_BUILD_CMD`, `DOCS_SITE_OUT`). `check`
  adds what `mkdocs build --strict` cannot see: an unclosed code fence, and a
  crawl over HTTP (`scripts/site_verify.py`) of every page, internal link,
  asset and `#fragment`, each failure named with the page that links to it.
  The MkDocs pins are the repository's `requirements-docs.txt`, else this
  library's. `--dir` names the repository; the default is the current one.
- **`port_choose`, `port_is_free`, `port_next_free` in `lib/ports.sh`.** A taken
  port is never swapped silently: on a terminal the owner and a free port are
  shown and a port is asked for; without one it is an error naming the owner
  and the setting to change. `docs_site.sh serve` and `preview` use it.

- **`service`: start, stop, restart, status, logs and readiness for a repository's own
  services.** A new module, `lib/service.sh`. A repository sets `SVC_BACKEND` (`compose` or
  `proc`) and plain `SVC_*` variables; `svc_start`, `svc_stop`, `svc_restart`, `svc_status`,
  `svc_logs` and `svc_wait_ready` do the rest. Native processes run in their own process
  group, so a stop also ends their children; pids and logs live in `.run/`. A taken port
  is asked about on a terminal (a `NAME:port` entry moves to the port given, and can be saved
  in `.env` so later commands agree)
  and refused without one, naming its owner, a free port and the setting to change; a stale
  pidfile is removed and reported, a pid
  reused by another process is never signalled, and a readiness timeout prints the last 40
  log lines. Exit codes: 0 ok, 1 failure, 2 usage.

### Changed

- **Breaking for a repository's copy of the dev-cli template: a verb that does
  not apply exits 3, not 0** (R-765 ADR-0061), in `cli.sh` and `cli.ps1`. A
  skipped build or deploy no longer reads as one that ran. A repository picks
  this up when it refreshes its copy; a CI step that runs such a verb on
  purpose must then treat 3 as a skip (`preflight.sh` already does).

- `scripts/docs_site.sh` works on the repository it is run in (or `--dir`),
  not only on this one; `serve` prints the address under `site_url`'s path.

### Fixed

- **`./dev.ps1` passed an empty argument to every verb run without arguments.**
  `@($null)` is an array holding one `$null`; `./dev.ps1 start` handed `''` to
  `svc_start`, which refused it.
- **`./dev.ps1 build` (and every verb that detects a stack) failed on any CI
  runner.** It asks `preflight.ps1 -List`, which refuses to run where `CI=true`,
  and the refusal ended `./dev.ps1`. `CI` is cleared for the listing alone, as
  `cli.sh` already did.
- **`install_dev_cli.sh` filed its own shim as the caller's original.** Run
  again where it had written a shim and there was no backup, it moved that
  shim to `<name>.pre-dev-cli`. Its own shims are now rewritten in place. The
  service shims say they are kept, since systemd units and scripts call them;
  only the others say they are transitional.
- **`./dev.ps1` could hand a script to WSL's bash.** It took the first `bash`
  on `PATH`, often WSL's (`System32`, `WindowsApps`), which cannot read a
  Windows path. It now passes those over for Git Bash, for the service verbs
  and for the hook setup in `install`.
- **CI never parsed `templates/dev-cli/*.ps1`**, and nothing ran the PowerShell
  template. The parse step covers `templates/`, and
  `ps/tests/dev_cli_template_test.ps1` drives it.

- **`port_is_free` called a hung server's port free.** It only tried to connect, and a
  listener that does not accept (hung, or its queue full) refuses the connection. It asks
  lsof, ss or netstat first now, and `serve_static_site` uses it.

- **BusyBox `lsof` was read as a port's listener.** It ignores `-iTCP`,
  `-sTCP` and `-t` and lists every open file, so `port_in_use_by` named an
  unrelated process (PID 1) and `list_port_listener_pids` returned
  `PID<tab>path` lines for every process. Output without lsof's `COMMAND`
  header is not read, a PID is kept only when it is a bare number, and BusyBox
  `lsof` is not asked at all (`lsof --help` says BusyBox): `ss`, `netstat` or
  `fuser` answer.

## 2026-10-07 — v0.45.1

### Fixed

- **`ollama_project_ensure_models` pulled into another machine after one failed listing.** With
  no `OLLAMA_MODE` and an address that is not this machine, a listing that failed (an Ollama
  still starting) was not a stop: the check listed again and, when that answered, pulled the
  missing models into that machine, measured against this machine's disk. It now stops at
  "No Ollama answers" (4), as for an Ollama on this machine; `OLLAMA_MODE=remote` still passes
  an address that does not answer over with 0. Found adopting 0.45.0 in a
  consumer whose own copy of the rules already had the fix.

## 2026-10-07 — v0.45.0

### Added

- **`ollama_install`: Ollama itself, from a source that can be checked.** A new module,
  `lib/ollama_install.sh`. On Linux it downloads the official release archive of the version
  pinned in `ci_defaults` (`CI_DEFAULT_OLLAMA_VERSION`, 0.40.0) and compares it with the pinned
  SHA-256 before anything is unpacked; on macOS it uses Homebrew; elsewhere it names the
  download page and downloads nothing. On Windows, winget, else the release zip, checked
  the same way and unpacked per user (no setup program, no elevation), from Git Bash or from
  PowerShell (`ps/lib/ollama_install.ps1`). An Ollama at the pinned version or newer is left
  alone, and an older one is upgraded (`brew upgrade`, `winget upgrade`, or the archive);
  replacing one says that a running Ollama keeps its version until restarted.
  `install_dependencies_ai_runner` calls it whether or not Ollama is there, so it upgrades too.
- **Real-machine checks, and an entry script per feature.** `tests/machine/` (bash) and
  `ps/tests/machine/` (PowerShell) hold checks that run the real thing on a real machine and
  print PASS/FAIL per case; `make test` stays offline and does not run them. The first is
  `ollama_install_check`: the pinned Ollama release, downloaded and installed into throwaway
  directories (install, nothing to do, mismatch, damaged archive, upgrade of a running older
  install, launcher prefix). `scripts/install_ollama.sh` and `ps/scripts/install_ollama.ps1`
  run the installer from a checkout, with `--check` / `-Check` to see what would happen.
  `--prefix "$HOME/.local"` installs without root.
- **`docs/local-models.md`: which models, and installing Ollama.** The library names no model:
  the project's models file decides, and a fleet that wants one list generates each project's
  file from it. The example file uses placeholder names instead of models that had since been
  replaced. A section on installing Ollama, and a pointer to the dialog menu for choosing a
  model by hand.
- **`docs/local-models.md`: messages, adoption and CI.** A table of every message the start
  check prints with its exit code and what to do; the steps for a project that already has an
  Ollama address and model names in its code; how to run it in CI; that the models file holds
  models only (any other name in it is checked as a model); that there is no PowerShell
  version. The real-pull test now uses a second Ollama with a models directory of its own,
  instead of pulling into the machine's Ollama and removing the model after.
- **`docs/local-models.md`: a guide to local models with Ollama.** The models file, the one call a
  start script makes, where the models are served (`OLLAMA_MODE`: local, docker, remote),
  settings, exit codes, what the person sees, how to test a project that uses it and the rules
  the module is developed by.

- **`dialog_capture`, `dialog_run`, `dialog_gauge`, `dialog_has_tty`,
  `has_interactive_dialog_session`.** `dialog`
  draws a box on its standard output unless it is asked for the answer there, so
  `$(dialog --msgbox ...)` and `value=$(dialog --inputbox ...)` capture the screen and show nobody
  anything. `dialog_run` and `dialog_capture` put the screen and the keys on the terminal device
  and leave stdout to the answer, for any kind of box; `dialog_gauge` moves only the screen, since
  a gauge reads its progress from stdin. `dialog_has_tty` opens the device to find
  out whether there is one, because with no controlling terminal `/dev/tty` still looks readable
  and writable. The model and size selectors in `lib/ollama.sh`, the distro selectors and the hub
  setup's menu, input and secret prompts go through `dialog_capture`; with `dialog` 1.3 they already showed, since a `--stdout` box finds the
  terminal by itself, and they no longer depend on that. `tests/dialog_pty_test.sh` runs the real
  program in a pseudo-terminal. A call with an option `dialog` does not know, or a box given no
  arguments, returns 255 before anything is drawn: `dialog` itself prints its help text and exits
  0 for both, which a `--yesno` caller would read as Yes and a `$(...)` caller as the answer.

- **`ollama_endpoint`: know whether the models fit before pulling them.** A new module for a
  project's start script. It reads the project's models from one env-style file
  (`ollama_models_required`), asks an Ollama over HTTP which of them it has
  (`ollama_endpoint_models`, `ollama_models_missing`), learns the size of what is missing from the
  registry manifest (`ollama_registry_size_bytes`), and checks it against the machine
  (`ollama_budget_check`): the download must leave `OLLAMA_DISK_RESERVE_GB` free (default 10), and
  the largest model plus `OLLAMA_MEM_HEADROOM_PERCENT` (default 20) must fit the machine's memory
  and its GPUs' together. `ollama_endpoint_ensure_models` puts it together and pulls only when
  everything fits: no partial pull, and each refusal gives the numbers and the setting behind it.
  Not knowing a missing model's size or the free disk space is a refusal too, with the override
  named. Works for an Ollama on the host and one in a container, with no `ollama` CLI; a pull has
  no deadline, is given up only when it stalls, and says each tenth of a large layer as it
  arrives. A models file that is named and is not there is an error, not "no models", and a
  model is matched without regard to letter case, as Ollama matches it. Linux and macOS figures are read, and each can
  be stated through an `OLLAMA_BUDGET_*` override. Names and model references are checked before
  they reach a pattern, a URL or a request body; a size that is not a number is refused, not read
  as zero; and no message carries a credential (also in a long error line or in another URL in the
  text), a control character or an escape sequence spelled out as text. A byte-order mark at the
  start of the models file is ignored. `OLLAMA_PULL_MISSING` and `OLLAMA_IGNORE_BUDGET` take the
  usual spellings (`1/true/yes/on`, `0/false/no/off`); a value that is neither is reported and
  read as off, so a typo pulls nothing and skips no check. bash 3.2 and BSD userland, with or
  without `set -euo pipefail`. `ollama_models_dir` prints where a local Ollama keeps its models:
  `OLLAMA_MODELS`, else the Linux service's directory (`/usr/share/ollama/.ollama/models`; the
  installer's service has a user of its own, so `~/.ollama/models` is the wrong disk to measure
  there), else `~/.ollama/models`. A missing model the registry answers it does not have (HTTP
  404, `MANIFEST_UNKNOWN`) is said as a wrong name, not as a size that "could not be learned"
  with advice to pull by hand; `ollama_registry_size_bytes` returns 3 for it.
  A pull that succeeds is said to reach 100%: Ollama never reports a layer as complete, so the
  progress of a real pull stopped at 90%.
- **`ollama_project_ensure_models`: the start check from a project's own configuration, in one
  call.** `ollama_project_ensure_models ai-models.env .env || exit $?` reads the project's `.env`
  as data (never sourced: `ollama_env_file_export`), takes the address from the first of
  `OLLAMA_URL`, `OLLAMA_BASE_URL`, `OLLAMA_HOST` (or the names in `OLLAMA_URL_VARS`) that has a
  value, and runs `ollama_endpoint_ensure_models`. `ollama_endpoint_base_url` makes a base URL of
  what projects store: a bare `host:port`, a URL with the API path in it
  (`http://ollama:11434/api/generate`), a URL behind a proxy. 9 is returned for a mistake in the
  project's configuration, so 1 to 3 are always the disk and the memory.
- **`OLLAMA_MODE`: a project says where its models are served.** `local` is an Ollama on this
  machine; `docker` one in a container here: on the host, a compose service's name in `.env`
  is read as this machine at the published port (`OLLAMA_PORT`, `OLLAMA_HOST_PORT`; a port that
  is not one is a mistake, 9), inside a container the name is used as written, and an address
  that is another machine is refused; measured against Docker's disk. `remote` an API on another machine, an Ollama or a hosted one: nothing is measured there,
  nothing is pulled unless asked, the models a remote Ollama lacks are named, and what is not an
  Ollama is passed over. Not set, the address decides (`ollama_endpoint_is_local`). A pull into
  another machine is never checked against this machine: its disk and memory have to be stated,
  and this machine's GPU and free memory are not counted for it.
  In messages an address is named by its scheme, host and port: not with its credentials, and
  not with its path or query, where a proxy may carry a key; the path is removed from what the
  other end said too, since a proxy's 404 echoes the request path. A value that cannot be read as an
  address is named by its variable and not shown.

### Fixed

- **Installing Ollama ran its installer straight from the network as root.**
  `install_dependencies_ai_runner` (`lib/deps.sh`) and `ollama_install_cli` (`lib/ollama.sh`)
  ran `curl -fsSL https://ollama.com/install.sh | sh`: whatever script the server returned,
  unchecked. Both now call `ollama_install`. On macOS they used `brew install ollama/tap/ollama`,
  a tap; it is now Homebrew's own `ollama` formula. A test fails when any library code pipes a
  download into a shell.
- **`ollama_project_ensure_models "" .env` checked nothing and returned 0.** With no models
  file and no `NAME` there is nothing to check, and a start that went on from 0 believed its
  models were there. It is now 9 with what to give. The guide said the names came from `.env`
  in that case; they have to be given.
- **The model menu dropped every namespaced model.** `ollama_prepare_model_menu_cache` left out each
  index entry whose name has a slash, so an index listing `hf.co/org/model` or `user/model` could
  not offer them. They are offered now. The default index is unchanged by this: its generator reads
  `ollama.com/library` only, which has no namespaced models (the module page said otherwise).
- **The model menu, from reviews of that change.**
  - An index that changed kept its old menu for 30 minutes: the cache was reused by age alone. It
    is rebuilt whenever the index is newer, and says which index it was made from, by its
    resolved path, so a cache path shared by two indexes no longer shows one the other's menu,
    and one index spelled two ways (`x.json`, `./x.json`) keeps one. The index itself is left
    untouched when sorting changes nothing; rewritten on every call, it was always the newer.
  - A model with no sizes and a description showed the description as its sizes (`sizes: A
    frontier model ...`; 26 entries of the library's index): the empty column was lost in reading.
  - An index of the `{"models": [...]}` shape passed validation and then failed in the menu, the
    size menu and `ollama_list_models`. All three read both shapes.
  - An entry that is not an object, or has no name, ended the menu with a jq error. It is passed
    over. The size menu answered `latest` for an index jq could not read; that is an error now.
  - A name or a size from the index reaches a command line and the `.env` that
    `ollama_install_model_flow` writes and `load_env` sources, and nothing checked either:
    `x;touch file` as a name ran `touch` at the next `load_env`. Three things close that:
    only what can be a model reference is offered, from the index and from a cache file alike
    (the rule `lib/ollama_endpoint.sh` has, in the C locale, with a test that holds the two
    together); `ollama_update_env` refuses a value with a space, a quote or a shell operator
    in it, or a backslash at its end, and a key that is not a name; and `ollama_pull_model`,
    `ollama_run_model` and the runtime pull, export and run functions hand `ollama` only a
    reference that starts with a letter or a digit and has no space in it.
  - What a caller can notice from that:
    - `ollama_update_env` returns 1, with the reason on stderr, for such a value and for a key
      with a dash or a leading digit; both keys were written before.
    - `ollama_runtime_sync_env_url` still prints an address it could not save, and only the
      address; a warning on stderr says it was not saved.
    - `ollama_pull_model _x` is refused; it was handed to `ollama pull` before. Ollama takes
      names that start with `_` or hold `..`; the menu and `ollama_list_models` leave them out.
  - The current model was preselected only on an exact-case match. Case is ignored now, and of
    names that differ only by case the one written the same way wins.
  - A name that carries its tag (`hf.co/org/model:Q4_K_M`) got the chosen size appended as a
    second tag. It is the whole reference: no size is asked for, and `latest` is recorded as
    its size. `scripts/install_ollama_model.sh` printed such a name with the size as a second
    tag in its last line.
  - `ollama_install_model_flow` ended a caller under `set -u` that had no env file yet
    (`current_model: unbound variable`).
  - `scripts/local_test_bash32.sh` installed no `jq`, so every selector test was skipped under
    bash 3.2 and the run still said it passed.
- **`value=$(get_value ...)` returned the screen and showed nothing.** Its box was drawn on the
  captured stdout: measured with `dialog` 1.3, the caller's variable held 2,235 bytes of screen and
  the terminal stayed empty. It is drawn on the terminal now, through `dialog_capture`.
- **Messages printed where an answer goes.** `get_value`, `select_distro`,
  `select_multiple_distros` and `check_if_dialog_installed` printed "User pressed Cancel.", "No
  distro selected." and "Dialog is not installed." on stdout, so a caller that captured the answer
  got the sentence as the answer. They go to stderr.
- **Five boxes could not be seen by a caller that captured stdout.** The download error box, the
  hub setup's yes/no question and its note when `HUB_UI=dialog` is forced, and the two progress
  gauges (`dialog_download_file` and the model pull): measured with `dialog` 1.3, a captured gauge
  left the terminal empty and 1,502 bytes of screen in the caller's variable. The boxes go through
  `dialog_run`, the gauges through `dialog_gauge`.

- **`PRIVATE_NAMES_ALLOW` did nothing on a machine that has an allowlist file.** The override was
  written without a newline, so its last name joined the next source's first line:
  `PRIVATE_NAMES_ALLOW=widget` plus a file starting with `index` became `widgetindex`, matched
  nothing, and the check refused without a word. Two allowlist files joined the same way when the
  first had no final newline. Each source now ends in its own newline.
- **`.git/private-names-allow` was ignored in a linked worktree.** It was read from the worktree's
  own git directory (`.git/worktrees/<name>`). It is now read from the directory all worktrees
  share; a list in a worktree's own directory still applies there. Outside a repository the check
  no longer looks for `/private-names-allow` at the filesystem root, or offers that path.
- **The pre-push hook passed git's hook variables to the tests it runs.** Git gives a hook
  `GIT_DIR` and related variables, and `GIT_DIR` overrides the current directory: a test that
  creates its own repository acted on the one being pushed. From a linked worktree, where
  `GIT_DIR` is absolute, such tests failed only inside the hook and the push was refused, in this
  library and in every repository that uses the hook. The hook now clears git's repository-local
  variables (`git rev-parse --local-env-vars`) after its own checks and before any test. It keeps
  them when git would otherwise find no repository, another one, or another work tree
  (`git --git-dir=... --work-tree=... push`). `make test` and `tests/private_names_test.sh` clear
  them too, for a run from another hook.
- **`tests/private_names_test.sh` read the machine's own allowlist**, so its override cases failed
  on a machine that has one and passed in CI. It uses an empty configuration directory.

## 2026-09-29 — v0.44.1

### Fixed

- **`./dev scan` audited dependencies only at the repository root.** A repository with its
  projects in `backend/` and `frontend/` got gitleaks alone and `PASS  security scan`. The audits
  now run in each Python and Node project preflight knows (`.preflight` or detection), one summary
  line each; a Python project with only `pyproject.toml` is audited with `pip-audit .`; an audit
  that could not run (missing tool, no manifest, no lockfile) is a `SKIP` with its reason, through
  `ci_security.sh` exiting 3 under preflight (a direct call keeps exit 0). bandit no longer reads a
  project's `.venv`, where it failed on third-party code. The `--quick` pre-push run leaves the
  audits out, with one `SKIP  dependency audits` line: they go to the network on every push.
- **The PowerShell preflight ignored `.preflight`.** `$configured` and `$Configured` are one
  variable in PowerShell, so the list became `$true`; every repository with a `.preflight` threw,
  checked nothing, and reported `all checks passed` with exit 0. `ps/tests/preflight_test.ps1`.
- **The host `npm audit` ran in a login shell** (`bash -lc`), which on Alpine resets `PATH`, so
  the npm just found was "not found" and counted as a finding. It runs in `bash -c`.
- **`make test-bash32` failed on main.** The bash 3.2 image lacked `make`, `rsync`, `zip`, and a
  checksum tool, so `ci_wp_build_test`, `pre_push_shell_repo_test` and the foxguard install cases
  failed for a missing tool. The runner installs them when it can and skips those tests when it
  cannot; the foxguard install cases skip without `shasum` or `openssl`.

## 2026-09-29 — v0.44.0

### Added

- **`./dev scan`**: the secret and dependency scan alone (gitleaks, pip-audit / safety / bandit,
  npm audit), in bash and PowerShell, through the new `preflight.sh --security-only` /
  `preflight.ps1 -SecurityOnly`. No stack is needed; `--docker` uses the pinned images. It fails
  on findings (`ci_security.sh --fail-on-findings`), with gitleaks scanning what git tracks,
  history included, not ignored files such as `.env` or `.venv`, from the repository top so its
  `.gitleaks.toml` and `.gitleaksignore` apply.
- **foxguard in `./dev scan`**: `ci_security.sh` runs the foxguard static-analysis scanner at a
  pinned version (0.14.0). `--install-foxguard` downloads the release binary and refuses it unless
  its SHA-256 matches the one pinned in `lib/ci_defaults.sh` (new `lib/foxguard.sh`). Findings
  count only in a repository with a foxguard config (`.foxguard.yml` or the three other names
  foxguard reads); elsewhere they are reported, since its bash rules flag ordinary lines. A config
  above the repository is ignored. Submodules are excluded. Missing foxguard is a
  `SKIP  foxguard code scan` line in the preflight summary, bash and PowerShell.
  `tests/ci_security_foxguard_test.sh`.
- **`./dev e2e`**: Playwright browser tests, in bash and PowerShell, in every Playwright project (a
  `playwright.config.*` whose `package.json` depends on Playwright, among the files git sees, so
  not in `node_modules`, ignored directories or submodules): installs the browsers (cached;
  `PLAYWRIGHT_BROWSERS` limits them), then runs `playwright test` with any extra arguments.
  Not part of preflight. A missing Playwright install (looked for up to the repository root, so
  a hoisted workspace install counts) is an error that says to run `./dev install`; `project_e2e` / `Project-E2e` replaces the default. `tests/dev_e2e_test.sh`
  covers each path.
- **`./dev stop`**, a new verb in the shared CLI (`templates/dev-cli/cli.sh` and `cli.ps1`):
  stops what `run` started and keeps containers and data. A repository with a compose file at
  its root gets `docker compose -f <file> stop`; `project_stop` / `Project-Stop` replaces that;
  anything else exits 0 saying the verb does not apply. Both shells use the compose plugin,
  then a standalone `docker-compose`, and fail with a clear error when neither exists; a
  failing compose's exit code is returned. `tests/dev_stop_test.sh` covers these paths and
  the help line.

### Fixed

- **The security scan could not fail.** Every check in `ci_security.sh` ended in `|| true`, so a
  committed secret still gave `PASS  security scan`. The pre-push preflight keeps reporting
  without blocking, and now labels it `security scan (report only)`; a host without gitleaks
  gets `SKIP  gitleaks secret scan` in the summary. `npm audit` ran without a `package.json`
  or lockfile and errored; it is skipped with the reason.
- **The PowerShell preflight ran on without a stack.** An if-expression turned an empty list into
  `$null`, and under StrictMode `$null.Count` threw, so `-Stack go` with no Go project, or no
  stack at all, exited 0 instead of 3.
- **`check_private_names.sh` warned on `coverage` in file names.** A commit message naming
  `tests/workflow-coverage.yaml` got "needs a person". `coverage` joins the generic list, and the
  bare warn tier now skips generic names, as its comment always said; `coverage` is the only
  generic name the dictionary flags ambiguous. The qualified form is still refused. The list
  is written twice, in the checker and in `refresh_private_names.sh`, and had drifted; both now
  carry `coverage`, and `tests/private_names_test.sh` fails if they disagree.

- **preflight failed checks that had nothing to check.** A Go module with no packages
  (`"./..." matched no packages`), a `package.json` with no `test` script or npm's placeholder,
  and a clone without pytest or a configured ruff each reported FAIL, so every push was refused.
  pytest collecting no tests failed the same way. The runners now exit 3 with one reason,
  and preflight reports `SKIP  <step> — <reason>`; failing code and failing tests still fail.
  Exit 3 is a SKIP only with that reason, and a test command's own exit 3 (pytest's internal
  error, a test script's) becomes 1, so it can never pass as a skip. A broken `go.mod` or
  `package.json` still fails. The PowerShell preflight ran the runners from a
  `cd` without `--dir`, so a stack in a subdirectory was checked at the repository root (a
  passing `frontend/` test reported FAIL); it now passes `--dir`. `tests/local_test_skip_test.sh`
  covers each case; `docs/usage.md` lists them.

- **`setup-hooks.sh` found the bundled hooks only under `scripts/script-helpers`.** A
  repository that vendors script-helpers elsewhere (`vendor/script-helpers`) got
  "No hooks directory found" and no hooks. It now looks next to itself first, so any
  vendored copy works, a symlinked one and a run from a subdirectory included. A
  repository with only `.githooks/pre-push` still gets the shared hooks, and the shared
  `pre-push` hands over to its own. `tests/setup_hooks_test.sh` covers these, `.githooks`
  precedence and the refusal outside a worktree; `docs/usage.md` gives the order. When
  nothing is found, the error lists each place it looked.

- **A repository name that begins with a dash reached `grep` as options.**
  `drop_allowed` in `check_private_names.sh` called `grep -qix -F "$name"`
  without `--`, so a dictionary entry starting with a dash was read as flags:

  ```
  grep: invalid argument 'j-...' for '--directories'
  grep: invalid option -- 'g'
  ```

  Five of those per run, on every push from a public repository, printed
  between the gate's own output. Nothing was wrongly allowed -- grep's usage
  error is not 0, so the name stayed in the list -- but an override naming one
  of those repositories silently did nothing, and a wall of grep usage errors
  is how somebody learns to stop reading a gate's output.

## 2026-09-27 — v0.43.1

### Fixed

- **A non-numeric `--ttl` or `--limit` silently disabled the check it sets.**
  `find -mtime +abc` errors, prints nothing, and the cache then reads as
  fresh, so `--ttl abc` meant "never refetch" and the log said
  `cached (1 repos, under abcd)`. Both are refused now, with `--ttl 0` still
  accepted.

- **No `HOME` reported a private name that was not there.** Under `set -u` an
  unguarded `$HOME` aborted the script with exit 1, and 1 is this gate's code
  for "a name was found" -- so in a container, a cron job or a systemd unit a
  hook refused the push and blamed a leak. It is exit 2, could-not-check, now.
  Pre-existing; found probing the file this change touches.

- **The "no list yet" message named a path that does not exist in a
  consumer.** It printed `scripts/refresh_private_names.sh`, which is where
  the script lives in this repository and nowhere else: a consumer has it
  under `scripts/script-helpers/` or `vendor/`. The message is only ever read
  by someone who has not set the gate up yet, so it was wrong for everyone who
  needed it. It now prints the real path, relative when it is under the
  working directory, and otherwise with `$HOME` collapsed to `~` the way the
  line above it already prints the list path. This text reaches CI logs and
  pull request bodies, and a home directory in it is a username nobody asked
  to publish.

## 2026-09-26 — v0.43.0

### Added

- **`check_private_names.sh` warns on a bare everyday-word name;
  `--strict-ambiguous` fails on one.** An `ambiguous` name was matched only
  when qualified, so a bare mention passed in silence and the tier meant to
  report it was never populated.

  Scoped to published text. Measured: `--tree` gives 54 hit lines here and 77
  in a consumer repo, nearly all ordinary prose; the commit range that carried
  a real one gives 1. The tree is covered only under `--strict-ambiguous`.

  Default exit codes are unchanged. After a warning the closing line no longer
  says `no private repository is named`.

- **The pull request hook runs strict.** Nothing reads a warning from a hook
  that then allows the call.

- **`refresh_private_names.sh` takes a never-ambiguous list.**
  `PRIVATE_NAMES_NEVER_AMBIGUOUS[_FILE]`, default
  `~/.config/script-helpers/private-names-unambiguous`. A repo named after a
  word nobody writes was flagged and therefore never matched bare.

- **`refresh_private_names.sh --codes <file>` fills the code column.** Two
  columns, `name<TAB>code`, default
  `~/.config/script-helpers/private-names-codes.tsv`. `gh repo list` returns
  names and visibility but no codes, so a refresh wiped every one -- and the
  code is what the gate tells people to cite instead of a name. Deliberately a
  plain file, not an inventory format: this repository is public and builds
  standalone, so it cannot know where the codes come from.

- **`--limit` defaults to 8000, and a full page is refused.** It was 1000, and
  one organization here has 5042 repositories, so the list silently held 950 of
  them: 4000 private repository names that no gate could match. Refreshing with
  this in place took the list from 1499 names to 4847. `gh` gives no way to ask
  whether a page was truncated, so a page that comes back exactly full is
  treated as one.

- **An organization's `*` row is derived, not inherited.** It was carried over
  from the file being replaced, so a machine building its first list got none
  at all and the namespaces themselves matched nothing. Every organization the
  token can see now gets one; your own account does not, because its
  repositories have codes to cite.

- **The first-run message told you to index one owner.** `--owner <you>` leaves
  every organization out, silently. With no arguments it indexes all of them,
  and that is what the message says now.

- **Org-wide `*` rows survive a refresh.** `gh` lists repositories, so it can
  never produce one; all three were dropped on every run, taking their
  `never-name` policy with them.

- **`refresh_private_names.sh --owner X` refuses to shrink the list.** The file
  holds every account; `--owner` takes one. Re-running with a subset replaced
  the lot. Counts alone were not enough -- one refresh lost 59 names and gained
  64, so the total grew while the list got weaker -- so it now also refuses when
  any single namespace loses names or an org-wide row disappears. `--force`
  overrides.

- **`PRE_PUSH_SKIP_TESTS=1` skips the test step and nothing else.** Measured
  across the consumers on this machine, one has a `make test` that needs a
  running docker stack, so it would have been unpushable without
  `git push --no-verify` -- which also skips the private-name check. The
  narrow escape exists so nobody reaches for the wide one, and the refusal
  names it.

- **`pre-push` runs a shell repository's tests (#84).** It detected Node, Go,
  Python, Rust, Flutter, Gradle and PHP, none of which match a repo with no
  manifest file, so it printed `No test runner detected -- skipping` and exited
  0. Both shared libraries here are shell repos: a push with a red suite
  reported success, twice in one afternoon.

  Now, in order: a `Makefile` with a `test` target, `tests/*.bats` when `bats`
  is installed, then `tests/*_test.sh`. A repo with none of those is still
  allowed through.

  Every runner also gained `|| return $?`. `run_tests` is now called as
  `run_tests || rc=$?` so the failure can be reported, and that disables
  `set -e` inside it -- without the explicit propagation a failing `npm test`
  fell through to `return 0` and the push went ahead. That would have been a
  regression for every stack, not just the new branch.

- **The private-name index is discovered, cached per owner, and refreshed in
  the background.** Owners came from whatever you typed on the command line;
  now they come from the token (`gh api user`, `gh api user/orgs`), never from
  the repository you are standing in. On this machine that found a fifth
  account the hand-written list had missed.

  One cache per owner, so a re-index touches what changed:

  | | |
  |---|---|
  | cold, five owners, ~5700 repos | ~60s |
  | everything cached | ~3s |
  | one owner (`--owner X --ttl 0`) | ~5s |

  `--owner X` refreshes that owner and rebuilds from **all** caches, so
  indexing one organization can no longer drop another. TTLs default to 1 day
  for your own account and 14 for an organization.

  Listing moved to GraphQL: the same speed (45.8s against 49s for 5042
  repositories -- 51 sequential pages, not payload) but real pagination, so
  `--limit` and its "exactly full page" heuristic no longer decide anything.
  `--no-graphql` falls back.

  An organization that reports repositories the token cannot list is now named
  in a warning. One here claims 18 and returns none, which is 18 names no gate
  can match.

  `pre-push` refreshes in the background when the list ages past
  `PRIVATE_NAMES_REFRESH_DAYS` (7): never blocking, never failing a push,
  locked so two pushes start one refresh, and `PRIVATE_NAMES_AUTO_REFRESH=false`
  turns it off. No scheduler, because git runs hooks under bash on all three
  platforms.

- **`--check` refetches instead of answering from a cache.** It exists to
  compare the file with GitHub, and it reported `matches GitHub` having asked
  GitHub about one owner in five.

- **A listing that dies part-way is refused, not cached.** Only the output size
  was checked, so `gh api graphql --paginate` failing on page 30 of 51 would
  have cached 3000 of 5042 names as a complete answer.

- **The Claude hook is strict only when it recognized a publishing command.**
  An unparseable command falls back to checking the whole string, and with
  strict ambiguity that blocked ordinary code -- a Python heredoc containing
  `s.index(...)` matched a repository called `index`. A gate that fires on
  correct input gets switched off.

### Changed

- **Internal repositories are cited by code in this file.** `R-765` rather
  than a name, matching the convention the rest of the published text follows.

## 2026-09-26 — v0.42.0

### Added

- **`ci_django.sh --check-command`: schema drift as its own step.** Runs
  `makemigrations --check --dry-run --noinput` between the schema and the tests.

  A model changed without a migration generated for it is invisible to the test
  suite: `migrate` applies the migrations that exist and the tests pass against
  the schema they produce. It breaks a deployment rather than a test. R-765
  E59 calls it "the highest-value new gate in the epic" across the eight
  repositories here with a Postgres driver.

  Its own step, and ordered, so the failure reads `Migrations failed` rather
  than naming whichever test happened to touch the changed model, and the tests
  do not run at all once drift is found.

  **This runs by default, which changes what an existing caller does.** A
  project whose models have drifted from its migrations will start failing --
  at the step that says so. Pass `--check-command ''` to skip it, for a
  repository that generates migrations in CI on purpose.

  The default passes `--noinput`. Without it a renamed field reaches Django's
  `input()` from the autodetector, upstream of both `--check` and `--dry-run`,
  and the step hangs on `Was thing.old_name renamed ...? [y/N]` until the job's
  time limit. A replacement `--check-command` should pass it too.

### Fixed

- **The release workflow runs the CHANGELOG gate.** It ran
  `check_release_version.sh`, which compares the branch, `VERSION` and the
  tags and says nothing about the CHANGELOG. A release branch whose heading
  did not match `VERSION` passed CI, and `release_notes.sh` then fell back to
  the commit range without failing, so the published Release body was a list
  of commit subjects:

  ```
  [INFO] release_notes: 0.42.0 from commits in 0.41.0..HEAD
  * release: 0.42.0
  ```

  `check_changelog_section.sh` already refused exactly that, had tests, and was
  named in `README.md` as the gate for it. Only the `Makefile` and the local
  pre-commit hook ran it; the workflow mentioned it in a comment.

- **`ci_django.sh` names the option for the step that failed.** A step whose
  program is not on PATH said `Pass --test-command ...` whichever step it was,
  from when the tests were the only one likely to miss an interpreter. With the
  drift check running by default the commonest way to see the message is at
  `Migrations`, pointed at a different option:

  ```
  [ERROR] Migrations: 'python' is not on PATH in this machine.
  [ERROR] Pass --test-command 'python3 manage.py test' or run it with --python-image.
  ```

## 2026-09-25 — v0.41.0

### Added

- **`ci_python.sh` can start a database, and carry extra environment.**
  `--db-image` starts one through `lib/ci_stack.sh` and exports the connection
  as `DATABASE_URL` plus the discrete `DB_*` variables; `--env NAME=VALUE` is
  repeatable and is how `FLASK_APP` or anything else reaches the steps.

  **No database is started unless asked for**, and that default came from
  counting rather than from symmetry. Of the six Flask applications in this
  fleet, one uses a database and five do not; their entry points are named
  `web.py`, `app.py`, `web_app.py` and `lesson_web.py`, and Flask has no
  universal CLI like `artisan` or `manage.py`. A runner that started postgres by
  default would have been wrong five times in six.

  Which is also why there is no `ci_flask.sh`. A Flask-specific runner would
  have duplicated this script's install-and-test machinery and differed only by
  exporting `FLASK_APP`, so the framework got an option rather than a script.
  `ci_django.sh` remains separate because Django genuinely has more: `.env`, a
  migration step and `manage.py`.

  In Docker mode the steps join a network with the database and reach it by
  container name; with `--no-docker` the port is published to loopback. Both
  modes get the same environment, passed as `-e` pairs and through `env`
  respectively rather than interpolated into a command string, so a password
  containing a quote cannot break the quoting or run as code.

### Fixed

- **Two messages in `lib/ci_stack.sh` that described something other than what
  happened.** Asking for a database on a machine without docker failed at
  `docker network create`, so the error blamed the network -- a reader would
  chase a networking problem they do not have. It refuses first and names
  docker now.

  And cleanup announced `Removing database container ...` for a container that
  was never created, because a caller sets the name before the start attempt.
  It says nothing unless there is something to remove.

## 2026-09-25 — v0.40.0

### Added

- **`ci_stack_command_program` and `ci_stack_command_available` in
  `lib/ci_stack.sh`.** The step-command probe, as two functions a script can
  call rather than a copy each script keeps. `ci_stack_command_program` answers
  which program a step command would run -- stepping over environment prefixes
  and `env FOO=1`, and declining to guess at a pipeline, chain, subshell,
  redirect or quoted path. `ci_stack_command_available` answers whether it can
  be run, probing **with the workdir as its current directory**.

  They exist because the fix below had to land in two scripts at once, and a
  rule written twice is a rule that drifts: the two copies had already diverged
  on how they treated an environment prefix, and one of those behaviours reached
  a ci-helpers preset. Documented in `docs/modules/ci_stack.md`.

### Fixed

- **A step command naming a path inside the project was refused before it
  ran.** The probe ran `command -v` in the script's own directory, not the
  workdir, so `bin/thing`, `.venv/bin/python` and `vendor/bin/phpunit` were all
  reported as "not on PATH" while the step itself would have `cd`-ed to the
  workdir and run them. A check that fires on correct input is worse than no
  check, because it gets switched off.

  An environment prefix was handled differently in each script, which is how it
  reached a preset: `ci_laravel.sh` skipped the check entirely for anything
  containing `=`, so `FOO=bar definitely-not-real` was accepted; `ci_django.sh`
  read `FOO=bar` as the program name and refused the command outright. The
  second cost a ci-helpers self-test leg a full CI cycle -- the database had
  already started and the migration already run when the test step was refused
  for a program called `EXPECT_DB_NAME=fixture_db`.

  Both now use `ci_stack_command_program` and `ci_stack_command_available` from
  `lib/ci_stack.sh`: one implementation, which steps over environment prefixes,
  declines to guess at a pipeline or a chain, and probes with the workdir as its
  current directory.

  It also declines a quoted program path. Splitting
  `"/opt/my tools/python" manage.py test` on whitespace yields `"/opt/my`, and
  probing that is a bash syntax error -- an unbalanced quote -- which reads as
  "not available" and refuses a command that works. The space is what breaks it;
  a quoted path without one survives either way.

- **`ci_django.sh --python-image` lost every installed package between
  steps.** Each step is its own `docker run --rm`, so `pip install` put packages
  in a container that was then discarded and the next step failed with
  `ModuleNotFoundError` -- after the install step had reported success.
  Composer never had this problem because it writes into the mounted `vendor/`.

  `PIP_TARGET` and `PYTHONPATH` now point at `.ci-python-packages` inside the
  mounted workdir, and it is removed on the way out. Verified with the run that
  first failed: `pip install "psycopg[binary]"` in one container, used by the
  migrate and test containers after it, against a real postgres.

## 2026-09-25 — v0.39.0

### Added

- **`lib/ci_stack.sh`: one copy of the disposable-database machinery.**
  `ci_laravel.sh` and `ci_wp_phpunit.sh` each carried their own
  `start_database` and `cleanup`. The two had drifted far enough that one
  guarded its EXIT trap against inherited subshells and the other did not,
  which removes the caller's database container mid-run. Adding a third and
  fourth copy for Drupal and Django would have made that worse.

  `ci_stack_start_database`, `ci_stack_remove`, `ci_stack_engine_for_image` and
  `ci_stack_default_port` take their inputs as arguments rather than reading a
  caller's variables, so a caller can be read without reading this file.

  `ci_laravel.sh` and `ci_wp_phpunit.sh` move onto it next. They are untouched
  here on purpose: a separate change has their trap lines open, and rebasing one
  onto the other would have meant stacking two pull requests.

- **`ci_django.sh`: a Django project's tests, in CI or on a laptop.** The first
  consumer of `ci_stack`, rather than a module with no caller.

  `ci_python.sh` installs and runs pytest. Django needs two things it has no
  notion of: a database its settings can reach, and the migrations applied
  before the suite runs.

  ```
  [INFO] Starting postgres:16 as django-db-2939605 on the django-net-2939605 network
  [INFO] Database ready after 8s
  [INFO] Schema (python:3.12-slim): python manage.py migrate --noinput
    Applying app.0001_initial... OK
  [INFO] Tests (python:3.12-slim): python manage.py test
    Ran 2 tests  OK  [engine=pgsql]
  [INFO] Removing database container django-db-2939605
  ```

  The connection is exported as environment -- `DATABASE_URL` and the discrete
  `DJANGO_DB_*` variables -- not written into a settings file. A settings module
  that reads `os.environ` works unchanged in both places; one that CI rewrites
  works only where CI rewrote it.

  sqlite is the default, so it is useful with no infrastructure at all, and it
  is a file rather than `:memory:` for the reason `ci_laravel.sh` learned the
  hard way: each step is its own process, and an in-memory database dies with
  the step that migrated it.

### Changed

- **`ci_laravel.sh` and `ci_wp_phpunit.sh` use `lib/ci_stack.sh` instead of
  carrying their own copies.** Both had their own `start_database` and
  `cleanup`, and the two had drifted until only one guarded its EXIT trap --
  the difference between a signalled subshell removing the caller's database
  container mid-run and not. The module shipped with `ci_django.sh` as its first
  consumer; these are the second and third.

  | | before | after |
  |---|---|---|
  | `ci_laravel.sh` | 488 | 424 |
  | `ci_wp_phpunit.sh` | 368 | 328 |
  | `lib/ci_stack.sh` | — | 167, once |

  Neither script now contains `docker run -d`, `docker rm -f`,
  `docker network create`, `mysqladmin ping` or `pg_isready`. Engine inference
  and the default port come from the module too, so `postgres` means 5432 in one
  place rather than four.

  No behaviour change is intended, and the existing suites are the evidence:
  both pass unchanged. Beyond that, run against real containers -- sqlite,
  MySQL with a non-default root password, and postgres -- with the volume count
  identical before and after, and the database container removed even on the run
  that refused for a missing PDO driver.

### Fixed

- **`ci_wp_phpunit_test.sh` asserted through a path that always failed.** Four
  cases passed `--db-wait-seconds 0`, where the readiness loop runs no polls at
  all: the old inline `start_database` fell straight through to "did not become
  ready" and exit 1, and the assertions passed anyway because they read the argv
  `docker run` had already recorded on the way to a guaranteed failure.

  `ci_stack_start_database` refuses 0 outright, which is what exposed it. The
  cases now use 2, and the file records why. `ci_laravel_test.sh` already
  carried this lesson.

- **Every EXIT trap in shipped code is guarded against running in an inherited
  subshell.** A subshell inherits an EXIT trap, and bash runs it there when the
  subshell is signalled. Fourteen traps had no guard, and several of them do
  real damage from a subshell:

  | Script | What the trap does |
  |---|---|
  | `ci_wp_phpunit.sh` | `docker rm -f -v` the database container, and `rm -rf` the WordPress download the run is still reading |
  | `ci_wp_plugin_check.sh`, `ci_pimcore_bundle_check.sh` | `docker compose down -v --remove-orphans` against the caller's stack, volumes included |
  | `lib/ollama.sh` | `rm -f` a log file, installed immediately before `"$@" &` -- a background job inherits it and would delete the file it is writing |
  | `publish_homebrew.sh`, `docs_site.sh`, `check_private_names.sh`, `refresh_private_names.sh`, `git-hooks/pre-push` | `rm -rf` or `rm -f` a working directory |

  This is the same defect that made this repository's own test suite flaky: a
  watchdog `kill` made bash run the inherited `rm -rf "$tmp"` and the suite
  deleted its own working tree. That was fixed in `tests/`; the shipped scripts
  carried it untouched.

  `${BASHPID-$$}` rather than `$BASHPID`: bash 3.2, which macOS ships, does not
  define `BASHPID`, and `$$` is the top-level shell's pid in every subshell, so
  the comparison degrades to always-true there rather than silently disabling
  cleanup.

- **`tests/run_bounded_test.sh` now scans `scripts/`, `lib/` and `bin/`, not
  only `tests/`.** It reported the rule enforced while ten unguarded traps sat
  in shipped code, because it read the practice files and not the shipping
  ones. It also fails when it finds no EXIT traps at all, since a scan that
  matches nothing otherwise reports success having examined nothing.

## 2026-09-25 — v0.38.1

### Fixed

- **`ci_laravel.sh` and `ci_wp_phpunit.sh` left the database's data directory
  behind on every run.** The `mysql` and `postgres` images declare a `VOLUME`,
  so `docker run -d` creates an anonymous volume per container, and `docker rm
  -f` removes the container without it. Seven runs on one laptop left 1.4 GB of
  orphaned MySQL data directories, referenced by nothing and invisible unless
  someone goes looking with `docker volume ls -qf dangling=true`.

  Both now remove with `docker rm -f -v`, which takes anonymous volumes and
  leaves a named one alone. Found by running `ci_laravel.sh` against a real
  application three times; the stub tests could not see it, because a stub
  records the argv it is given rather than what Docker does with it.

## 2026-09-25 — v0.38.0

### Added

- **`ci_laravel.sh --db-root-password`: the MySQL root account is the caller's
  to choose.** It was hard-coded to `root`, so a caller that asked for another
  one got `root` and was told nothing. ci-helpers' `laravel.yml` declares
  `db_root_password` and will forward it here, which is how the gap was found.

  Empty means `MYSQL_ALLOW_EMPTY_PASSWORD=yes`, not an empty
  `MYSQL_ROOT_PASSWORD` -- the image rejects the latter. Either way the failure
  it prevents is remote from its cause: without one of the two the container
  exits during its entrypoint, so what a caller sees is the readiness poll
  timing out after `--db-wait-seconds` with nothing about a password in it.

  postgres ignores the option rather than refusing it, because a preset
  forwards its inputs whatever engine the caller picked.

### Fixed

- **`ci_laravel.sh`: an option written last with no value is an argument error,
  not a bash crash.** Every one of the sixteen read `"$2"` unchecked, so
  `--db-name` at the end of a command line died with
  `ci_laravel.sh: line 82: $2: unbound variable` and exit 1 -- where the
  script's own `EXIT_CODES` promise 2 for a bad argument, and where nothing
  names the option.

  The guard checks that the argument exists, not that it is non-empty: several
  of these options take an empty value on purpose, `--install-command ''` to
  skip the install among them.

### Documentation

- **`ci_laravel.sh`, `ci_wp_build.sh` and `ci_wp_phpunit.sh` in `docs/usage.md`.**
  All three shipped with no entry there, so the only way to find their options
  was to read the script. `make lint-docs` does not catch this: it checks the
  header block inside each script, not whether the manual mentions it.

## 2026-09-25 — v0.37.0

### Added

- **`ci_laravel.sh`: a Laravel application's tests, in CI or on a laptop.** The
  same command in both places, which is the point: a failure on a runner can be
  reproduced without guessing at what CI did differently.

  Laravel needs three things a generic PHP runner does not provide -- a `.env`,
  an `APP_KEY` in it, and a database its config can reach. Without the key every
  test fails with "No application encryption key has been specified", which says
  nothing about the real problem. The script creates `.env` from `.env.testing`
  or `.env.example` when there is none, generates a key only when one is
  missing, and leaves an existing file alone.

  sqlite is the default, so the script is useful with no infrastructure at all.
  It is a file inside the application rather than `:memory:`, because each step
  is its own process -- a separate container when `--php-image` is used -- and
  an in-memory database dies with the step that made it. `migrate` reported
  every migration DONE and the next step answered "Migration table not found".
  The file is named for the run and removed on the way out.

  `--db-image` swaps in a real server:

  ```
  [INFO] Starting mysql:8.0 as laravel-db-875660 on the laravel-net-875660 network
  [INFO] Database ready after 12s
  [INFO] Schema (local/php84-mysql): php artisan migrate --force
    0001_01_01_000000_create_users_table ......................... 152.02ms DONE
  Tests:    2 passed (2 assertions)
  [INFO] Removing database container laravel-db-875660
  ```

  The engine is read from the image name, so `postgres:16` brings `pgsql`,
  `POSTGRES_*` variables and `pg_isready` without the caller saying so twice.

  The database settings are passed as real environment rather than written into
  `.env`: Laravel's `env()` reads the process environment first, so a developer's
  own file survives the run unedited.

  Three refusals are worth naming, because the official `php` images ship
  neither composer nor any database driver, and without either the run dies at
  the first step with exit 127 and a message that names the step rather than the
  cause. `php`, the install command and the PDO driver are each checked in the
  environment the step will actually run in, before anything uses them:

  ```
  [ERROR] Dependencies: 'composer' is not on PATH in php:8.4-cli.
  [ERROR] The official php images ship no composer. Use an image that has it,
  [ERROR] install the dependencies beforehand and pass --install-command '',
  [ERROR] or build one:  FROM php:8.4-cli
  [ERROR]                COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
  ```

  `--env-file` is resolved as given and then relative to the application. It was
  resolved only against the application, so an absolute path was refused with
  "not found" naming a path nobody had passed.

## 2026-09-24 — v0.36.0

### Fixed

- **The test suite deleted its own working tree, intermittently.** Every suite
  ends with `trap 'rm -rf "$tmp"' EXIT`, and nine of them bound a call with a
  watchdog:

  ```
  ( sleep "$secs"; kill -9 "$pid" ) & w=$!
  wait "$pid"; kill "$w"
  ```

  A subshell inherits that trap, and bash runs it there when `kill "$w"`
  arrives as SIGTERM -- so the suite removed `$tmp` while still using it.
  Everything after that failed for unrelated-looking reasons:
  `gradle_assemble release ran ''` in `android_test`, a write to a vanished
  directory in `manifest_test`. About 26 runs in 40 in isolation, 1 in 5 under
  load, which is why a re-run always cleared it.

  Cleanup traps are guarded with `${BASHPID-$$}`, so only the shell that set
  one runs it, and the watchdogs use `kill -9`, which cannot run a trap on any
  bash.

  It is a bash 4+ race. bash 3.2, which macOS ships and which
  `local_test_bash32.sh` runs the suite under, does not run an inherited EXIT
  trap when the subshell is signalled at all: 0 in 20 there against 10 in 20 on
  5.2. So `${BASHPID-$$}` degrading to "always the owner" on 3.2 costs nothing
  -- there is nothing to refuse -- and cleanup still happens there.

  `tests/run_bounded_test.sh` covers it: the mechanism reproduced as a control,
  the guard, and a scan of `tests/` so a new suite copying the old idiom fails.

### Added

- **`ci_wp_build.sh`: the package a plugin ships, built the same way everywhere.**
  What ships is not what is in the repository. A plugin needs its production
  dependencies vendored and its front-end assets built, and everything that
  exists only to develop it left out. Doing that per plugin is how two of them
  end up shipping different things.

  It reads the version from the plugin header, runs `composer install --no-dev`
  and an asset build when there is a `package.json`, stages the tree with rsync
  and writes `<slug>-<version>.zip`:

  ```
  [INFO] Building my-plugin 1.1.0
  [INFO] Production dependencies (php:8.3-cli): composer install --no-dev --optimize-autoloader --prefer-dist
  [INFO] Front-end assets: skipped (no package.json)
  [INFO] No .distignore; excluding: .git .github .gitignore ... composer.lock package-lock.json build
  [INFO] Staged 56 file(s) in /src/build/my-plugin
  [INFO] Wrote /src/build/my-plugin-1.1.0.zip (56K)
  ```

  Excludes come from `.distignore` when the plugin has one, which is what
  WordPress tooling already reads, so a plugin does not learn a new file for
  this. Without one a default list applies and is named in the log, because a
  silent exclusion is worse than a wrong one. `.distignore` replaces that list
  rather than adding to it, except for `.git` and the exclude file itself,
  which are excluded either way: a `.distignore` that forgets `.git` ships the
  repository history inside the plugin, and that is never what was meant.

  What is refused rather than shipped: a staged tree with no PHP file at its
  root, which installs and does nothing because WordPress reads the header from
  a file directly inside the plugin directory; an `--out-dir` that is or
  contains the plugin, a `--slug` that is a path or starts with a dash, and a
  version carrying a path, all of which reach `rm -rf`, `rm -f` or an argument
  position where `zip` reads a name as an option; and a `--zip` value that is
  neither `true` nor `false`, which previously produced no archive and still
  reported success.

  `rsync` and `zip` are checked up front, because a slim PHP image ships
  neither and finding out after the dependency install says only
  `command not found`.

  Symlinks are refused when they leave the plugin or point at nothing, and
  resolved into regular files when they do not. `zip` follows a link and
  stores the target's content, and skips a broken one without a message, so a
  package left as-is is a different plugin from the staged tree it was made
  from -- a link to a file outside the plugin put that file's content in the
  archive. WordPress extracts with `ZipArchive`, which writes a symlink entry
  as a regular file holding the target path, so a package containing symlinks
  is broken there regardless.

  The scan is NUL-delimited: a newline in a file name made `find` print what
  looked like two paths, `readlink` failed on the fragment, and `set -e` ended
  the build with exit 1 and no message while the link that should have been
  refused went unexamined.

  A failing step names itself and keeps the command's exit code:
  `[ERROR] Production dependencies failed (exit 3): composer install ...`.
  Before, `set -e` ended the run on the line that announced the command and
  nothing said it had failed.

  `--php-image` and `--node-image` run the toolchain steps in containers, as the
  invoking user, so a laptop needs neither installed and the build leaves no
  root-owned `vendor/` in the caller's repository.

## 2026-09-23 — v0.35.0

### Added

- **`ci_wp_phpunit.sh`: a WordPress plugin's tests, in CI or on a laptop.** A
  plugin's `tests/bootstrap.php` is written against the WordPress test library,
  which expects `WP_TESTS_DIR` to hold `includes/functions.php` and a
  `wp-tests-config.php` naming a real database. Plugins carry a
  `bin/install-wp-tests.sh` to provide that; this replaces it, so the same
  provisioning runs in both places rather than once in CI and once by hand.

  Library and core come from one `wordpress-develop` tarball, so they cannot
  disagree about the version under test. Those tags are always `X.Y.Z`, so a
  bare minor like `7.1` is resolved to its newest patch: requesting it as a tag
  answers 404 with a message about a missing ref, which says nothing about
  versions.

  `--db-image` starts the database in Docker and removes it on exit.
  `--php-image` runs the tests in a PHP container. With both, nothing is needed
  on the machine but Docker:

  ```
  PHPUnit 9.6.37
  ..                                    2 / 2 (100%)
  OK (2 tests, 2 assertions)
  ```

  That is a real run with no PHP and no MySQL on the host. The two containers
  share a user-defined network and the database is addressed by container name,
  rather than `--network host`, which would only work on Linux. The config
  therefore names the database differently depending on where the tests run;
  writing `127.0.0.1` and then running them in a container points them at the
  container itself.

  `--wp-tests-dir` and `--wp-core-dir` reach `rm -rf`, so they must be absolute
  and `/` and the working directory are refused: `--wp-tests-dir .` would
  otherwise delete the plugin under test. `--skip-provision` refuses to proceed
  when the library it is told to reuse is absent, because reporting success
  over a missing test library is how a green run comes to mean nothing.

  Readiness is polled rather than slept for. A fixed sleep is either too short
  on a loaded machine or wasted time on a fast one.

  Two defects found reviewing it, neither visible on the machine it was written
  on. `"${arr[@]}"` on an empty array is an unbound variable under `set -u` in
  bash 3.2, which macOS ships, and that array is empty whenever `--db-image` is
  used without `--php-image` -- so it would have failed on macOS only. The
  repository's own `${arr[@]+"${arr[@]}"}` idiom fixes it, and the bash 3.2
  gate now covers that path: the earlier cases never reached `start_database`.

  And `--php-image` with a database that is not ours wrote `127.0.0.1` into the
  config, which inside a container is that container. The combination is
  refused with what to pass instead, rather than failing later as a connection
  refused with nothing to say why.

  The test container runs as the invoking user. PHPUnit writes
  `.phpunit.cache` into the working directory, and owned by root it cannot be
  deleted afterwards without Docker -- the same undeletable tree this session
  produced twice by other means. `--docker-user ""` restores the image default
  for an image that needs root to install extensions.

  A third: the database port was published to the host even when the tests run
  in a container and reach it by name. Anything else holding that port then
  failed the whole run with `port is already allocated`, for a port nothing was
  going to use. It is published only for a host run now.

- **`webshot` module and `bin/webshot`: screenshots of a web app and
  HTML-to-PDF, with Playwright.** `webshot_capture <spec.json> <out_dir>` reads a
  list of pages from a JSON spec, logs in once per auth profile (an API token
  written to `localStorage`, or a form filled in), runs clicks and fills, hides
  elements such as dev banners, and saves the viewport, the whole page or one
  element as a PNG, plus a `manifest.json` with sizes and any console errors.
  `webshot_pdf` prints an HTML file to PDF with backgrounds and an optional
  page-number footer. Playwright lives in a venv under
  `~/.cache/nr-webshot`, created by `webshot_ensure`, never in the repository.
  `${VAR}` in URLs, auth profiles and filled-in values is expanded from the
  environment so credentials stay out of spec files; selectors and `eval` code
  are left as written. Exit codes follow the library: 2 for a bad spec, 3 when Playwright
  is missing. `tests/webshot_test.sh` checks arguments and the spec everywhere
  and, where Playwright is installed, renders a fixture page and checks the
  element clip size, the hide rule, an action's effect and a PDF.

## 2026-09-23 — v0.34.0

### Added

- **`ci_wp_plugin_check.sh` takes `--exclude-directories` and `--exclude-files`,
  passed through to `wp plugin check`.** The check runs against whatever is in
  the plugin directory, and for a repository checkout that is more than the
  plugin. `ci-helpers`' `wp-plugin-check.yml` clones this library to
  `.script-helpers` inside the caller's workspace, which is usually the plugin
  source, so every file of it was scanned and `hidden_files` fired once each:

  ```
  without .script-helpers   1 error,   10 files
  with .script-helpers      146 errors, 155 files
  with it, excluded         0 errors,    9 files
  ```

  Measured on a real plugin. The middle row is exactly what that plugin's CI
  reported, so the reproduction is the same defect and not a lookalike.

  Both default to empty: a caller scanning a packaged plugin wants everything
  checked. The flags are built as an array, so an empty value passes no flag at
  all -- `--exclude-files=` with nothing after it makes plugin-check treat the
  empty string as a filename and skip nothing, which reads as working. A test
  asserts both the flag reaching `docker` and its absence when nothing was
  asked for, and both were checked by breaking them.

  Reviewing that test found it asserted `--exclude-directories` only, so the
  `--exclude-files` passthrough could be deleted outright with the suite still
  green. Verified by deleting it. Both flags are asserted separately now, and
  removing either fails.

  `docs/usage.md` gains them on the `--plugin-src .` example, which is the case
  that produces the finding.

  The same review found the negative case could pass vacuously: asserting a
  flag is absent is equally true when the helper died before reaching
  `wp plugin check`, and `[[ -n "$x" ]] && arr+=(...)` under `set -e` is that
  shape. Both cases now assert the run got there, checked by making it exit
  early.

## 2026-09-22 — v0.33.0

### Changed

- **Node default 20-bullseye -> 24-bookworm, Python default 3.11-slim ->
  3.12-slim.** Both were set 2026-01-29 and Node 20 left active LTS since.
  Node 24 is the current LTS line; `node:24` ships no bullseye variant, so the
  base moves to bookworm with it.

  Verified end to end through the helpers, not only by pulling the images:

  ```
  ci_node.sh   --test-cmd 'node --version'    -> v24.21.0     exit 0
  ci_python.sh --test-cmd 'python --version'  -> Python 3.12.14  exit 0
  ```

  A consumer needing the old versions sets `CI_DEFAULT_NODE_VERSION` or
  `CI_DEFAULT_PYTHON_VERSION`, or passes `--version`; both defaults have always
  been overridable and neither helper gained a floor. Node 20 and Python 3.11
  remain supported, they are simply no longer what you get by default.

  Four of the six comments the Docker login-shell audit added, each naming the
  image its helper was measured against, move with the defaults: in
  `ci_node.sh`, `ci_python.sh` and both legs of `ci_security.sh`. The `gradle`
  and `flutter` ones name images this change does not touch. A comment
  recording a measurement against an image the helper no longer uses is worse
  than none: it reads as evidence.

### Fixed

- **`ci_wp_plugin_check.sh` threw away every plugin-check result (#88).**
  `wp plugin check --format=json` does not emit one JSON document. It emits one
  section per file:

  ```
  FILE: includes/foo.php
  [{"line":33,"column":13,"type":"WARNING","code":"...","message":"..."}]
  FILE: includes/bar.php
  [...]
  ```

  The report block read the whole file with `json.loads`, so every run that had
  findings ended with `plugin-check.json is not valid JSON` and exit 5. The
  checks had run and produced results; the helper reported a parse failure
  instead of them. Both the plugin slug and the plugin basename produce this
  format, so no caller could avoid it.

  Second defect in the same block: the whole-document fallback did
  `error_count += len(data)`, counting every entry as an error. On the plugin
  this was reproduced against that is 58 errors where there are 8; the other 50
  are warnings. Entries are now counted by severity, and warnings are reported
  without failing the build.

  Against that plugin the helper now exits 4 with

  ```
  Plugin checks reported 8 error(s), 50 warning(s) across 12 file(s)
  ```

  where it previously exited 5 having parsed nothing.

  `tests/ci_wp_plugin_check_report_test.sh` extracts the report block from the
  script rather than retyping it, and asserts against a fixture of real output
  from a twelve-file plugin, with the names replaced. It also asserts that
  malformed input is still a parse failure: a parser that swallows everything
  would be worse than the bug it replaces.

  Two more found reviewing this change. Parsing sections lazily turned an empty
  `plugin-check.json` into `No plugin-check errors detected` and exit 0, where
  reading the whole file as JSON had exited 5: a checker that produced nothing
  would have read as a clean run. And `out_dir` was only created, never
  cleared, so a run whose check produced no output left the previous run's
  report in place to be parsed and reported as its own. Both now fail, and both
  have a test that was checked by breaking it.

  Two smaller ones from the same review. A section body that is not a list was
  counted by iterating it, so a three-key object reported three errors; it is
  refused by name instead. And a section that failed to parse fell through to
  the whole-document branch, printing a second, misleading message about the
  first line not being JSON; one failure now reports once.

- **`ci_wp_plugin_check.sh` passed WP-CLI an argument it does not have (#81).**
  Four `wp` invocations used `wp --config=<path>`, which WP-CLI refuses before
  running anything:

  ```
  $ wp --config=/tmp/wp-cli.yml core version
  Error: Parameter errors:
   unknown --config parameter
  ```

  The supported mechanism is `WP_CLI_CONFIG_PATH`, which the helper already
  exported on every `docker run` while also passing the argument that broke it.
  Dropping the argument is the whole fix.

  Not every command surfaces it: `wp cli version` accepts `--config` without
  complaint, which is why this survived and why the new smoke test runs
  `wp core version`.

  `tests/ci_wp_plugin_check_test.sh` extracts the payload the helper actually
  ships and runs it in `wordpress:cli`, so editing the helper cannot leave the
  test passing against old text. It also asserts every invocation that writes a
  config file exports the path to it: removing `--config` without that would
  trade a loud failure for a silent one, with WP-CLI quietly using defaults.

  Two defects in that test, both found by CI rather than by reading it. It
  failed the macOS leg, which has no Docker daemon, where the repository's
  convention is to skip; the smoke test is still enforced on the Linux leg,
  which has one. And it matched the expected error with a BRE using `\|`,
  which BSD grep reads literally rather than as alternation, so on macOS the
  assertion could never have matched and would have passed on any output.

- **Every other Docker helper handed the container a login shell too.**
  `ci_go.sh` was fixed alone; this is the audit of the rest. Each was run
  against its real default image on 2026-09-22 and the result recorded:

  | helper | image | survived `-lc` |
  |---|---|---|
  | `ci_node.sh` | `node:20-bullseye` | yes |
  | `ci_python.sh` | `python:3.11-slim` | yes |
  | `ci_gradle.sh` | `gradle:8.7-jdk17` | yes |
  | `ci_flutter.sh` | `ghcr.io/cirruslabs/flutter:3.38.8` | yes |
  | `ci_security.sh` | both of the above | yes |

  None were broken, so nothing was on fire. All are switched to `bash -c`
  anyway: they survived because their toolchains happen to sit in directories
  `/etc/profile` keeps, which is luck, and every one of these helpers takes an
  `--image` override where that luck does not apply. A container already has
  the environment its image set; a login shell there can only replace it.

  The audit's own list was short. It named four helpers, found by grepping for
  the `DOCKER_CMD+=(...)` shape. `ci_security.sh` builds its `docker run` inline
  and carries two more, which that grep could not see. Six call sites, not four.

  `tests/ci_docker_shell_test.sh` now reads the argv handed to `docker` rather
  than the command string, which is what let this survive the first time. It
  checks statically across every `scripts/ci_*.sh`, so a helper added later is
  covered without anyone remembering to add it, and dynamically per helper
  against a `docker` stand-in. An empty recording is a failure, not a pass.

  Reviewing that test found two holes in it. Its static check keyed on the
  literal `DOCKER_CMD`, so a helper assembling its argv under any other array
  name evaded it and the test still reported OK; it now keys on any `DOCKER`
  token. And it grepped for `bash` and for `-c` separately, which passes on an
  argv where the two are unrelated; it now requires `-c` to be the argument
  immediately after `bash`.

- **`ci_go.sh` could not run in Docker mode at all, in any consumer.** Two
  defects in one `docker run`, each hiding the next.

  It passed the command to `bash -lc`. A login shell sources `/etc/profile`,
  which replaces `PATH` with its own default, and the `golang` image keeps the
  toolchain in `/usr/local/go/bin` -- not in that default. Every run exited 127:

  ```
  docker run --rm golang:1.22 bash -c  'go version'  -> go version go1.22.12
  docker run --rm golang:1.22 bash -lc 'go version'  -> bash: go: command not found
  ```

  A container takes its environment from the image, so the login shell had
  nothing to add and one thing to destroy. The host path still uses `-l`, where
  a developer's own profile is what puts `go` on `PATH`.

  Fixing that revealed the second: the container runs as the host user, who has
  no home inside it, so `HOME` is `/` and Go's build cache lands at `/.cache`.

  ```
  failed to initialize build cache at /.cache/go-build: mkdir /.cache: permission denied
  ```

  `GOMODCACHE` had been redirected for this reason years ago; `GOCACHE` was
  missed, so the failure moved rather than went away. Both now point under
  `/tmp`, and both are mounted from the host: the build cache is the one that
  costs time, since compiling the dependency graph is most of a Go lint or test
  run. On a real module here, 13s with a cold build cache against 2s with a warm
  one.

  `tests/ci_go_test.sh` reads the argv handed to `docker`, not just the command
  string, and asserts the shell flag and both cache variables. No test read the
  argv before, which is why a helper that could never work looked fine.

## 2026-09-21 — v0.32.0

### Fixed

- **The check read the dictionary by column position, and the format grew a column.**
  The name list now carries `namespace`, so a positional parser matched namespaces
  instead of repository names — and reported *"no private repository is named"* over
  text that named one. A silent pass is the worst failure this check has. Columns are
  now located by the file's own `# visibility<TAB>namespace<TAB>…` header, which makes
  that particular mistake unrepresentable; a file without one is read as the documented
  v1 order, and a second header cannot redefine the columns (a generator briefly emitted
  two, and the later one shifted every field). Three regression tests pin all of it.

  The same bug was in the `--only-public` lookup, where it was worse than mis-reporting:
  that lookup decides whether the check runs at all, so it would have skipped every
  public repository whose name was not also a namespace.

- **Substring matching is gone; every name matches as a whole token.** Measured against a
  real dictionary of 1,488 names, substring matching produced **508 hits in one public
  repository** — almost all from an organisation repository named `.github`, which is
  GitHub's own convention for org-level files and a string in every workflow path. A
  token is not preceded or followed by a letter or digit, so `/` and `-` are still
  boundaries and a name is still caught inside a path, a URL or a possessive; what stops
  matching is a name inside a longer word. Same subject, zero hits.

- **Matching is two-stage, because one stage is unusably slow at that size.** A fixed-string
  filter first (0.58s over one repository, 86 candidate lines), then the real rule applied
  to the candidates in `awk`. The single-stage form — one `grep -E` with a boundary-anchored
  pattern per name — gives identical answers and took **over two minutes** on the same
  repository, because the cost is compiling 1,488 regexes rather than scanning.

- **`refresh_private_names.sh` no longer guesses whose repositories to list.** It took the
  owner from the current repository's `origin`, so a refresh run inside a third party's
  repository would rebuild the machine-wide dictionary from *their* namespace and silently
  drop your own names from every check. It now requires `--owner` (repeatable) or
  `PRIVATE_NAMES_OWNERS`, and covers any number of namespaces in one file.

- **The dictionary is written atomically, and `0600`.** It ended in `cp`, which truncates
  before writing: a reader in that window got a partial file, and one truncated mid-row
  reads as a short, complete list — the gate exits 0 over a list it never finished. It is
  now written to a temp file *beside* the destination (a rename across filesystems is a
  copy, and not atomic) and renamed, which also removes any need for a lock. It was being
  created at the ambient umask, world-readable on most systems, while listing private
  repositories.

- **The commit-message check read the wrong exit code.** `… | bash "$gate" --stdin` with
  `set -o pipefail` gave the *pipeline's* status: when `git log` failed — a shallow clone,
  or a remote ref never fetched — that was git's 128, the "found something" branch never
  fired, and the check silently did nothing while the push proceeded. The messages now go
  to a file and the gate is called on the file, and a failure to read them says so.

- **A non-numeric age no longer reads as "fresh".** `[[ "$age" -ge 5 ]]` resolves a
  non-numeric operand as a variable name, finds nothing and evaluates 0.

### Changed

- **The dictionary lives in the config directory, not the cache** —
  `${XDG_CONFIG_HOME:-~/.config}/script-helpers/private-names.tsv`. A cache is regenerable
  and disposable; this file may be maintained by hand, and it is the single documented
  location. The machine-level allowlist moves with it.

- **The format is v1 with five columns**: `visibility`, `namespace`, `name`, `code`,
  `flags`. `flags` is space-separated and carries `ambiguous` (also an everyday word),
  `never-name` (no acceptable public reference exists at all — the refusal says to remove
  it rather than offering a code) and `qualified-only` (a bare mention is not a reference;
  only `namespace/name` matches). A row whose `name` is `*` marks the namespace itself.

- **The agent hook now sees a command that is not first on the line.** It
  matched a publishing command only at the start of the shell line, so
  `cd repo && gh pr create --body ...` — the ordinary shape, not an exotic one —
  was never examined. The line is split on `&&`, `||`, `;`, `|` and `&`, and
  each command judged on its own, so a `--repo` belonging to a different command
  cannot be mistaken for the destination either. Its lexer also keeps `#`,
  which a body legitimately contains and which the default would have treated as
  a comment, reading half the text and calling the rest clean.

- **The baseline is gone, rather than fixed.** It existed to absorb the noise
  from names that are also everyday words, and became unnecessary once those
  are matched only as `namespace/name`. It was also wrong while it lasted:
  `--write-baseline` exited 0 with an unambiguous private name present, so the
  command a person runs to clear noise would have reported success over a real
  leak. A feature that now covers nothing invites being used for the one thing
  it must never do — grandfathering a live disclosure — so it was removed.

- **The name list is no longer read with `read`.** `IFS` set to a tab still
  collapses runs of delimiters, because a tab is whitespace, so a row with an
  empty column shifted every later field and could land a name in the wrong
  tier. `awk` splits on tabs without collapsing them.

- **A refusal names a repository by the same rule that matched it.** Attribution
  was a substring test even for the token tier, so it could name a repository
  whose name merely appears inside a longer word — the distinction that tier
  exists to draw.

- **Messages no longer print an absolute home path.** Paths are rendered with
  `$HOME` collapsed to `~`; these end up in CI logs and pasted into issues.

- **A missing `python3` makes the age unknowable, and the check says so.** It
  is what parses the `# generated:` header, so without it the dictionary's age
  cannot be read — which is reported as "could not check" rather than treated
  as fresh.

- **`lib/env.sh` parses a large value in about a second instead of five.**
  bash 3.2 -- the floor this library supports -- is quadratic in
  `${var%pattern}`. Measured on a 40KB value, stripping a trailing carriage
  return cost 4 seconds, the four stray-quote trims 8 seconds between them, and
  cutting a quoted value at its closing quote another 4. None of that work was
  necessary: a glob test and a substring say the same thing for nothing, and the
  one genuinely scanning step -- finding the closing quote -- goes to `awk`,
  whose `index()` is C-level, for values over 2KB. End to end that is 4-5
  seconds down to 0-1.

  The first attempt at this read `awk`'s output through `< <(...)`. Process
  substitution combined with `read` **hangs in a background job under bash 3.2**,
  so the parse never returned -- only from a background caller, only on the old
  shell. A here-document has neither problem.

- **`tests/env_test.sh`'s timeout could expire before any time passed.** It
  counted 50 iterations of `sleep 0.1`, and busybox's `sleep` ignores the
  fraction, so on the bash 3.2 image the whole budget elapsed instantly. It also
  tested liveness with `kill -0`, which **succeeds on a child that has exited
  and not been reaped** -- so a command that finished immediately still looked
  alive. Whether the test passed depended on when the shell happened to reap the
  child, which is what made it come and go. It now blocks on `wait` with a
  watchdog, and the failing direction is exercised: a 30-second command under a
  3-second budget returns the timeout status in 3 seconds.

  This mattered beyond the flake. With the budget honest, the original parser
  fails all three assertions -- the slowness was real, and the test that was
  supposed to catch it had been reporting whatever the scheduler decided.

### Added

- **`scripts/check_private_names.sh` — refuse text that names one of your
  private repositories, before it is published.** A public repository must never
  carry the name of a private one, and not only in its tree: commit messages,
  pull request and issue bodies and review replies all land publicly around it.
  Unlike most mistakes this one cannot be undone — GitHub keeps the edit history
  of every pull request and issue body publicly, and rewriting commits changes
  every tag — so the only version of the fix that works happens before the push.

  **The rule is about what becomes public**, so `--only-public` makes the check
  a no-op in a repository your list marks private: a private repository naming
  another private repository is fine. A repository the list has never heard of
  is checked rather than assumed private, since an unknown repository is most
  likely a new one, and that is exactly where a wrong guess would hide a leak.

  Matching is `grep -iF` and deliberately **not** `-w`: a hyphen is a word
  boundary, so `-w` misses a name inside a longer path or a possessive, which is
  how a name travels in real text. A name flagged `ambiguous` — one that is also
  an ordinary word — must appear as a whole token instead, so `beaconed` stops
  matching while `owner/beacon` still does. Measured on two real public
  repositories that is 8 matches rather than 28, all of them the English word,
  and one line in `.git/private-names-allow` silences them per repository.

  The first version of this instead skipped ambiguous names in the tree
  entirely. That was wrong in the direction that matters: the exemption
  swallowed a real leak — a path naming a private repository, written into the
  gate's own source, which the gate then declared the tree clean of. An
  exemption you cannot see is not a quieter gate, it is a blind one.

  A missing or empty list exits `2`, never `0`. A check that scanned nothing and
  reported success is worse than no check, because the green line is taken as
  evidence. A *stale* list still checks and merely says its age: refusing a push
  because a file is old punishes the wrong thing.

- **`scripts/refresh_private_names.sh` — build that list from your own account.**
  `gh repo list <owner>` into
  `${XDG_CACHE_HOME:-~/.cache}/script-helpers/private-names.tsv`: one file per
  machine, outside every working tree, because a file listing your private
  repositories is precisely what the gate exists to keep out of public ones.
  Exit `3` when `gh` is missing or unauthenticated, distinctly from exit `2`
  when the account has no private repositories — in which case nothing is
  written, rather than leaving a list that would check for nothing.

  This is the only part that touches the network. A check that called GitHub
  would add a round trip to every commit and push to catch an event — a
  repository created, or its visibility changed — that happens deliberately a
  few times a month.

- **Three hooks that call it, covering three different surfaces.** A new
  `commit-msg` hook checks the message: a `pre-commit` hook runs before the
  message exists and cannot see it. The shared `pre-push` hook checks the
  tracked tree and the messages of the commits actually being pushed, reading
  the ref lines from a captured copy since git only offers them once.

  And `scripts/claude-hooks/pretooluse_private_names.sh`, which is not a git
  hook: `gh pr create --body ...` never touches git, so no git hook can see a
  pull request body — the surface where this goes wrong in practice. It is a
  Claude Code `PreToolUse` hook that reads the title, body and message arguments
  of a publishing command and blocks the call before it runs. It inspects only
  the text being published, not the whole command line, so a pull request *into*
  a private repository — where its name belongs — is unaffected. It also refuses
  `--no-verify` on commit and push: an agent has no legitimate reason to skip a
  local gate, and a human at a terminal never sees this hook at all.

- **A name that is also an everyday word is matched only when qualified.** Matching those
  bare produced **50 hits in this repository alone** — prose and identifiers alike — and
  blocked a commit whose only sin was a shell function called `search()`. Requiring
  `namespace/name` takes the same tree to zero, and the coverage given up never existed: a
  bare "search" in English cannot be told from a reference to a repository of that name,
  which is precisely why it fired fifty times. The matcher applies the same rule to names
  of four characters or fewer, names beginning with a dot, and well-known directory names,
  **whatever the dictionary says** — whether a bare mention can be a reference is a
  property of the name, and a generator that forgot to flag a one-character repository
  should not be able to turn this check into noise.

  This removed the need for the baseline that an earlier draft of this change added, so
  the baseline is gone: it existed to absorb exactly those false positives, it now covers
  nothing, and a feature that covers nothing invites being used for the one thing it must
  never do — grandfathering a real private name, which would make a live disclosure
  permanent and quiet. The three overrides remain for genuine false positives.

- **An override, because the check will sometimes be wrong.**
  `PRIVATE_NAMES_ALLOW="term,term"` allows named terms for one run and prints
  which it allowed, so an override is never silent; `.git/private-names-allow`
  does the same per repository and lives inside `.git`, where it cannot be
  committed anywhere; and a file of the same name beside the cached list covers
  every repository on the machine. That last one is not a convenience: a name
  that is also everyday English recurs in prose everywhere, and a gate that must
  be re-appeased in every fresh clone is one somebody eventually removes. `--no-verify` remains
  git's own escape for a human.

  A refusal names only the repositories that actually matched. Printing the
  whole list on every hit would put your entire private inventory into a
  terminal, a CI log or a pasted error — publishing by accident the thing the
  gate exists to keep unpublished.

## 2026-09-19 — v0.31.0

### Fixed

- **This repository could not cut a release candidate.** `release-version-check.yml`
  validated the branch name with its own inline pattern, `^[0-9]+\.[0-9]+\.[0-9]+$`,
  which rejects `release/X.Y.Z-rcN`. Every other definition in the repository
  accepts one — `scripts/check_release_version.sh`, the pre-commit hook,
  `check_release_tag.sh`, `check_changelog_section.sh`, and the version pattern
  ci-helpers tags from. The gate that blocked candidates was the single copy
  that had drifted, and it only surfaced when a candidate was first cut here.

  The workflow now calls `scripts/check_release_version.sh` instead of
  restating the rules, so there is one definition. The script also checks more
  than the inline copy did: that the tag does not already exist, and that an rc
  whose base tag exists is flagged.

- **A malformed release branch asserted nothing and reported success.**
  `check_release_version.sh` put every assertion inside its
  `release/X.Y.Z[-rcN]` match, so `release/oops` fell through the whole script
  and exited 0. The inline workflow copy happened to reject it, so replacing
  that copy would have silently removed the only check on it. A branch that
  announces itself as a release and then does not parse now fails, in CI and in
  the pre-commit hook alike.

### Fixed

- **The `production` branch would have followed a release candidate.** The
  version pattern accepts `release/X.Y.Z-rcN`, and the job that moves
  `production` was gated only on the version being non-empty — so cutting a
  candidate here would have moved the branch onto it. Consumers track that
  branch directly (`git submodule add -b production`), so a candidate would
  have reached every consumer that updated its submodule.

  This is the same defect ci-helpers just fixed for its floating `production`
  tag. That fix does not cover this, because this repository moves the branch
  itself, in its own job, rather than delegating it — so it needed the rule in
  both places. It was found by preparing to cut a candidate here, which no
  release in this repository has ever done.

  A candidate merge now tags and emits a `::notice::` naming the promotion
  branch, leaving `production` where it is.

### Fixed

- **`actions/checkout` was unpinned, on a runtime that is being removed.** All
  five uses across four workflows said `@v4` — a mutable tag, so what actually
  ran was whatever that tag pointed at on the day. `v4` also declares
  `using: node20`, and Node 20 actions are removed as of September 2026.

  Pinned to `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1`
  (`v7.0.1`, `node24`) with a dated comment, matching the convention and the
  exact SHA already in use in ci-helpers.

  The `nikolareljin/ci-helpers/...@production` references are deliberately left
  floating: consumers track that ref by design, and pinning it to a SHA is the
  opposite of what it is for.

- **`scripts/pin_production.sh` could not roll back, and said it had.** Rolling
  `production` back to an earlier tag was documented in two places as a
  supported use. The move was `git merge --ff-only "$TAG"`, and when the target
  is an *ancestor* of `production` that reports `Already up to date` and exits
  `0`. The script pushed nothing of consequence and printed
  `production now points to tag <tag>`. Exit 0, success message, `production`
  untouched — the operator had to notice unaided that the rollback had not
  happened.

  A backward or diverged move is now named rather than silently attempted:

  ```bash
  scripts/pin_production.sh 0.9.0 --allow-rewind
  ```

  Without the flag such a move is **refused**, with a message saying which case
  it is and what to pass. The rewind pushes with
  `--force-with-lease=refs/heads/production:<sha just read>`, so a concurrent
  move by someone else aborts this one instead of being overwritten by it.

  **Release automation never passes `--allow-rewind`.** Rolling `production`
  back is a deliberate act by a person in the repository that needs it, not
  something an unattended release run can decide to do.

  Also here, because the same lines were involved:

  - **The result is read back from the remote before anything claims success.**
    `git push` exiting `0` is not evidence that the branch arrived where it was
    asked to go.
  - **`.github/workflows/auto-tag-release.yml` now calls the script** instead of
    repeating the move inline. The two copies had already drifted into carrying
    the same `--ff-only` defect in two places.
  - **The move no longer touches the working tree.** It is a refspec push, so
    the script no longer runs `git checkout -B production`, which left the
    caller standing on a local `production` branch as a side effect, and no
    longer needs to refuse a dirty tree.
  - **It acts on the repository the caller is standing in**, not on the one the
    script lives in, and says which repository and remote it is about to touch
    before it touches them. Consumers vendor script-helpers as a submodule, so
    resolving the target from the script's own path meant running the vendored
    copy from a consumer repository targeted *script-helpers itself* — which,
    now that `--allow-rewind` can force-move a branch, would have rewound the
    library's own `production` and broken every downstream consumer while
    reporting success. `--repo <path>` overrides.
  - **An option given without a value is a usage error.** `--remote` or
    `--branch` as the last argument hit `shift 2` with one argument left, which
    returns non-zero and, under `set -e`, ended the script with exit 1 and *no
    output whatsoever* — indistinguishable from a deliberate refusal.
  - **A refused move exits `3`**, distinct from `1` (an error) and `2` (bad
    arguments), so a wrapper can tell "this needs a human decision" from
    "something is broken".
  - The move summary labels the pre-move SHA `before` rather than `is now`. On
    the moving path it was printing a stale value in the present tense — the
    same class of defect as the one above.
  - New options `--dry-run`, `--remote`, `--branch`, `--repo`; `main`, `master`
    and `HEAD` are refused as targets.
  - `tests/pin_production_test.sh` covers all of it in 13 cases. **16
    assertions fail against the previous implementation**, including one that
    names the silent no-op directly. Several of those failures are downstream
    of the old implementation checking out `production`, which in the fixture
    predates the script's own commit and so removed the script from the working
    tree mid-run — a vivid demonstration of the side effect this change
    removes. Assertions are on observed state and on the message text, not on
    exit codes alone: a test that checked only the forward move, or only a
    non-zero exit, passes against the bug.

- **An upstream git submodule was detected as a project to lint, test and
  install into.** Sibling detection removed the clause that had been hiding
  them, and the two filters in place did not cover a submodule: `_is_pruned`
  does not name it, and `check-ignore` correctly answers "not ignored" because
  a submodule path is *tracked*.

  One repository began reporting an upstream library as a Python project. Since
  `preflight` is the pre-push hook, that means building a virtualenv **inside
  the submodule working tree** and installing upstream's dependencies, then
  linting and testing code that is not ours — dirtying the superproject, taking
  minutes and failing, so the push is refused on a repository whose own code is
  fine. The predictable response is `--no-verify`, which disarms the gate
  entirely.

  A submodule worktree has `.git` as a *file* rather than a directory, so the
  test needs no subprocess.

- **A Flutter app at the repository root swallowed every Gradle project in the
  tree.** The Flutter/Gradle pass carried the same `"$other" == "."` clause that
  was removed from the same-stack pass — so a standalone `wear/` or
  `automotive/` module was never linted, tested or assembled, and the run still
  reported PASS. A Flutter app owns its own `android/` tree and nothing else.

- **The ignore filter reached one detection loop but not the other.** Podfiles
  were filtered only by `_is_pruned`, so a gitignored stale copy returned as an
  `ios` project — and an `ios` check is an Xcode build, the slowest step in a
  run. This was a regression: before sibling detection was fixed, the buggy
  clause happened to drop it.

- **`"workspaces"` appearing as a value was read as a workspace declaration.**
  The test was a substring `grep`, so `"keywords": ["monorepo", "workspaces"]`
  in a repository with no workspace at all would drop every sibling package
  silently — the exact failure the sibling fix exists to prevent. It is now a
  top-level-key test that reads depth at the key's position, which also handles
  compact single-line JSON. The Cargo equivalent now accepts an indented
  `[workspace]`, which cargo accepts, and ignores the table name inside a
  string.

### Changed

- **`./dev` now detects once per invocation in Flutter repositories too.** The
  previous entry's "five down to one" held only where the repository root was
  *not* a Flutter app. `dev_is_flutter` tested for `pubspec.yaml` first, so at a
  Flutter root it short-circuited, the detector never ran in the parent shell,
  and the first call landed inside a command substitution — the subshell the
  code's own comment warns about — where the cache is discarded. Measured 2
  detections where the entry claimed 1. Asking the detector first makes the
  invariant unconditional; measured at 1 in both repository shapes.

### Fixed

- **`preflight.sh` silently dropped sibling projects, so whole services were
  never checked.** The dedupe pass removes a project that another one builds —
  right for a Cargo workspace member or a package inside an npm workspace. Its
  condition also contained `"$odir" == "."`, which dropped **every** project of
  a stack whenever one of them sat at the repository root, nesting or not.

  Measured across the fleet it affected **twelve repositories**. In the worst
  case a repository with a root `requirements.txt`, a Django admin, a FastAPI
  service and a frontend reported two projects out of four: the admin and the
  API were never linted or tested, and the run reported PASS. Another reported
  one Go module where five exist.

  A project is now dropped only when the outer project's build system genuinely
  builds it — a pnpm or npm workspace root, a Cargo `[workspace]`. Nothing else
  qualifies: a directory merely containing another is not a build relationship,
  and Go modules are independent build units however they nest.

  The distinction matters in both directions. Six of those twelve are real
  workspaces, and simply deleting the faulty clause would have turned one
  repository's single Node check into twenty-one and another's single Rust check
  into nine — running the same tests many times over. The workspace test is
  deliberately loose: it asks whether the outer project declares a workspace at
  all, not whether the inner one matches its globs, because every workspace here
  nests its members, so the looser rule leaves them behaving exactly as before.

  Both directions are asserted: the fixture that reproduces the bug and the
  workspace fixtures that must still collapse. Four of the new cases fail
  against the previous implementation.

- **A directory the repository ignores is no longer detected as a project.**
  Once sibling projects stopped being dropped, a stale copy left beside a real
  one became visible — one repository has a gitignored duplicate of itself
  holding a second `go.mod`. Detection now asks git, and treats every answer
  other than "ignored" as "not ignored", so a missing or failing git detects one
  project too many rather than silently dropping a real one.

### Changed

- **`./dev` detects once per invocation instead of once per question.**
  `dev_projects` was re-running the detector for every caller: `./dev install`
  alone spawned **five** `preflight.sh` subprocesses — `dev_is_flutter`, then
  `dev_has_stack` and `dev_stack_dir` for python and node — to answer one
  question. It is now detected once and cached, measured at five invocations
  down to one.

  The cache required changing the two callers, not just adding the cache.
  `dev_has_stack` piped `dev_projects` into `grep` and `dev_stack_dir` captured
  it in a command substitution — both run it in a subshell, where the cache it
  fills is discarded on exit, so the memoization would have done nothing. They
  now match the cached value in the current shell, which also removes the `grep`
  and `awk` each call used to spawn.

## 2026-09-17 — v0.30.0

### Added

- **A documentation site, built from `docs/` in place.** MkDocs Material renders
  the existing markdown tree — there is no second copy of the content to rot.
  `make docs-serve` for live reload while writing, `make docs-preview` to serve
  the built output, `make docs-check` to validate without a server.

  `preview` and `serve` are deliberately different things. lunr fetches
  `search_index.json` over HTTP, so opening `site/index.html` from a `file://`
  URL gives a site whose search silently finds nothing. Only `preview` — a real
  HTTP server over the built output, through the existing `bin/serve-pages` —
  exercises the link rewriting and the search index the way a visitor does.
  That finally makes `docs/modules/serve.md`'s claim about previewing "a GitHub
  Pages build output" literally true.

- **`mkdocs build --strict` is the link checker.** A moved page, a dead anchor,
  or a new `docs/modules/*.md` that nobody added to the nav all fail the build.
  `make lint-docs` checks that every module is documented; it cannot see the
  nav, so the two gates cover different halves and `AGENTS.md` now says so.

- **A `cloudflare` module, and `./dev deploy cloudflare`.** Deploying a Worker
  needs the same eight steps every time -- prove the credentials, resolve the
  account, build, derive the generated deploy config, compute a version string,
  run wrangler, then check what is actually live -- and every project that has
  done it has written those steps twice: once in a shell script for a laptop
  and once in a CI job. The two copies then drift, and the drift is invisible
  until a release goes out with the wrong version stamped on it.

  `cloudflare_deploy` is the one sequence. `./dev deploy cloudflare` passes its
  options straight through, and a CI job runs the same function as its deploy
  command. Where CI has already decided a value it exports it -- `CF_DEPLOY_VERSION`,
  `CF_DEPLOY_BASE_URL` -- and the matching function returns it verbatim rather
  than computing a second answer. A single run never holds two live definitions.

- **The account id is checked, not assumed.** An empty account id is not an
  error to wrangler: it falls back to resolving the account from the token,
  which is correct for a token scoped to one account and a coin toss otherwise.
  A deploy that lands on the wrong account looks exactly like a deploy that
  worked, so `cloudflare_account_id` fails loudly and names both places it
  looked.

- **The smoke test asserts a version, not a status code.** Reachability proves
  something answers; it does not prove the deploy took effect. Without the
  version assertion a smoke test passes against the previous release, which is
  the one failure it exists to catch -- so a reachability-only run says so in a
  warning rather than reporting a clean pass.

- **A protected environment refuses rather than waits.** `production` asks the
  operator to type its name. With no terminal on stdin it returns `5`
  immediately instead of blocking on a read nobody can answer: an unattended
  job that hangs to its timeout is worse than one that says what it needed.
  `--yes` or `CLOUDFLARE_DEPLOY_YES=1` is the deliberate way past it.

- **Two safety properties, each with a test that fails without them.** A
  value-taking option with nothing after it returns `2` and says which option
  needed a value: `shift 2` when only one positional remains returns non-zero
  and shifts nothing, so the naive parser spun forever — and under
  `set -euo pipefail`, which is what `./dev` runs, died with no message at all.
  And the protected-environment list is read with globbing disabled, so it is
  matched literally; unquoted, a list entry was subject to pathname expansion
  and the same configuration gave different answers depending on what files
  happened to be in the working directory. A safety gate whose behaviour
  depends on the current directory is worse than no gate.

- **`CI_DEFAULT_WRANGLER_VERSION`**, the version handed to `npx` when a project
  has no wrangler of its own. A project with a lockfile gets the version it was
  tested against instead, which is always the better answer; this is the floor
  for projects that have none.

### Fixed

- **`docs/README.md`'s links were broken on GitHub, not only on the site.** Six
  references were written `./docs/installation.md` from inside `docs/`, which
  resolves to `docs/docs/installation.md`. They were plain text rather than
  links, which is the only reason nobody had clicked one and noticed.
- **`docs/api.md` was an index with no links.** All 36 entries are now markdown
  links. That required widening the pattern in `scripts/lint_docs.sh`: the
  original demanded whitespace between the module name and the path, and every
  markdown link form puts `](` there instead — there was no link syntax that
  satisfied it. Both forms are accepted now, and `tests/lint_docs_test.sh`
  pins that, including that the linter still *rejects* non-entries. A linter
  that matches everything is indistinguishable from one that works, right up
  until something ships undocumented.
- **`docs/modules/git_branches.md` linked outside the docs tree** (`../../scripts/…`),
  which a site build cannot resolve. It points at the file on GitHub now.

### Notes

- Cloudflare Pages is reachable as an input combination
  (`--command "pages deploy"`), not as a separate code path. The Workers path is
  the one exercised end to end, and the module doc says so rather than implying
  parity.
- No PowerShell mirror ships for this module. Nothing in the suite enforces
  Bash/PowerShell parity, `ps/lib/` already omits several modules, and a second
  wrangler invocation for a platform nobody deploys Workers from would be two
  implementations of the thing this module exists to stop being two
  implementations.

## 2026-09-15 — v0.29.1

### Fixed
- **`android_package_name` returns the package under `pipefail`.** 0.29.0 read
  the badging dump with `grep -m1`, which exits at the first match while
  `aapt2` is still writing. `aapt2` then died of SIGPIPE, a caller running with
  `pipefail` (the dev-CLI template does) saw the pipeline fail, and the package
  came back empty, so the build-file fallback -- which ignores
  `applicationIdSuffix` -- was used and `./dev deploy` verified the wrong
  package. The whole dump is now read. The test uses a dump long enough to fill
  the pipe buffer, so the failure is deterministic instead of an occasional
  macOS CI failure.

## 2026-09-14 — v0.29.0

A security and correctness pass over the library, the scripts and the dev-CLI
template. No function, script option, environment variable or output format was
removed or renamed. Where a function now refuses input it used to accept, that
input was already producing a wrong or unsafe result; those cases are listed
under **Changed**.

### Security
- **`hub_write_env` can no longer be made to write shell code.** The file it
  writes is sourced by `load_env`, and `HUB_INSTANCE_ID` comes from the remote
  hub's `/v1/service` reply, so a reply of `"instance_id": "i1;touch x"` ran
  that command on the next load. Values went to awk with `-v`, which also turned
  a literal `\n` into a real newline. Values now travel through `ENVIRON`; a
  value made of URL, key, id and path characters is written bare exactly as
  before, anything else is quoted so the shell and dotenv read it literally, and
  a value neither can read the same way is refused. `hub_setup_dialog` does not
  record an `instance_id` outside `[A-Za-z0-9._:-]`. A new env file is created
  `0600`.
- **API keys and signing passwords are kept out of the process list.**
  `hub_check_key` hands the key to curl on stdin (`-K -`), `android_sign` passes
  jarsigner's passwords as `-storepass:env`/`-keypass:env`, and
  `pkg_build_source_package` gives gpg a `0600` passphrase file that is removed
  on every exit. A passphrase containing spaces now works.
- **`publish_homebrew.sh` keeps the tap token out of the clone URL, argv of git
  and the trace.** The token was in `git clone`'s arguments, and a `set -x`
  meant to restore tracing switched it on for the rest of the script. The token
  now reaches git as an HTTP header in git's environment config, sent exactly
  once even when the caller already configured one (a second Authorization
  header is rejected); tracing is paused while the token is read and restored to
  the caller's state. Prefer `HOMEBREW_TAP_TOKEN` over `--tap-token`, which is
  visible in `ps`.
- **`add_to_etc_hosts` validates the hostname and address** (and so do the
  PowerShell `add_hosts_entry`/`remove_hosts_entry`). A newline in either wrote
  a second hosts entry, often through `sudo` or an elevated shell.
- **`build_brew_tarball.sh` never packs `.git`, `.env` files or its own earlier
  tarballs.** Committed templates (`.env.example`, `.sample`, `.template`,
  `.dist`) are still included.
- **`verify_checksum` checks the file it was given.** It ran `-c` over the whole
  list and passed if any entry said OK, including a list that did not mention
  the file.
- **`download_file` fails on an HTTP error** instead of saving the error page as
  the download. It downloads to a temporary file beside the destination, so a
  failed download leaves an existing file untouched, and a successful one over an
  existing file keeps its mode and a symlink.
- **`ollama_update_env` keeps the file's mode and a symlinked `.env`** (a `0600`
  `.env` came back `0644`, and a symlink was replaced by a regular file), matches
  the key literally, and refuses a newline in the key or value.
- **The pre-commit hook's `.env` block reads paths unquoted,** so a `.env` under a
  directory with non-ASCII characters, a tab or a quote is blocked too.

### Fixed
- **`git_branches_merge_state` no longer calls a branch squash-merged when a
  whitespace-only commit landed after the merge.** `git cherry` ignores
  whitespace, so a re-indent (which changes Python or YAML) was treated as
  already on the base and `prune_branches.sh` deleted it. The match is now
  confirmed byte for byte: with `git patch-id --verbatim` on git 2.39+, and by
  hashing normalised patches on older git. Only base commits touching the
  branch's paths are compared, so a repository with a long, binary-heavy history
  is not diffed commit by commit. A match `git cherry` finds but the byte-exact
  check does not confirm is `unknown` (kept), not `unmerged`.
- **`prune_branches.sh --remote --apply` leases every deletion on the tip it
  classified, and refuses to run on refs it did not fetch** (`--no-fetch`, or a
  failed fetch). A branch that gained commits on the remote is kept.
- **`manifest_sync_version` no longer rewrites a vendored submodule's
  `VERSION`.** Anything below a directory with its own `.git`, or below a path
  in `.gitmodules`, is skipped.
- **`manifest_write_version`** writes a pubspec `1.4.0+46` as given instead of
  `1.4.0+46+45`, escapes `&`, `|` and `\` in the version, validates `--build`,
  and warns when a Flutter Gradle file (`flutter.versionName`) has no literal to
  rewrite. `manifest_sync_version` logs when no manifest was found.
- **`android_package_name` returns the package name on current build-tools.**
  It returned the compileSdk codename (`15`, `16`, …), the last `name='…'` on
  the badging line. SDK roots with
  spaces in the path are found.
- **The port checks work under mawk and BSD awk.** They used gawk's
  three-argument `match()`, a syntax error elsewhere, so where the `ss` parser
  was reached (no usable `lsof` or `netstat`, e.g. a non-root check of a root
  listener without net-tools) a port in use was reported free. `fuser` output
  with several PIDs is split, and a port range is refused instead of matching
  every listener.
- **`ollama_prepare_models_index` and `ollama_runtime_type` print only their
  result on stdout.** Progress and warnings were captured as part of the path.
  A failed sort of the index fails instead of leaving a `.tmp` behind.
- **`resolve_env_value`** keeps everything after the first `=` (base64 padding
  and URL query strings were cut), keeps `#` inside quotes and in `ab#cd`, and
  no longer loses `-n`, backslashes or apostrophes.
- **`load_env` leaves `allexport` on when the caller had it on.**
- **`json_escape`** escapes double quotes (it never did) and every control
  character, and prints `-n` and `-e`.
- **`wait_for_service` sees a running service on Compose v2,** which says `Up`,
  not `running`.
- **`changelog_extract`** ignores `##` lines inside fenced code blocks
  (CommonMark fences; an unclosed fence is plain text, so it cannot hide every
  older section) and uses only the first version in a header, skipping a dotted
  date; two-part versions such as `## [1.2]` still match.
- **`version_compare`** reads `08` and `010` as decimal.
- **`publish_homebrew.sh` publishes a formula the tap has never had.** An
  untracked file was invisible to `git diff`, so the first publish reported
  "already up to date".
- **`preflight.sh`** exits 2 on a misspelled stack in `.preflight` (valid lines
  before it used to run and the rest was dropped) and on `--stack` or `--dir`
  with no value, which looped forever; a last `.preflight` line without a
  trailing newline is read.
- **Options with no value no longer hang.** `adb_install_verified`,
  `android_sign`, `android_emulator_start`, the `screencap_*` functions,
  `changelog_new_section`, `manifest_*` and `flutter_build` return 2 when a
  value-taking option is the last argument.
- **Empty arrays under `set -u` on bash 3.2** in `screencap`, `flutter`,
  `run_docker_compose_command` and the `pkg_*` list helpers.
- **The dev-CLI template** keeps an option's value with its flag
  (`./dev preflight --stack ios` no longer takes `ios` as the target), does not
  take a following option as the value (`--stack --help`), and finds nested
  projects under `CI=true`.
- **The pre-commit hook allows `.env.example`, `.env.sample`, `.env.template`
  and `.env.dist`**; real `.env` files are still blocked.
- **`packaging_init.sh` and `render_brew_formula.sh`** substitute values
  literally, so `&` and `\` survive; `render_brew_formula.sh` refuses an empty
  or placeholder `sha256`.
- **`packaging_init.sh` and `render_brew_formula.sh` run on macOS.** Their
  awk values went in with `-v`, which the original awk macOS ships rejects
  for a multi-line value (`newline in string`), and `packaging_init.sh` used
  `date -R`, which BSD `date` does not have. Values now reach awk through
  `ENVIRON`, and the changelog date is formatted explicitly (RFC 2822, UTC,
  C locale).
- **`gen_brew_formula.sh`** puts each `depends_on` on its own line (the formula
  was invalid Ruby with more than one).
- **`ci_python.sh`** joins its Docker steps with `&&`.
- **`android_sign`** removes the decoded keystore when signing fails.
- **`pkg_find_changes_file`** picks the package's own
  `<source>_<version>_source.changes`, refuses another package's `.changes` when
  the source name is known, and refuses to guess between several. The passphrase
  file is also removed on INT/TERM.
- **`gradle_assemble`** capitalizes the variant (in the C locale).
- **`add_hosts_entry` and `remove_hosts_entry` (PowerShell)** require a
  non-blank domain; an empty one removed every aligned hosts line.
- **`python_pick_3`** no longer overwrites the caller's `candidate`.
- **`verify_checksum` with `shasum`** picks the algorithm from the digest length;
  plain `shasum` is SHA-1, so SHA-256/512 lists failed.
- **`hub_check_key`** accepts whitespace before a Content-Type parameter
  (`application/json ; charset=utf-8`).
- **`resolve_env_value`** parses a long quoted value in linear time.

### Changed
- **Inputs that used to produce a wrong result and now return an error:** a
  hub reply without `name` or `version`, or a non-JSON 200 to the key check
  (`hub_setup_dialog` also returns 1 when the env file's directory does not
  exist); a hosts entry with an invalid name or address; a `hub_write_env` value
  that the shell, dotenv and Compose would not read the same way (for example a
  trailing backslash or `${`); a newline in an `ollama_update_env` key or value;
  an invalid port (empty, `0`, above 65535, a range) passed to the port
  functions, which return 1; an invalid `manifest_write_version --build` (2); an
  ambiguous or foreign `.changes` file; `render_brew_formula.sh` without a real
  `sha256`; `download_file` returns curl's error on an HTTP error (for example
  22 on a 404).
- **Scripts that now stop instead of continuing:** `prune_branches.sh --remote
  --apply` exits 1 with `--no-fetch` or after a failed fetch; `preflight.sh`
  exits 2 on a misspelled `.preflight` stack.
- **Different output:** `build_brew_tarball.sh` leaves out `.git`, `.env` and
  `.env.*` other than committed templates, so a tarball built without excludes
  changes (and its sha256); `resolve_env_value` returns the full value where it
  used to truncate (after the last `=`, at a `#`, or through `xargs`);
  `git_branches_merge_state` reports `unknown` instead of `unmerged` for a patch
  that landed apart from whitespace; `./dev` build/install/clean act on nested
  projects under `CI=true`.
- **`flutter.md`** documents the SDK lookup order the code actually uses:
  `PATH`, then `FLUTTER_ROOT`, then `FLUTTER_HOME`.

## 2026-09-12 — v0.28.0

### Fixed
- **`changelog_extract` returned the wrong version's section.** The header match
  was `index(line, want) > 0`, a plain substring test, so asking for `0.2.0`
  selected a `## 2026-09-10 — v10.2.0` header — `10.2.0` contains `0.2.0` — and
  the release notes for one version were silently the body of another. A version
  now has to match whole: the character before it must not be a digit or a dot,
  and the character after it must not be anything a version continues with — a
  digit, a letter, `.`, `-` or `+` — so `0.2.0` also no longer selects a
  `v0.2.0-rc.1` section. Every regex metacharacter in the version is escaped, not
  only the dots, so `1.0.0+build.1` matches its own header. The pattern reaches
  awk through `ENVIRON` rather than `-v`, because `-v` processes escape sequences
  and turned `0\.2\.0` back into `0.2.0` — unescaped, plus a warning on every run.
  `YYYY-MM-DD — vX.Y.Z`, `[X.Y.Z] - YYYY-MM-DD` and a bare version all still
  match.

  Finding a section and extracting it are now one awk pass. They were two
  regexes, and the second only accepted a bare `## X.Y.Z` header because GNU grep
  lets `^` match mid-pattern.

- **`changelog_new_section` skipped a version it was a substring of.** Its "already
  has a section" test was the same substring match, so with a `v10.2.0` section
  present, adding `0.2.0` logged success, returned 0 and wrote nothing. It uses the
  same whole-version rule as `changelog_extract`.

- **The PowerShell mirror had both bugs, and CI could not see them.**
  `ps/lib/changelog.ps1` still matched with `$line.Contains($bare)`, and its
  `changelog_new_section` check had no leading boundary, so `0.2.0` selected and
  was shadowed by `v10.2.0` there too. It now uses the same whole-version rule.
  CI only parsed and imported the PowerShell files, so it now also runs
  `ps/tests/*_test.ps1`; `ps/tests/changelog_test.ps1` fails on the old mirror.

### Added
- **`scripts/release_notes.sh` — one implementation of the release body.**
  The CHANGELOG section for the version if there is one; otherwise the commit
  subjects since the **previous** tag; otherwise, for a first release, the whole
  history.

  The previous tag is found with `git describe --tags --abbrev=0 --exclude
  "$TAG"`, restricted to version-shaped tags, and that `--exclude` is the whole
  point. `ci-helpers` inlined the same generator into three workflows, each
  resolving the start of the range with a bare `git describe --tags --abbrev=0`
  run from a checkout **of the tag being released** — which returns the tag it is
  standing on. The range was always
  `X..X`, always empty, and every release body was the literal
  `* No changes listed.`; nine repositories and four years of releases say so.
  The composite action those three were inlined from took a `since_tag` input and
  did not have the bug. `--exclude` rather than `"$TAG^"`: `^` fails on a tag at a
  root commit and silently follows only the first parent of a merge.

  There is no bare placeholder. When nothing is found the body names the version
  and the source that was consulted, because "this release changed nothing", "the
  range was computed wrongly" and "nobody wrote a changelog entry" must not print
  the same sentence.

  The ways the range could still come out empty or wrong are closed too. Floating
  tags such as `production`, which sit on the release commit, are not taken for
  the previous release. A `vX.Y.Z` tag is used when `--tag` is not given. A
  shallow clone, which `actions/checkout` produces by default, makes the commit
  fallback exit 1 and name `fetch-depth: 0` instead of presenting one commit as a
  first release, and a failing `git log` is an error rather than an empty body.
  `--output` is relative to the caller, not to `--repo`. An option with no value
  or a malformed `--version` returns 2 with a message, in both scripts.

  A CHANGELOG section with no entries is not used as the body; the commits are,
  with a warning. For a final release, pre-release tags are not the previous
  release, so `0.2.0` is described from `0.1.0` rather than from `0.2.0-rc.1`; a
  pre-release is still described from the nearest version tag. A clone with no
  tags other than the release tag lists the whole history with a warning that
  the tags may not have been fetched, instead of calling it a first release.

- **`changelog_has_entries` — a section existing is not a release written up.**
  Returns 0 only when a section body has a line that is neither blank nor a
  heading. The template `changelog_new_section` writes, a header over four empty
  `###` headings, returns 1. That template is what `./dev release X` produces in
  consumer repositories.

- **`scripts/check_changelog_section.sh` — a release must have been written up.**
  On a `release/X.Y.Z` branch, fail when the CHANGELOG has no section for that
  version, or a section with no entries; a no-op anywhere else, so it is safe on
  every pull request. Checked only for existence, the untouched template passed
  and was then published as the release body: four headings and nothing else. Wired into
  `make lint-docs` beside `changelog_check_header`, which only ever inspected the
  newest header and so passed a release branch whose version was never described.

- **`tests/release_notes_test.sh`.** Fixture repositories covering a tag on HEAD
  (the regression, pinned directly), notes generated before the tag exists, the
  changelog winning over the range, a version absent from the changelog falling
  back, the prefix collision in both directions, a first release, an empty result,
  `--output` (including a relative path with `--repo`), floating tags, `v`-prefixed
  tags, a shallow clone, a clone without tags, pre-release tags before a final
  release, an empty template section, a failing `git log` (through a `git` shim,
  since nothing else reaches that branch), malformed arguments, and the gate's
  states including a pre-release section offered for the final version. Each
  guard was reverted in turn and the suite confirmed to fail on it; the `git log`
  guard had survived that until the shim test was added.

## 2026-09-10 — v0.27.0

### Fixed
- **`tests/portability_test.sh` — the portability gate could not see a non-Bash
  script.** Candidate files were filtered with `head -n1 "$f" | grep -q bash`,
  so a script whose first line did not contain the word never reached any check.
  That is exactly the set the shebang check below it exists to catch: `#!/bin/sh`,
  `#!/bin/zsh` and a file with no shebang at all were dropped before it ran, and
  the `shebang is not '#!/usr/bin/env bash'` branch could only ever fire on a
  shebang that already said bash. A gate blind to its own subject reports PASS
  for the case it was written for. Files are now classified by shebang, with a
  `*.sh` name standing in when there is none. The interpreter is compared by
  name rather than by a `*sh` suffix, because `pwsh` ends in one and this
  repository ships a PowerShell library — so do `tclsh` and `wish`. Anything the
  classifier cannot resolve to an interpreter — a bare `#!`, `#!/usr/bin/env`
  with no command, `env` carrying options (`-S`, `-i`, `-u VAR`,
  `--ignore-environment`, an assignment such as `env FOO=bar bash`) — is
  *included* rather than dropped, so the shebang check names it. A file with no
  shebang is included when its name says `.sh` *or* when it lives where the
  entry points live (`bin/`, the git hooks, `templates/dev-cli/dev`), since
  those are collected on purpose and were still being dropped — and the shebang
  check now errors on a file that has none at all, which is what those files
  were being kept for. The same locations are kept when the shebang names
  something else entirely: `templates/dev-cli/dev` as `#!/usr/bin/env python3`
  was dropped before the check that exists to say so. `rbash` counts
  as bash; `#! /bin/sh` with a space after the magic is a shebang, not an empty
  interpreter; and a `.sh` file whose shebang names python or perl is reported
  rather than dropped, since the name and the shebang disagree. Failing toward inspection is the whole point: every narrower
  version of this filter opened a new hole somewhere else. The scanned
  set is unchanged today (114 files) — the defect was latent, and would have
  been paid by whoever added the first `#!/bin/sh` script.

- **`lib/help.sh` — rendering help left a dozen variables in the caller.**
  `get_script_metadata` writes its results with `printf -v "${prefix}_${key}"`,
  which creates a *global* unless some frame already declares the name. Callers
  that pass their own prefix are choosing that; `_help__render` passes a fixed
  `_shlib_help_meta` prefix nobody asked for, so any script calling `show_help`,
  `display_help` or `print_help` silently gained `_shlib_help_meta_name`,
  `_shlib_help_meta_usage` and ten more — plus `line`, from an undeclared loop
  variable in `_help__print_block`. These libraries are sourced into other
  people's scripts, so each of those is a name that can quietly clobber theirs.
  Fixed by declaring the fixed field set `local` one frame above the call:
  bash locals are dynamically scoped, so the assignments land in that frame and
  disappear on return — no cleanup path to forget, and nothing newer than bash
  3.2, with the name list built from `_HELP_META_FIELDS` at both ends so a field
  added later cannot quietly start leaking again. `tests/scope_test.sh` now
  exercises the three renderers, not just the collector, which is why the leak
  survived a test written to catch exactly it.

- **`helpers.sh` — the bash-3 advisory told Linux hosts to use Homebrew.** The
  one-time note printed when the library loads under bash 3.x ended with
  "On macOS: brew install bash" regardless of where it was running, so a
  minimal container or an old enterprise Linux with a dated bash was pointed at
  a tool it does not have. The remedy is chosen by `$OSTYPE` now: Homebrew on
  macOS, the package manager elsewhere.

- **Three runners resolved the library root after `cd`-ing into the project.**
  `local_test_gradle.sh`, `local_test_python.sh` and `local_test_rust.sh` built
  a path from `${BASH_SOURCE[0]}` *after* changing directory. That variable
  holds whatever the caller typed — `scripts/local_test_rust.sh` for the
  documented invocation — so with any `--dir` the lookup went to
  `<project>/scripts/..` and the helper could not be sourced at all
  (`cd: scripts/..: No such file or directory`). Each resolves `SH_ROOT` before
  the first `cd` now.

- **`scripts/preflight.sh --dir <sub>` resolved its own later paths as
  `sub/sub/...`.** `PROJECT_DIR` was kept exactly as given, so after `cd`-ing
  into `sub` every later `"$PROJECT_DIR/$dir"` — the iOS stack's `pubspec.yaml`
  test, `in_dir`, the runner arguments — was built from a relative value that
  no longer meant anything from the new working directory. The runners happened
  to survive because they re-anchor a relative path on the git root; nothing
  else did, so a valid nested project was skipped or failed. `PROJECT_DIR` is
  absolute from the `cd` onward.

- **`scripts/local_test_bash32.sh` — the offline skip map named one test that
  needs git while four others use it.** `needs_for` was kept by hand, so
  `hub_test.sh`, `install_dev_cli_test.sh`, `portability_test.sh`,
  `runner_dir_test.sh` and `adb_wireless_test.sh` ran without git when the
  bootstrap could not reach the network and failed for a missing tool — under
  exactly the name this runner exists to keep off bash 3.2. The requirement is
  read out of each test file now, with comments stripped first so a tool named
  in prose is not mistaken for a dependency — a skipped test is lost coverage,
  the same failure pointed the other way. The hand-written case adds only what
  a scan cannot see: `apt-get`, which no test invokes but `docker_install`
  requires, and an opt-out for the portability gate, which runs git when it is
  there and falls back to `find` when it is not.

- **`scripts/install_dev_cli.sh` — `--shims dev` replaced the entry point with
  a shim that ran itself.** Every compatibility shim delegates to `./dev`, so a
  shim *named* `dev` moved the real entry point to `dev.pre-dev-cli` and wrote
  `exec "$(dirname "$0")/dev" dev "$@"` in its place: an exec loop, with the
  file it needed already moved aside. A name containing a path separator would
  likewise have written outside the repository root. Shim names are now
  validated as a whole list before the first write of any kind — `dev`,
  `dev.ps1`, `scripts`, `.`, `..` and anything with a `/` are refused with exit
  2 — so a rejected invocation leaves the repository exactly as it found it;
  the first version of this check ran after the entry point had already been
  installed. The pre-write pass also refuses a destination that is a symlink
  (`-e` is false for a dangling one, so the write would have followed it and
  created the shim wherever it pointed, outside the repository included), an
  existing directory (`--shims .git` moved `.git` to `.git.pre-dev-cli` and
  replaced it with a file), and the reserved `*.pre-dev-cli` suffix (which
  would have displaced the caller's original backup). The message uses
  `readlink` is called without `--`, the form both GNU and BSD accept; BSD
  `readlink` on macOS is the one that rejects GNU's `--`. The same guard
  covers the installer's own destinations (`dev`, `scripts/cli.sh`, the
  PowerShell counterparts): a dangling symlink at one of those is neither `-f`
  nor `-e`, so `install_file` reached `cp`, which followed it and wrote the
  template outside the repository. The guard walks the parent components too: a
  consumer whose `scripts/` is a symlink out of the tree left
  `scripts/cli.sh` neither a symlink nor a directory, so the check passed and
  the `mkdir -p` and `cp` followed the parent link — measured, the old
  installer exited 0 having written outside the repository.

- **`lib/ios.sh` — a simulator was reported as unbootable moments after being
  booted.** `simctl boot` returns when the boot *starts*; the device then sits
  in `Booting` for several seconds and does not appear in
  `simctl list devices booted` until it reaches `Booted`. `ios_boot_simulator`
  returned at the same moment, so `ios_resolve_device`'s very next lookup found
  nothing and printed "'X' is not a booted simulator" about a simulator it had
  just successfully started — worse on a cold simulator, which is when the
  caller most needed it. It now waits for the state the caller is about to ask
  for (`IOS_BOOT_TIMEOUT`, default 60s). The wait checks the listing's exit
  status before its output, so a `simctl` that breaks after the boot command is
  reported as that rather than as a timeout, and it checks once *at* the
  deadline, so a device that boots on the last second counts. `tests/ios_test.sh`
  models the `Booting` window and the broken listing, and fails without either.
  `IOS_BOOT_TIMEOUT` is validated as a whole number before the loop and refused
  with exit 2: `10s` in an arithmetic test errors on every iteration, so the
  deadline was never reached. All-digit is not sufficient either — bash reads a
  leading zero as octal, so `08` and `09` were the same error — and the value is
  normalised to base 10.

- **`templates/dev-cli/cli.sh` — a relative export-options plist named two
  different files in a nested project.** `./dev deploy ios --release` validates
  `IOS_EXPORT_OPTIONS_PLIST` from the repository root, then hands it to
  `ios_build_release`, which re-checks it after `cd`-ing into the Flutter
  project. In the layout the shared dev CLI assumes — the app under `mobile/`
  or `app/` — those are different directories, so a relative path either died on
  a path that had just validated, or resolved to whichever plist sat inside the
  project and signed with that. The path is now made absolute at the point it is
  validated.

- **`scripts/preflight.sh --dir <sub>` looked for every stack under the git
  root instead of under `<sub>`.** Stack directories are detected relative to
  the directory preflight was pointed at, but the `local_test_*` runners resolve
  `--dir` against `git rev-parse --show-toplevel`, so `preflight --dir sub` in
  a repository reported `Directory not found: <root>/app` for a stack that was
  at `sub/app`. preflight now hands the runners an absolute path, and all seven
  runners (`flutter`, `gradle`, `node`, `python`, `go`, `rust`, `php`) honour
  one as given; a relative `--dir` still means what it always meant. The first
  version of this change updated four of the seven, which would have broken
  every ordinary Flutter, Gradle and PHP preflight with `<root>/<root>/<stack>`;
  caught in review, and each runner is now probed with both forms.

- **`scripts/preflight.sh` — `--quick` reported an iOS build that never ran.**
  `check_ios` already passes `--skip-analyze --skip-test`, because those belong
  to the flutter check for the same directory, so the build *is* the step. Under
  `--quick` it added `--skip-build` as well and still called the result a passed
  "ios build" — `ci_ios.sh` was left running `flutter pub get` and nothing else.
  `--quick` now skips the step and says why.

- **`scripts/preflight.sh` — a Rust project failed the run on unactionable
  advice.** `check_rust` gated on `cargo` being on `PATH`, but
  `local_test_rust.sh` runs against *rustup's* toolchain, because that is what
  CI compiles with. On a machine with a distribution cargo and no rustup it
  refused, advising `--any-cargo` — which preflight had no way to pass on. And
  `cargo` on `PATH` is not a precondition at all in the default case: the runner
  resolves rustup's toolchain before it looks at `PATH`, prepending
  `~/.cargo/bin` itself, so demanding cargo up front turned away a machine the
  runner handles unaided. `cargo` is now required only for `--any-cargo`;
  otherwise the precondition is rustup, and either one missing is a skip naming
  both remedies, the way every other absent toolchain here is handled.
  `PREFLIGHT_RUST_ANY_CARGO=true` turns the skip back into a real check against
  `PATH`'s cargo. rustup being installed with no cargo for the selected toolchain
  (`stable` never added) is the same kind of state and is the same skip, naming
  both remedies — the `rustup toolchain install` to run and the
  `PREFLIGHT_RUST_ANY_CARGO` opt-in — rather than a failed step.

- **`scripts/local_test_bash32.sh` — `--test` ignored the tool-skip rules the
  suite relies on.** The single-test path ran the file directly rather than
  through the runner, so `--test tests/docker_install_test.sh` failed for want
  of `apt-get`, and `--test tests/git_branches_test.sh` failed for want of git
  whenever the bootstrap could not reach the network — reporting a missing tool
  as a bash 3.2 defect, which is what the skip rules exist to prevent. Both
  paths now share one runner, and the path is normalised before the skip lookup
  so `--test ./tests/x.sh` is treated the same as `--test tests/x.sh`. A stopped daemon and a missing image are also
  reported as themselves -- with the command to run, and the documented exit
  code 3 -- instead of surfacing a registry error that reads like the suite is
  broken. `--shell` gets those checks too; it used to reach `docker run`
  directly and answer an unpullable image with `cannot attach stdin to a
  TTY-enabled container`.

## 2026-09-09 — v0.26.0

### Added
- **`lib/rust.sh` — the Rust toolchain a gate compiles with.** CI installs Rust
  through `dtolnay/rust-toolchain@stable`, which is rustup's stable. A
  workstation often also carries a distribution cargo that comes first on
  `PATH` and is years older, and the errors that produces name the lockfile
  rather than the compiler:

      error: lock file version 4 requires `-Znext-lockfile-bump`
      feature `edition2024` is required

  So the search goes to the dependency tree while the toolchain is the
  problem — and a local gate saying "this is what CI would have run" is saying
  something false, which is worse than having no gate.

  `rust_toolchain_ci_uses [toolchain]` puts that rustup toolchain's cargo first —
  `stable` by default, asked for **by name** rather than through `rustup which
  cargo`, which follows a developer's default or override and may be nightly —
  and **says so when that differs from what `PATH` offered**, naming both versions; it refuses with an
  actionable message rather than falling back to the older one silently.
  `rust_toolchain_report` prints the same facts without touching `PATH`.

  Promoted from a consumer that had solved it privately, so every Rust
  repository can have it. Same shape as a snap Flutter resolving `.dart_tool`
  for a project the dev SDK was building.

### Changed
- **`scripts/local_test_rust.sh` resolves the toolchain before it looks for
  cargo.** It previously took whatever `command -v cargo` returned. New
  `--any-cargo` opts out for a repository that genuinely targets the system
  toolchain.

## 2026-09-09 — v0.25.0

### Fixed
- macOS support, which had never worked and which no test could have caught.
  The audit behind this release found three independent problems, none of which
  fails loudly: `/bin/bash` on macOS is 3.2, BSD userland is not GNU userland,
  and the iOS half of this library had no callers.

- **bash 3.2.** The library now runs unchanged on the shell macOS ships. The 13
  `mapfile` calls became the while-read loop already used in `lib/ports.sh`; the
  associative arrays in `lib/ports.sh` and `lib/ollama.sh` became indexed ones,
  which is what they always were in effect; and `get_script_metadata` no longer
  returns its result through a bash 4.3 nameref. That last one mattered most:
  every `--help` path in this library was dead on a stock Mac, with no fallback.

  The `lib/ollama.sh` lookup was keyed by a `printf '%04d'` tag. As an array
  subscript `"0010"` is an arithmetic expression read as **octal**, so model
  selection collided from the tenth model on. It is keyed by the integer now.

  `templates/dev-cli/dev` ran `exec bash`, which resolves bash from `PATH` and
  discards the file's own `#!/usr/bin/env bash`. It now prefers a bash 4+ where
  one exists and falls back to 3.2 where none does. Generated shims delegate to
  `./dev` instead of duplicating that resolver into every consuming repo.

  `helpers.sh` refuses anything older than 3.2 and, on 3.x, prints a one-time
  advisory to stderr — never stdout, and only to a terminal, so it cannot
  corrupt a helper whose output is parsed or fill a CI log.

  Three functions still require bash 4 because they take an associative array
  *from the caller* — `select_distro`, `select_multiple_distros`, `download_iso`.
  They now say so through `require_bash4` rather than returning wrong values.

  A ninth of the same shape sat in a bash regex rather than in grep:
  `[[ $line =~ ^#( |\t)(.*) ]]` in `lib/help.sh`. Bash's ERE has no `\t`
  escape, so a tab-indented script header lost every continuation line and
  rendered no `Parameters:` block at all -- no error, no match, exactly like the
  grep patterns. It is `[[:space:]]` now, one character wide, because the rest
  of a block's indentation is reproduced as written. `portability_test.sh` bans
  `\t` inside `[[ =~ ]]`, and `help_test.sh` carries a tab-indented fixture
  written with printf so no reformatting can quietly make it pass.

- **BSD userland.** Eight `grep` patterns used GNU `\s` or `\b`. BSD grep does
  not reject those; it simply never matches them, so each one silently did
  nothing on macOS. `add_to_etc_hosts` therefore concluded "absent" every time
  and appended a duplicate `/etc/hosts` line on every call, and the docs linter
  reported every function as undocumented, which made `make lint-docs`
  impossible to pass on a Mac. Also fixed: `md5sum` in a test (absent on macOS),
  `base64 -d` (older macOS spells it `-D`, and the failure blamed the caller's
  input), `mktemp --suffix` (whose fallback dropped the extension that ffmpeg's
  `palettegen` infers its format from), and a generated Homebrew wrapper that
  hardcoded `#!/bin/bash` — on the one platform where that is always 3.2.

- **Empty arrays under `set -u`.** bash 3.2 treats `"${arr[@]}"` on an empty
  array as an unbound variable; bash 4.4 made it safe. `scripts/preflight.sh`
  aborted on its own argument parsing, and `scripts/lint_docs.sh` on any module
  with no functions. Both now use the `"${arr[@]+"${arr[@]}"}"` form already
  present elsewhere in this repo, as do the Homebrew packaging scripts, which
  by definition only ever run on a Mac.

- `get_os` matched only `linux-gnu*`, so it returned `unknown` on Alpine
  (`linux-musl`) and Termux (`linux-android`), sending `docker_install`, `deps`
  and `certs` down their do-nothing branches. It now matches any `linux*`, and
  reads `$OSTYPE` defensively so a caller under `set -u` is not aborted.

- Everything released in 0.24.1 is carried forward here, so 0.25.0 is a
  superset of it. `scripts/install_dev_cli.sh` no longer destroys the caller's
  original script when `--shims` runs twice: the backup was an unconditional
  `mv "$dest" "$dest.pre-dev-cli"`, and on a second run `$dest` is the shim the
  previous run wrote, so the move replaced the original -- the only copy -- with
  our generated three-line shim. An existing `.pre-dev-cli` is now kept and the
  current file removed instead, and that removal is guarded on the
  `# Compatibility shim. Use ./dev ...` marker so only a shim this script wrote
  is ever discarded. `rm`, `mv`, `cp` and `chmod` pass `--` before the path, so
  a shim name beginning with a dash cannot be read as an option. Covered by
  `tests/install_dev_cli_test.sh`, whose cases fail on the respective unfixed
  code and which asserts the installer's exit status rather than discarding it.
  That test's shim assertion keys on the `# Compatibility shim. Use ./dev ...`
  marker the installer's own re-run guard greps for, not on `scripts/cli.sh`:
  the shim this release writes delegates to `./dev`, so the original assertion
  passed on 0.24.1 and failed the moment the two changes met.

### Added
- `lib/os.sh`: `is_macos`, `is_linux`, `bash_major`, `bash_at_least` and
  `require_bash4`. The library branched on `get_os` in five modules without ever
  having a predicate for it, and had no bash-version guard anywhere at all.

- `./dev deploy ios --release` requires `IOS_EXPORT_OPTIONS_PLIST`, and says so
  before it starts building. Without a plist `ios_build_release` falls back to
  `flutter build ios --release --no-codesign`, which writes an unsigned `.app`
  and nothing at all under `build/ios/ipa`. The install step globs that
  directory newest-first, so an `.ipa` from an earlier signed build was picked
  up and pushed to the device -- a stale binary installed with every step
  reporting success. Gated by `tests/dev_deploy_ios_test.sh`, which watches the
  build and install steps rather than the exit status, since nothing on that
  path ever returned non-zero.

- `get_script_metadata` refuses an unreadable script file up front, returning 2
  and naming the path. Left to the redirection on its read loop, a missing file
  failed inside `lib/help.sh`, so a caller under `set -e` was aborted with a
  raw "No such file or directory" citing this library and a line number rather
  than the path it passed in. A directory was worse: the redirection succeeds,
  `read` fails without assigning, and the loop condition then aborted on
  `line: unbound variable` under `set -u`. `line` is initialised for that
  reason too. `display_help` already guarded this; `get_script_metadata` is
  public API and is called directly.

- **iOS is reachable.** `lib/ios.sh` and `scripts/ci_ios.sh` were complete,
  correct and called by nothing: `ios_install` and `ios_launch` had no callers,
  `preflight` had no `ios` stack, and `verb_deploy` was hard-wired to `adb`, so
  `./dev deploy ios` silently built and installed an Android APK.

  `deploy`, `run` and `build` now branch on the target word. `deploy ios`
  resolves a booted simulator, builds, installs and launches; `build ios
  --release` goes through `ios_build_release`, so the signed-IPA path is
  reachable from `./dev` for the first time. New: `ios_resolve_device`,
  `ios_resolve_physical_device`, `ios_bundle_id` and `ios_artifact` — the last
  two are what `ios_install` and `ios_launch` needed to be callable at all, and
  the two resolvers exist separately because a debug deploy installs a simulator
  `.app` through simctl while a release deploy installs a signed `.ipa` through
  devicectl onto real hardware. Resolving a simulator for the latter cannot work. `flutter_build` gained
  `--simulator`, because `flutter build ios` targets a physical device and the
  `.app` it produces cannot be installed on a simulator.

  `preflight` gained an `ios` stack, detected from a Flutter project with an
  `ios/` directory or a `Podfile`, which finally gives `ci_ios.sh` a caller. Off
  macOS it reports SKIP with a reason rather than failing. `check_flutter` no
  longer builds an APK unconditionally: without an `android/` directory or an
  Android SDK it skips that step, so preflight on a Mac stops demanding a
  toolchain the repository never asked for.

- The portability gate also refuses an unescaped `*(` in a parameter expansion.
  It is not a bash-4 problem but the same silent shape: `*(` is the extglob
  "zero or more" operator, so `${line##*(}` parses differently in a caller that
  ran `shopt -s extglob` and returns the wrong text with no error to notice.

- `tests/scope_test.sh`: these helpers are sourced into other people's scripts,
  so an undeclared loop variable becomes a global in the caller. The while-read
  loops that replaced `mapfile` introduced exactly that across five modules;
  every affected variable is now declared, and the test asserts a call leaves no
  trace behind.

- `tests/dev_shim_test.sh`, covering which bash the shim selects: it prefers 4+,
  accepts 3.2, and refuses 3.0 and 3.1 rather than committing to an interpreter
  helpers.sh will reject a moment later. The rule is impossible to exercise from
  Linux by hand, where every candidate is bash 5.

- `tests/portability_test.sh`, a blocking static gate for GNU-only utilities and
  bash-4-only syntax. CI has always run shellcheck with `|| true`, so nothing
  here could fail a build; every rule in this gate was verified to fire by
  introducing the construct it bans and watching it fail.

- `scripts/local_test_bash32.sh` and `make test-bash32`: the whole suite under a
  real bash 3.2 in Docker, so the constraint is verifiable from a Linux box.
  Tests whose subject is a missing tool are reported as SKIPPED, because a test
  that fails for want of `git` says nothing about bash 3.2.

- A macOS CI job (`.github/workflows/ci-macos.yml`) running the suite explicitly
  under `/bin/bash`. GitHub's macOS runners also carry a modern bash, so the
  legacy shell has to be named or the job proves nothing. It is path-filtered to
  shell changes: GitHub bills macOS runners at a 10x minute multiplier, and
  the absence of any macOS job is why all of the above stood for 23 releases.

- Tests for `lib/help.sh`, `lib/os.sh`, `lib/hosts.sh` and preflight detection.
  `lib/help.sh` had none, and it is the file this release changes most.

### Changed
- **`get_script_metadata` takes a variable-name prefix, not an associative array.**
  `get_script_metadata ./x.sh meta` now sets `meta_name`, `meta_usage` and so on
  instead of filling `meta[...]` through a nameref. Callers of `show_help`,
  `print_help` and `display_help` are unaffected, and their output is unchanged.
  Only direct callers of `get_script_metadata` need to move from `${meta[usage]}`
  to `$meta_usage`. It returns `2` when the prefix is missing or is not a valid
  shell variable name, rather than emitting one `printf` error per field and
  leaving the caller half-populated state to diagnose. Its arguments, and
  `add_to_etc_hosts`', are defaulted rather than bare: under `set -u` a bare
  `"$2"` aborts the caller on the expansion itself, before the function can
  return the error code it documents.

- `add_to_etc_hosts` compares whitespace-separated tokens exactly instead of
  interpolating the domain into a `grep` pattern, and skips comment lines. A
  hostname carries its own dots into a regex, where `.` matches any character,
  so `demo.local` was "found" in a file holding only `demoXlocal` and the real
  entry was then never added. It also honours `HOSTS_FILE` and writes directly
  when the file is writable, falling back to `sudo tee`. The presence test was wrong on macOS and
  nothing could demonstrate it, because exercising it meant editing the real
  `/etc/hosts` as root.

- `Makefile` uses the `bash` on `PATH` rather than `/bin/bash`, which on macOS is
  3.2 whatever the developer has installed. Bash 3.2 coverage is now an explicit
  target rather than an accident of platform.

- preflight's "tool is not installed" skips name a platform-appropriate fix, so a
  Mac is no longer told to run `apt install`.

## 2026-09-08 — v0.24.1

### Fixed
- `scripts/install_dev_cli.sh` no longer destroys the original script when
  `--shims` is run twice. The backup was an unconditional
  `mv "$dest" "$dest.pre-dev-cli"`, but on a second run `$dest` is the shim the
  previous run wrote, so the move replaced the caller's original — the only
  copy of it — with our generated three-line shim. An existing
  `.pre-dev-cli` backup is now kept and the current file removed instead.

  That removal is guarded: only a shim this script wrote is discarded, matched
  on its `# Compatibility shim. Use ./dev ...` marker. If `.pre-dev-cli` exists
  for some other reason and the root file is a real script, the backup slot
  that would have saved it is already taken, so there is no move that does not
  lose a file -- the shim is skipped with a warning and both files are left
  alone. `rm`, `mv`, `cp` and `chmod` now also pass `--` before the path, so a
  shim name that begins with a dash cannot be read as an option. Covered by
  `tests/install_dev_cli_test.sh`, whose cases fail on the respective unfixed
  code and which asserts the installer's exit status rather than discarding it.

## 2026-09-02 — v0.24.0

### Added
- `lib/git_branches.sh` and `scripts/prune_branches.sh`: branch maintenance that
  any repository vendoring these helpers can run. `git branch --merged` only sees
  merges that produced a merge commit, so a repository that squash-merges
  accumulates branches it will never list and people delete by hand. The
  squash case is detected by rebuilding the commit a squash merge would have
  produced and asking `git cherry` whether that patch is already upstream.

  The costly mistake is the other one: a branch whose work landed and which
  then received new commits still has something to lose. Both tests look at
  the branch tip as it stands, so a commit added after the merge fails both —
  the protection falls out of the check rather than being a rule to remember.
  It is a dry run by default, refuses the base branch, the current branch, a
  branch checked out in another worktree, protected names including
  `release/*`, and anything holding commits its upstream does not. `--base`
  accepts `main`, `origin/main` or a full ref and normalises before comparing,
  because an un-normalised base matches no local branch and stops being
  recognised as the base. The squash probe carries its own throwaway identity:
  `git commit-tree` refuses to run without one, and where there is none the
  probe would fail silently and report every squash-merged branch as unmerged.
  A probe that cannot run now reports `unknown` rather than `unmerged` — both
  keep the branch, but only one of them means the question was answered.
- `tests/git_branches_test.sh`: a fixture repository covering merge-commit,
  squash, never-merged and unrelated histories — and the case the file exists
  for, a branch squash-merged and then committed to again, which must survive.

### Changed
- `scripts/git-hooks/pre-push` returns immediately when a push contains only
  ref deletions. There are no new commits for a test suite to have an opinion
  about, and running one is the kind of latency that teaches people to reach
  for `--no-verify` — pruning three merged branches otherwise ran the full
  gate three times. Skipped only when every ref in the push is a deletion.
- Comments and module docs name `iso-forge` rather than `burn-iso`, following the
  rename of the repository these helpers were first written for. No behavior changed.

## 2026-08-22 — v0.23.0

- Added: `lib/hub.sh`, corpus-hub setup for capture clients. Every client of
  the corpus hub was told to reach it at a typed `HUB_URL` and nothing
  checked the key, told anyone the hub was behind, or made a hub exist on a
  fresh machine beyond printing "clone the other repository". One module
  both clients import: `hub_setup_dialog` asks whether the hub is **local**
  (clone it when absent and run the hub's own `./start --configure-superuser`
  and `./install-service` -- never compose) or **remote** (URL and key),
  proves the answer (`hub_probe` on `/v1/service`; `hub_check_key` on an
  authenticated read, where a 401 is reported as a wrong key and not as a
  missing hub), and writes `HUB_MODE`, `HUB_URL`, `HUB_API_KEY` and the hub's
  `HUB_INSTANCE_ID` with an in-place, symlink-safe `hub_write_env`.
  `hub_offer_update` compares the running version with the newest tag and,
  to a person and in local mode only, offers to exec the hub's own
  `./update`. Three renderers behind one set of prompts: `dialog` when
  installed on a terminal, plain `read -p` otherwise, and no prompt at all
  without a terminal -- a systemd unit or CI run fails naming the variable it
  wanted instead of waiting on a read forever. The clone URL is an argument;
  the library names no repository. `tests/hub_test.sh` runs it against a
  fake hub and stubbed hub scripts.

## 2026-08-09 — v0.22.0

- Added: wireless-adb helpers in `lib/adb.sh`. A phone on the desk is not always
  a phone on a cable, and `adb connect` has three sharp edges that every project
  rediscovers separately — tcpip mode is lost on reboot and the failure looks
  identical to a wrong address; Android 11+ "Wireless debugging" allocates a
  random port per session so a hard-coded 5555 quietly stops working; and
  `adb connect` exits 0 on a bare TCP handshake, so success is not evidence a
  device is usable.
  The address comes from `DEV_DEVICE` — the existing dev-cli convention for
  which device, and what `--device` sets, so one variable covers both which
  device and where to connect; a USB serial there has no colon and is correctly
  not treated as an address. `ANDROID_DEVICE_IP` / `_PORT` stay supported as an
  explicit split form.
  `adb_wireless_addr`, `adb_wireless_attached`, `adb_wireless_connect`,
  `adb_wireless_disconnect`, `adb_wireless_enable`, `adb_wireless_setup`,
  `adb_wireless_write_env` and `adb_wireless_recovery_hint`.
  `adb_wireless_connect` confirms against `adb devices` rather than trusting the
  exit status, and treats `offline` / `unauthorized` as not attached.
  `adb_wireless_setup` does the whole cable-to-wireless handover in one call and
  prints the address for a caller to store; `adb_wireless_write_env` upserts it
  into a gitignored env file as `DEV_DEVICE` without disturbing anything else
  in that file.
- Security: `adb_wireless_write_env` validates the host and port before writing.
  An env file is SOURCED by the shell that reads it, so whatever lands in it is
  executed. A newline in the value injected an extra line —
  `adb_wireless_write_env .env "$(printf '203.0.113.1\nFOO=$(id)')"` wrote a
  literal `FOO=$(id)` line, and sourcing ran it. The value is not always
  hand-typed: `adb_wireless_setup` takes it from `adb shell ip ...`, i.e. from
  whatever the attached device prints. Validation is at the sink, so every
  caller is covered. `adb_wireless_valid_host` / `adb_wireless_valid_port` are
  exported for callers that want to check earlier.
- Added: `scripts/check_no_private_ips.sh`. Wireless adb makes a device's LAN
  address part of daily work, and it then wants to end up in a README, a test
  fixture or a CI file. This fails on any RFC 1918 literal in a **tracked** file.
  Boundaries are spelled `(^|[^0-9.])` rather than `\b`, which is a GNU/PCRE
  extension and not POSIX ERE — under BSD grep the pattern would quietly match
  nothing and the gate would report success while checking for nothing at all.
  It scans tracked files and ignores untracked and gitignored files, so the env
  file the address is supposed to live in is never flagged — a gate that fired
  there would only teach people to skip it. RFC 5737 documentation ranges,
  loopback and `.local` names are allowed, because those are what a tracked
  example should use.

## 2026-08-09 — v0.21.0

- Fixed: `CHANGELOG.md`'s release headers did not match the format this library
  itself defines and checks. `lib/changelog.sh` exists because `ci-helpers`
  extracts release notes by finding a `## YYYY-MM-DD — vX.Y.Z` heading and
  silently falls back to an auto-generated commit list when it cannot — and
  every heading in this file was `## [X.Y.Z] - YYYY-MM-DD`, so every release
  published here has been getting the fallback. The twenty existing headings
  are converted and `make lint-docs` now runs `changelog_check_header`, since
  nothing ran it, which is how a checker shipped by this repository came to be
  failing on this repository.

- Changed: comments and examples now describe what a helper does rather than
  naming the project a convention was taken from. Several compatibility
  shims were labelled with the name of the codebase whose call shape they
  match, and one example invocation and one changelog line named specific
  projects. None of it was load-bearing — no code read those names — and a
  reader of this repository learns more from "takes a single combined command
  string" than from the name of a codebase they cannot see. This library is
  meant to be self-contained and readable on its own terms.

## 2026-07-31 — v0.20.0
- Fixed: `local_test_python.sh` ran only pytest, while `preflight` labelled the step "lint + test". A repo that moved its CI local therefore lost its Python lint gate without a word about it — the shape of failure this family exists to prevent. It now runs `ruff check .` whenever the project configures ruff (`[tool.ruff]` in `pyproject.toml`, or `ruff.toml`/`.ruff.toml`), and treats configured-but-not-installed as a failure rather than a skip: a gate the project declared and that never ran must not report green. A full (non-`--quick`) run installs ruff first.
- Fixed: `templates/dev-cli/cli.sh` `verb_install` did not configure git hooks. In a repo that has deleted its build workflows the `pre-push` hook is the only remaining gate, and `core.hooksPath` lives in the untracked `.git/config` — so every clone but the one the migration was done on had no gate at all. `install` now runs `setup-hooks.sh`, in both shells.
- Fixed: `templates/dev-cli/cli.sh` `verb_install` ran `python3 -m pip install -r requirements.txt` against the system interpreter, which a PEP 668 host refuses outright, aborting `./dev install`. It now resolves the same project-local `.venv` that `local_test_python.sh` uses, and installs the `dev` extra so preflight's tools are present.
- Fixed: `dev_stack_dir` returned success with empty output when a stack was absent — awk exits 0 when it matches nothing — so the `|| echo .` fallback at every call site was dead code and an empty directory reached `android_build`/`flutter_build`. It now returns 1.
- Fixed: `--device` / `--user` as the final argument killed `./dev` silently. `shift 2` with one argument left returns non-zero and `set -e` ended the process before the validation below could name the missing value. Both options now check for an operand first.
- Fixed: `templates/dev-cli/cli.ps1` could throw before doing anything. `[string[]]$Rest` is `$null` rather than an empty array when nothing follows the verb, and `Set-StrictMode -Version Latest` makes `$Rest.Count` a terminating error. Also `Verb-Devices` referenced `$IsMacOS`, which does not exist in Windows PowerShell 5.1 (same StrictMode rule), and imported an `ios` module that has no PowerShell implementation — a hard error on macOS instead of the "no simulators" notice it intended. All three are guarded, and PowerShell `Verb-Install` gained the python/node parity the Bash verb already had.
- Added: PowerShell parity for the Windows story. `ps/lib/docker_install.ps1` mirrors the Bash module function-for-function (`install_docker`, `ensure_docker`, `docker_ready`, `docker_install_status`, `docker_report_state`, `docker_start_daemon`, `wait_for_docker_daemon`), with switch parameters (`-Yes`, `-DryRun`, `-NoStart`, `-TimeoutSec`) in place of the flags and identical exit codes. Plus `ps/scripts/install_docker.ps1`, the counterpart to `bin/install-docker`. Windows is the primary target — Docker Desktop is the mechanism there, not a convenience — so it gets full support (`winget` → Chocolatey → official installer, TLS 1.2 forced for Windows PowerShell 5.1, `$ProgressPreference` silenced so the download is not ~10× slower, and a non-elevated warning rather than an opaque UAC failure). macOS is Homebrew-cask only and Linux defers to the Bash module by design, rather than maintaining two implementations of package-manager detection and the `docker` group.
- Added: `ps/lib/serve.ps1` and `ps/lib/svg.ps1` — PowerShell counterparts for the modules added in 0.17.0 and 0.18.0, which shipped Bash-only. `serve_static_site` uses `TcpClient` for the free-port probe (`Get-NetTCPConnection` is Windows-only) and keeps the same python3 → python → `npx http-server` preference and return codes. `svg_rasterizer` prefers `magick` over the legacy `convert` on Windows and refuses to match `convert.exe` from the system directory — that is the FAT-to-NTFS conversion utility, not ImageMagick.
- Fixed: `ps/scripts/tag_release.ps1` could not be parsed, so the script was unusable. `"Invalid version in $File: $version"` parses `$File:` as a scoped variable reference (the `$env:PATH` form); it needs `${File}`. Pre-existing on `main`.
- Added: a `powershell` CI job that parses every `ps/**/*.ps1` and imports every module. PowerShell had never been built or linted in CI, which is how the `tag_release.ps1` syntax error shipped unnoticed. The Bash `lint-and-examples` job now also runs `make test`, which it previously did not.
- Note: `ios` remains Bash-only on purpose. It drives Xcode, `xcrun` and `simctl`, which exist only on macOS; the Bash module already no-ops elsewhere via its `ios_available` gate, so a PowerShell mirror would be a file full of stubs. `ollama` and `package_publish` are also still Bash-only, but predate this change and were left alone.

- Added: `docker_install` module (`lib/docker_install.sh`) — gets Docker onto a bare machine, so a project bootstrap can go from nothing to a working `docker compose` without sending the operator off to read platform-specific install docs. Companion to `docker`, which assumes Docker already exists. Installs Docker Engine + the compose v2 plugin on Linux (Docker's official `apt`/`dnf`/`yum` repositories; distribution packages on openSUSE and Arch), Docker Desktop on macOS (Homebrew cask, else the official `.dmg` for the detected CPU) and on Windows (`winget` → Chocolatey → official silent installer, from Git Bash/MSYS2), and detects WSL explicitly, explaining Docker Desktop-with-integration versus Engine-in-distro before installing either. Detection helpers (`docker_cli_installed`, `docker_daemon_running`, `docker_compose_v2_available`, `docker_ready`, `docker_install_status`, `docker_report_state`), the installer (`install_docker`, `ensure_docker`), and the reusable pieces (`docker_start_daemon`, `docker_add_user_to_group`, `wait_for_docker_daemon`). Plus a CLI wrapper `bin/install-docker` (adds `--check`) and `tests/docker_install_test.sh`, which is detection- and dry-run-only so `make test` never installs anything.

  Behaviour worth knowing: `install_docker` is **idempotent** — a working Docker returns 0 having changed nothing. When the CLI exists but the daemon does not answer it **starts what is already installed** before considering an install, because a closed Docker Desktop is the common case and reinstalling is the wrong fix. It prints its plan and asks before modifying the system (`--yes` skips, `--dry-run` shows without doing, `--no-start` and `--no-group` narrow the scope). Exit `3` means installed-but-daemon-not-up, which on Linux is almost always the `docker` group change not applying to the current shell — the module says so rather than leaving the caller guessing. Apt derivatives are mapped onto their upstream (Mint/Pop!_OS/neon/Zorin/elementary → `ubuntu`, Raspbian/Kali/Parrot → `debian`) and the repository line prefers `UBUNTU_CODENAME` over `VERSION_CODENAME`, since the latter is the derivative's own release name and 404s against Docker's repository.
- Added: `android` module (`lib/android.sh`) — the build side of Android, counterpart to `adb`, which owns everything that happens on an already-running device. SDK discovery (`android_sdk_root`, `android_available`, `android_sdk_tool`, searching the SDK's several layouts and versioned `build-tools` newest-first), bootstrap (`android_ensure_sdk` accepting licenses and installing platform-tools/platform/build-tools), building (`android_gradlew`, `android_build` — one spelling of the debug/release toggle where consuming repos had four, and `android_artifact`, which distinguishes "not built yet" from "built and here it is"), signing (`android_sign` via `apksigner` or `jarsigner`, with the keystore from a file or base64-decoded out of an environment variable, and an opt-in `--allow-unsigned` debug-signed fallback so a local build proceeds without release credentials), and emulators (`android_avd_list`, `android_avd_create`, `android_emulator_start` waiting on boot completion, `android_emulator_stop`). Loads the `gradle` and `adb` modules itself, so `shlib_import android` is sufficient.
- Added: `flutter` module (`lib/flutter.sh`) — `flutter_resolve_sdk` finds Flutter in the places a non-interactive shell's PATH misses (a snap, a tarball under `$HOME`, fvm), which consuming repos had solved by pasting the same candidate-path loop into every script that needed it. Plus `flutter_available`, `flutter_run_cmd` (the single point where SDK resolution lives), `flutter_pub_get`, `flutter_analyze`, `flutter_format_check`, `flutter_test`, `flutter_build` (defaulting to `--release`, since a mode-less Flutter build is a debug build and that is rarely what a build function's caller means), `flutter_devices` (with a `jq`-free fallback), and `flutter_resolve_device`, which refuses to guess between two connected devices.
- Added: `gradle` module (`lib/gradle.sh`) — `gradle_available`, `gradle_wrapper`, `gradle_run`, `gradle_lint`, `gradle_test`, `gradle_assemble`, `gradle_clean`. Prefers the project's `./gradlew` over a system `gradle`, because the wrapper pins the version and a system `gradle` does not. Kept separate from `android` so a plain JVM host component need not import an Android toolchain to run `test`.
- Added: `screencap` module (`lib/screencap.sh`) — screenshots and screen video from a device, emulator or simulator, for README media, store listings and bug reports. `screencap_available`, `screencap_shot`, `screencap_record`, `screencap_record_stop`, `screencap_frame` and `screencap_gif` (two-pass with a generated palette, because a single-pass GIF from video is visibly dithered). Two device limits are reported rather than hidden: `screenrecord` caps a clip at 180 seconds, so longer requests are chunked and concatenated instead of silently truncated; and a physical iOS device cannot be recorded without Xcode driving it, which returns 3 with an explanation rather than appearing to succeed. Generated names land in `docs/screenshots/`, overridable with `SCREENCAP_DIR`.
- Added: `manifest` module (`lib/manifest.sh`) — `manifest_kind`, `manifest_detect`, `manifest_read_version`, `manifest_write_version`, `manifest_android_version_code` and `manifest_sync_version`, across `pubspec.yaml`, `build.gradle[.kts]`, `VERSION`, `package.json` and `pyproject.toml`. A phone app states its version in three places at once and they drift; `manifest_sync_version` is the "one release, one number" operation. A pubspec's `+build` counter is preserved and the Play Store `versionCode` is recomputed from semver; a non-semver input returns 2 rather than emitting a wrong `versionCode`, which the Play Store rejects only after the upload.
- Added: `changelog` module (`lib/changelog.sh`) — `changelog_check_header`, `changelog_extract` and `changelog_new_section`. The `## YYYY-MM-DD — vX.Y.Z` header is load-bearing: `ci-helpers` extracts release notes by finding that section, and any other shape silently falls back to an auto-generated commit list. The checker calls out an ASCII hyphen where the em-dash belongs, which is the common near-miss.
- Added: `scripts/preflight.sh` — one command that runs every check CI would have run: lint, format, tests, build and a secret scan. It detects `(stack, directory)` pairs rather than a single stack at the repo root, which is what lets it replace a multi-job workflow in a repo with an app in `android/` and a host in `host/`; a repo can pin the list with a `.preflight` file when autodetection picks up a directory CI never built. A skipped check is reported separately from a passing one, so an absent toolchain cannot look green. Carries the same local-only guard as the other `ci_*.sh` runners.
- Added: `scripts/local_test_gradle.sh` — the missing member of the `local_test_*` family, autodetecting Android task names from the applied Gradle plugin.
- Added: `scripts/install_dev_cli.sh` and `templates/dev-cli/` — one `./dev` verb set for every consuming repo: `install build run test preflight deploy devices screenshot record logs clean update release`. A verb a repo cannot honour prints why and exits 0 rather than being absent, because a missing verb is indistinguishable from a typo. `_bootstrap.sh` is copied rather than sourced from the library, since locating the library is the thing it does, and it self-heals an uninitialized submodule. Repo-specific behaviour goes in `scripts/project.sh`, so `cli.sh` stays refreshable from the template. The installer leaves old root scripts as thin shims.
- Added: `adb_install` takes `--user <id>`, defaulting to `0` (the device owner), and passes it through to `adb`. Plus `adb_installed_for_user` and `adb_install_verified`. An unqualified `adb install` can land a package in a profile the shell cannot subsequently read: on a device with a work profile or Samsung Secure Folder the install prints `Success` and exits 0, `pm list packages` fails with `SecurityException: Shell does not have permission to access user <id>`, and the app is absent from the launcher and unstartable by `am start`. Every signal says the install worked, so the symptom reads as an app fault rather than a deploy fault. Pinning the user prevents the common case; `adb_install_verified` prevents the class, because an installer's exit code asserts that adb accepted the command, not that the app is usable. Note that `adb shell` exits 0 even when the command inside it failed, so the check reads the output rather than the status. `android_package_name` supplies the package name to verify, preferring `aapt` on the built artifact since that is the only source accounting for `applicationIdSuffix` and flavors.
- Changed: `scripts/git-hooks/pre-push` now detects Gradle and Android projects — whose absence previously produced "No test runner detected" and a green push — and delegates to `preflight --quick` when it is available. It distinguishes "preflight is not installed" from "preflight failed", so a failing check can never fall through to a weaker one and let the push pass.
- Added: PowerShell companions for every new module (`ps/lib/{android,flutter,gradle,screencap,manifest,changelog}.ps1`) plus `ps/scripts/preflight.ps1` and `ps/scripts/local_test_gradle.ps1`. The PowerShell preflight is native rather than shelling out, so the same verbs work in Windows PowerShell with no Git Bash present.

## 2026-07-26 — v0.19.0
- Added: `ios` module (`lib/ios.sh`) — an iOS device/simulator toolkit, the counterpart to `adb`. Discover hardware and simulators (`ios_list_devices`, `ios_list_simulators`, `ios_booted_simulators`), control simulators (`ios_boot_simulator`, `ios_shutdown_simulators`), install and launch builds (`ios_install` for `.app`/`.ipa`, `ios_launch`), and build a Flutter release (`ios_build_release`: a signed IPA with an ExportOptions plist, otherwise an unsigned iOS app). macOS-only: every function no-ops on other hosts (`ios_available` gate) so callers degrade cleanly. Plus `scripts/ci_ios.sh`, a host-based analyze/test/build runner (Apple's toolchain runs only on macOS, so unlike the Docker-based `ci_*.sh` helpers it has no image and exits early elsewhere).

## 2026-07-25 — v0.18.0
- Added: `svg` module (`lib/svg.sh`) to rasterize SVG art to PNG for app logos and launcher icons. `svg_rasterize <in.svg> <out.png> [size]` renders a square PNG (default 1024px), preferring Inkscape and falling back to ImageMagick (`magick`/`convert`); `svg_rasterize_sizes` emits one PNG per size for icon sets; `svg_rasterizer` reports the available tool. Plus a CLI wrapper `bin/svg-rasterize` and a `tests/svg_test.sh` smoke test (auto-picked up by `make test`). Extracted from an application's icon-generation flow so the rasterizing step is defined once here rather than per project.

## 2026-07-21 — v0.17.0
- Added: `serve` module (`lib/serve.sh`) with `serve_static_site <dir> [port]` to preview a static/GitHub-Pages directory locally — auto-picks a free port (default `8000`), prefers `python3 -m http.server`, falls back to `python` (`http.server` on Python 3 or `SimpleHTTPServer` on Python 2) then `npx http-server`. Plus a CLI wrapper `bin/serve-pages` and a `tests/serve_test.sh` smoke test (also runnable via new `make test` target).
- Added: PHP/Laravel support for the local test runner and `pre-push` hook. New `scripts/local_test_php.sh` runs `composer install` (skipped with `--quick`), Laravel Pint style checks when available, and the suite via `php artisan test` (falling back to `vendor/bin/phpunit`); `SKIP_PHP_TESTS=1` gives a style-only run for pre-push without a local database. In the `pre-push` hook, `composer.json` is authoritative so Laravel apps that also ship a `package.json` for Vite run their PHP suite instead of falling through to the Node runner.
- Changed: release automation now reuses the shared ci-helpers reusable workflows instead of hand-rolled logic. `auto-tag-release.yml` (on merge of a `release/X.Y.Z` PR to `main`) calls `ci-helpers/auto-tag-release.yml@production` to detect+tag the version, `create-github-release.yml@production` to publish the Release in the same run, and moves the `production` branch. Removes the bespoke `release-tag.yml` and `auto-tag.yml`.
- Added: `adb` module — a multi-device-safe Android Debug Bridge toolkit (Bash `lib/adb.sh` + PowerShell `ps/lib/adb.ps1`). Inspect devices (`adb_list_devices` table of serial/model/Android OS/API level/IP; `adb_device_status`, `adb_device_api`, `adb_android_version`, `adb_device_ip`), install apps (`adb_install`, `adb_install_all`, `adb_uninstall`), copy files (`adb_push`, `adb_pull`), and debug (`adb_shell`, `adb_logcat`, `adb_clear_logcat`, `adb_battery_level`, `adb_screen_on`). Every command targets `adb -s <serial>` so it works with more than one device attached. Plus a reusable CLI wrapper `scripts/adb_tool.sh`.
- Added: CI helper scripts for Node, Python, Flutter, Gradle, Go, and basic security checks.
- Added: `scripts/pin_production.sh` to fast-forward the production branch to a release tag.
- Added: `scripts/check_release_version.sh` to verify release versions before tagging or publishing.
- Added: `--version` and `--image` parameters to all `ci_*.sh` scripts for Docker image tag and full image override.

## 2026-06-12 — v0.14.0
- Fixed: `ps/helpers.ps1` — `Import-ScriptHelpers` now always loads `logging` first unconditionally; previously it skipped the pre-load when `logging` appeared anywhere in the caller's list, leaving other modules without logging if they were listed before it.
- Fixed: `ps/lib/help.ps1` — `get_script_metadata` and `_Help_Render` now guard against empty/null `$ScriptFile` (interactive use with no `SHLIB_CALLER_SCRIPT`) instead of throwing on `Test-Path` and `Path::GetFileName(null)`.
- Fixed: `ps/lib/traps.ps1` — `enable_strict_mode` uses `Set-Variable -Scope 1` to write `ErrorActionPreference` into the immediate caller's scope rather than `$Global:`, so it no longer leaks strict mode into the wider PowerShell session.
- Fixed: `ps/scripts/ci_go.ps1`, `ci_node.ps1`, `ci_python.ps1`, `ci_rust.ps1` — `-UseDocker` mode now calls `check_docker` before invoking Docker; previously a missing/stopped Docker daemon produced a generic "command not found" error instead of the structured diagnostic from the helper.
- Fixed: `ps/lib/traps.ps1` — `setup_exit_trap` now unregisters and re-registers by `SourceIdentifier` instead of storing the `PSEventJob.Id` as a subscription ID; `PSEventJob.Id` is the job ID, not the subscription ID expected by `Unregister-Event -SubscriptionId`, so the previous code could leave duplicate exit handlers on repeated calls.
- Fixed: `ps/lib/logging.ps1` — stderr path in `_Shlib_WriteColor` now guards ANSI codes with `[Console]::IsErrorRedirected`; previously `2>file` or `2>&1` captured raw escape codes even though the stdout path was already guarded.
- Fixed: `ps/lib/logging.ps1` — `_Shlib_WriteColor` now checks `[Console]::IsOutputRedirected` before the ANSI flag; previously the redirect branch was unreachable when ANSI was enabled, so redirected streams (files, pipelines) received raw escape codes instead of plain text.
- Fixed: `ps/lib/traps.ps1` — `setup_exit_trap` now passes the handler via `-MessageData` and reads it as `$event.MessageData` inside the action block; the previous approach stored the handler in a `$script:` variable that is invisible in the separate runspace used by event actions.
- Fixed: `ps/lib/env.ps1` — `resolve_env_value` now mirrors the Bash API: takes a variable *name* and an optional default, returning the env var's value or the default when unset/empty. The internal `$VAR`/`${VAR}` expansion logic used by `load_env` is extracted into `expand_env_refs`.
- Fixed: `ps/lib/version.ps1` — `version_bump` now throws explicitly when `BumpType` is empty and creates the parent directory of `VersionFile` when it does not exist.
- Fixed: `ps/lib/os.ps1` — `run_with_optional_sudo` now throws on an empty `$Cmd`, and uses splatting (`@rest`) to forward arguments so the call works correctly for both native executables and PowerShell functions.
- Fixed: `ps/lib/env.ps1` — `load_env` now uses `foreach`/`continue` instead of `ForEach-Object`/`return`; the old form exited the function on the first blank line or comment instead of skipping only that line.
- Fixed: `ps/lib/packaging.ps1` — `pkg_load_metadata` same fix: `ForEach-Object { return }` was exiting the function early on blank/comment lines.
- Fixed: `ps/lib/docker.ps1` — `check_docker` normalises each element of `docker info 2>&1` output to a string before joining, so ErrorRecord objects in mixed-type arrays do not produce a garbled error message in PS 5.1.
- Fixed: `ps/lib/certs.ps1` — `generate_self_signed_cert` no longer exports a PFX by default. PFX export is now opt-in: pass `-PfxPassword <SecureString>` to write the private-key bundle; the public `.cer` is always written. Prevents accidental unprotected private-key files on disk.
- Fixed: `ps/lib/traps.ps1` — `$_SHLIB_EXIT_SOURCE` now holds the literal string `'PowerShell.Exiting'` instead of `[PsEngineEvent]::Exiting`; the enum stringifies to `"Exiting"` which does not match the engine event's actual `SourceIdentifier`, so the exit handler would never fire (and could not be unregistered).
- Fixed: `ps/lib/env.ps1` — `get_project_root` now checks the filesystem root itself for `.git` after the traversal loop exits; previously the root path was never evaluated, causing incorrect fallback to `$StartDir` on drive-root repos.
- Fixed: `ps/lib/version.ps1` — `version_bump` success message now logs the original version string (including prefix/suffix like `v1.2.0-rc1`) instead of the stripped core after prefix/suffix mutation.
- Fixed: `ps/lib/file.ps1` — `create_directory` now returns `$true` on success and `$false` on failure (via `try/catch` with `-ErrorAction Stop`); previously it returned `$null` on all paths, making success checks unreliable.
- Fixed: `ps/lib/env.ps1` — `expand_env_refs` now expands unset `$VAR`/`${VAR}` references to empty string instead of leaving the literal placeholder, matching Bash `load_env` behaviour.
- Removed: `ps/lib/file.ps1` — `ensure_dir` helper removed; it was undocumented, absent from the Bash `lib/file.sh` API, and fully covered by `create_directory`.
- Fixed: `ps/lib/env.ps1` — `resolve_env_value` now mirrors the full Bash API with an optional third `$EnvFile` parameter; when the process env var is unset it falls back to reading the key from that file (default `.env`), matching the Bash `resolve_env_value(key, default, env_file)` signature.
- Fixed: `ps/helpers.ps1` — `Import-ScriptHelpersAll` now loads `logging` first before iterating `Get-ChildItem` output; filesystem ordering is non-deterministic so the previous code could load other modules before `logging`, breaking any module that logs during import.
- Fixed: `ps/lib/help.ps1` — `show_usage` now uses `Write-Output` instead of `Write-Host` so help text can be redirected or captured by callers.
- Fixed: `ps/lib/file.ps1` — `download_file` now marks `$Url` as mandatory and wraps `Invoke-WebRequest` in `try/catch` returning `$true`/`$false`, consistent with `create_directory` and `verify_checksum`.
- Fixed: `ps/lib/hosts.ps1` — `add_hosts_entry` now checks only active (non-comment) lines when testing whether an entry already exists; previously a commented-out domain (`# 127.0.0.1 example.com`) would falsely prevent adding a real entry. `remove_hosts_entry` likewise now preserves comment lines even when they mention the domain.
- Fixed: `ps/lib/env.ps1` — `resolve_env_value` env-file fallback now uses the same parsing logic as `load_env` (handles `export` prefix, whitespace around `=`, and quote stripping) instead of a bare `StartsWith` that missed all those forms.
- Fixed: `ps/lib/help.ps1` — `_Help_PrintInline` and `_Help_PrintBlock` now use `Write-Output` for the non-colored fallback path so all help output is redirectable, consistent with the earlier `show_usage` fix.
- Fixed: `ps/lib/file.ps1` — `download_file` now pipes `Invoke-WebRequest` to `Out-Null` and suppresses the PS progress bar (`$ProgressPreference = 'SilentlyContinue'`) for the duration of the call; previously the response object leaked into the pipeline and the progress UI was noisier than the Bash equivalent.
- Fixed: `ps/lib/dialog.ps1` — `dialog_download_file` now pipes `Invoke-WebRequest` to `Out-Null`; previously the response object was emitted to the pipeline, potentially interfering with callers.
- Fixed: `ps/lib/ports.ps1` — `get_port_conflicts_json` wraps `$conflicts` in `@()` before `ConvertTo-Json` so a single-conflict result is always a JSON array `[{...}]` instead of a bare object `{...}`; without this PS unwraps a one-element array to a scalar.
- Fixed: `ps/lib/file.ps1` — `verify_checksum` now guards against missing/unreadable files with an explicit `Test-Path` check and `try/catch` around `Get-FileHash`, returning `$false` with a structured error message instead of surfacing raw cmdlet exceptions.
- Fixed: `ps/scripts/ci_rust.ps1` — in `-UseDocker` mode, `-Manifest` paths are now translated to container-relative `/work/<rel>` paths; passing an absolute Windows path or a path outside `-Workdir` now fails with a clear error rather than silently breaking cargo inside the container.

- Added: PowerShell companion library (`ps/`) for native Windows support without WSL.
  - `ps/helpers.ps1` — loader with `Import-ScriptHelpers` function (mirrors `helpers.sh` / `shlib_import`).
  - 19 PowerShell modules in `ps/lib/` mirroring all core Bash lib modules:
    `logging`, `os`, `env`, `file`, `deps`, `help`, `version`, `docker`, `ports`, `json`,
    `browser`, `traps`, `python`, `clipboard`, `dialog`, `certs`, `hosts`, `ci_defaults`, `packaging`.
  - `ps/scripts/ci_node.ps1`, `ci_python.ps1`, `ci_go.ps1`, `ci_rust.ps1` — CI runners that work natively on Windows (no Docker required); pass `-UseDocker` for Docker Desktop mode. `-UseDocker` honours `-Quick` and `-SkipTest` in Python CI.
  - `ps/scripts/bump_version.ps1`, `tag_release.ps1` — version management for Windows.
  - `ps/scripts/example_logging.ps1` — demonstration script.
  - PS 5.1 (Windows built-in) and PS 7+ both supported.
  - `deps.ps1` uses `winget` → `choco` → `scoop` for package installation.
  - `ports.ps1` uses `Get-NetTCPConnection` replacing `lsof`/`ss`/`netstat`.
  - `certs.ps1` uses Windows Certificate Store (`New-SelfSignedCertificate`, `Import-Certificate`).
  - `hosts.ps1` targets `C:\Windows\System32\drivers\etc\hosts` (requires admin elevation).
  - `dialog.ps1` uses `Read-Host`-based prompts (Windows has no ncurses `dialog` binary).
- Fixed: `ps/helpers.ps1` — imported functions now survive into the caller's scope (`New-Module + Import-Module -Global`; previously dot-source inside a function discarded them on return).
- Fixed: `ps/scripts/*.ps1` — `SCRIPT_HELPERS_DIR` auto-detection now resolves to the repo root correctly (scripts live two levels below root, not one).
- Fixed: `ps/scripts/ci_node.ps1` — removed PS 7-only `??` null-coalescing operator; defaults to `node:22-alpine` when `CI_NODE_IMAGE` is unset.
- Fixed: `ps/scripts/ci_rust.ps1` — replaced `Invoke-Expression` with splatted `cargo` args to prevent injection from paths with spaces.
- Fixed: `ps/scripts/tag_release.ps1` — version regex now rejects trailing garbage while accepting pre-release suffixes (e.g. `1.2.3-rc1`).
- Fixed: `ps/lib/docker.ps1` — `docker_compose` now correctly invokes `docker-compose` binary when the plugin form is unavailable; `2>/dev/null` replaced with `2>$null`; CRLF-safe output splitting.
- Fixed: `ps/lib/os.ps1` — `run_with_optional_sudo` no longer passes a null arg when the command is a single token.
- Fixed: `ps/lib/traps.ps1` — `setup_exit_trap` unregisters the previous subscription before registering a new one, preventing duplicate exit handlers.
- Fixed: `ps/lib/file.ps1`, `ps/lib/dialog.ps1` — `-UseBasicParsing` gated to PS 5.1 only (removed deprecation warning on PS 7+).
- Fixed: `ps/lib/python.ps1` — `py` launcher now always passes `-3` when detecting version and creating venvs.
- Fixed: `ps/lib/deps.ps1`, `ps/lib/json.ps1` — replaced `command_exists` calls with `Get-Command` to remove hidden cross-module dependency.
- Fixed: `ps/lib/hosts.ps1` — domain existence checks and removal now use word-boundary regex to avoid false matches on substrings.
- Fixed: `ps/lib/help.ps1` — `show_usage` and `parse_common_args` now recognise `-h`/`--help`, `-v`/`--verbose`, `-d`/`--debug` aliases matching the Bash `help.sh` API; header-separator regex updated from `^#-{3,}` to `^#\s*-{3,}` to match the spaced `# ----` form used by all PS scripts.
- Fixed: `ps/lib/env.ps1` — `load_env` now calls `resolve_env_value` so `FOO=$BAR` references in `.env` files are expanded (the function existed but was never wired up).
- Fixed: `ps/lib/logging.ps1` — `log_info`/`log_warn`/`log_error`/`log_debug` now emit ANSI colour on stderr when the terminal supports it (`$_SHLIB_ANSI`); previously colour was silently dropped on the stderr path.
- Fixed: `ps/lib/dialog.ps1` — `dialog_menu` marks `$Items` as `[Parameter(Mandatory)]` to fail fast instead of infinite-looping when omitted; `dialog_input` return uses `$(if …)` subexpression for PS 5.1 compatibility.
- Fixed: `ps/lib/docker.ps1` — `get_docker_compose_cmd` now pre-checks Docker CLI existence before probing plugin availability.
- Fixed: `ps/lib/packaging.ps1` — `to_camel_case` guards empty parts and single-char segments; `pkg_join_list` uses `-join` operator instead of `Join-String` (PS 5.1 compatible; `Join-String` requires PS 6.2+).
- Fixed: `ps/lib/deps.ps1` — `winget install` uses query form (no `--id`) so generic names like `curl`, `git`, `jq` work without vendor-qualified IDs.
- Fixed: `ps/lib/browser.ps1` — `check_port_open` calls `EndConnect()` after `WaitOne` to surface refused connections; `WaitOne` alone returns `$true` on any completion, including failure.
- Fixed: `ps/lib/version.ps1` — `Set-Content` uses `-Encoding ascii` so the `VERSION` file stays Bash-readable (PS 5.1 default encoding is UTF-16 LE).
- Fixed: `ps/lib/hosts.ps1` — `Add-Content` and `Set-Content` use `-Encoding ascii` to preserve the ANSI format required by the Windows hosts parser.
- Fixed: `ps/scripts/ci_node.ps1`, `ci_python.ps1`, `ci_go.ps1`, `ci_rust.ps1` — Docker mode invokes executables directly (no `sh -c`) eliminating shell injection from user-controlled parameters.
- Fixed: `ps/scripts/ci_node.ps1` — `*Cmd` parameters changed to `string[]` token arrays for correct handling of arguments containing spaces or quotes.
- Fixed: `ps/scripts/ci_python.ps1` — `$TestCmd` changed to `string[]`; Docker pip install now skips when `requirements.txt` is absent, matching native mode behaviour.
- Fixed: `ps/scripts/bump_version.ps1` — missing `BumpType` now exits with code 1 (usage error) instead of 0.
- Added: `ps/lib/packaging.ps1` — `pkg_*` functions mirroring the Bash `packaging.sh` public API: `pkg_load_metadata`, `pkg_require_vars`, `pkg_trim`, `pkg_join_list`, `pkg_quote_list`, `pkg_render_lines`, `pkg_classify_name`, `pkg_guess_version`.

## 2026-05-21 — v0.13.0
- Changed: `scripts/git-hooks/pre-commit` — hardened for universal use across all repos:
  - Blocks accidental `.env` / `.env.*` file commits.
  - Docs lint (`lint_docs.sh`) skipped gracefully when the script is absent.
  - Release version check runs only on `release/*` branches (not on every commit).
- Added: `scripts/git-hooks/pre-push` — language-aware test runner (Node/Python/Go/Rust/Flutter) with auto-detection. Runs before every push; skip with `--no-verify` only when justified.
- Added: `scripts/setup-hooks.sh` — one-liner hook installer. Uses `.githooks/` when both shared hook entry points are overridden, otherwise falls back to `scripts/script-helpers/scripts/git-hooks/`, then `scripts/git-hooks/`.
- Added: `scripts/local_test_node.sh` — install + test for Node/npm projects (`--quick`, `--workspace`).
- Added: `scripts/local_test_python.sh` — venv-aware pytest runner that installs `requirements.txt` when present (`--quick`, `--dir`).
- Added: `scripts/local_test_go.sh` — `go vet` + `go test` across all modules (`--quick`, `--module`).
- Added: `scripts/local_test_rust.sh` — `cargo check` + `cargo clippy` + `cargo test` (`--quick`, `--manifest`).
- Added: `scripts/local_test_flutter.sh` — `flutter analyze` + `flutter test` (`--quick`, `--dir`).

## 2026-04-11 — v0.12.2
- Added: `scripts/check_release_tag.sh` so reusable workflows can perform release-tag checks via shared shell logic.
- Added: `scripts/ci_pimcore_bundle_check.sh` for reusable Pimcore bundle CI orchestration.
- Added: `scripts/ci_wp_plugin_check.sh` for reusable WordPress plugin-check CI orchestration.
- Added: `scripts/ci_gitleaks_report.sh` to normalize and evaluate Gitleaks SARIF output in reusable workflows.

## 2026-03-20 — v0.12.1
- Changed: Ollama model selection now uses a `dialog --menu` browser instead of the older radiolist/manual-entry flow.
- Changed: Ollama model browsers now default to official un-namespaced library models, sorted alphabetically, with a reusable parsed menu cache valid for 30 minutes.
- Changed: `ollama_dialog_select_size` now returns a distinct cancel status so callers can return to model selection instead of implicitly reusing an old size.
- Fixed: Ollama selector cache generation can be reused safely across repeated opens within the same session and across launches while the cache is still fresh.
- Fixed: Ollama selector cache refreshes now write atomically and ignore empty/stale cache files instead of reusing corrupted menu data.
- Fixed: Ollama size-selection warnings now go to stderr so stdout-only callers do not corrupt captured values.
- Added: dialog-based Ollama pull progress UI for runtime pulls, including model/layer/progress/speed/ETA parsing.
- Fixed: Dialog pull progress now cleans up background pulls on cancel and bounds progress-log parsing to the recent tail of the log file.

## 2026-02-13 — v0.12.0
- Added: Ollama runtime helpers in `lib/ollama.sh` for local/docker execution (`ollama_runtime_*`) and shared model ref builder (`ollama_model_ref`).
- Added: `is_wsl` helper in `lib/os.sh` for reusable WSL/WSL2 detection.
- Added: `DIALOG_DOWNLOAD_SHOW_ERROR_DIALOG` support in `lib/dialog.sh` to optionally suppress popup error dialogs from `dialog_download_file`.
- Docs: Updated README and module docs for Ollama runtime helpers, WSL detection, and dialog error-popup controls.
- Docs: Added missing `ollama_model_ref_safe` API entry in `docs/modules/ollama.md` to match exported helper aliases.

## 2026-02-01 — v0.11.1
- Changed: Ollama model index preparation now reuses an existing JSON when present and resolves Python 3 via `python3` or `python` (3.x). Adds apt-based installs for `python3-bs4`/`python3-requests` with a non-fatal `apt-get update` fallback.
- Docs: Updated Ollama module docs and README to cover Python resolution and dependency handling.
- Fixed: Skip `pip` requirement when `apt-get` can install Python deps.
- Fixed: Fail fast if Python deps fail to install and verify deps after install.
- Added: `python` module for resolving Python 3 and ensuring local virtualenvs.
- Added: `OLLAMA_MODELS_REPO_REF` to pin the models repo before executing its scripts.
- Fixed: pip installs for Ollama deps avoid `--user` when running as root.
- Fixed: Validate Ollama model index JSON before falling back after a failed refresh.
- Fixed: Validate venv Python executables before returning from `python_ensure_venv`.
- Added: `--digest` parameter to `ci_flutter.sh` for supply-chain image pinning.
- Added: `--gitleaks-digest` parameter to `ci_security.sh` for supply-chain image pinning.
- Added: `lib/ci_defaults.sh` module — centralized Docker image version defaults for all CI scripts. No more `:latest` tags; all images use pinned versions. Overridable via CLI flags or environment variables.
- Changed: CI helper scripts default to Docker and refuse to run when `CI=true` (local-only).
- Changed: Docker cache mounts in all `ci_*.sh` scripts now target `/tmp/` paths with corresponding env vars (`NPM_CONFIG_CACHE`, `PIP_CACHE_DIR`, `PUB_CACHE`, `GRADLE_USER_HOME`, `GOMODCACHE`) to avoid permission issues with non-root UIDs.
- Changed: `ci_python.sh` Docker mode now chains install and test commands in a single container so pip-installed packages persist for the test step.
- Changed: `ci_security.sh` uses `--python-version`, `--node-version`, `--gitleaks-version` with defaults; `--*-image` overrides take precedence.
- Changed: `ci_security.sh` computes `ABS_WORKDIR` inside Docker/no-Docker branches for consistency with other CI scripts.
- Fixed: `pin_production.sh` now resets local production branch from remote before merge, with fallback for first-run when remote production does not yet exist.
- Fixed: `check_release_version.sh` RC warning message is now clearer about when a pre-existing base tag is expected.
- Fixed: Consistent Docker-not-found error messages across all `ci_*.sh` scripts.
- Docs: Added CI helper usage notes and production-branch release guidance.
- Docs: Clarified that `check_release_version.sh` works in both local hooks and CI pipelines.
- Docs: Added `--version`, `--image`, and `--digest` examples to usage guide.

## 2026-01-11 — v0.10.0
- Added: Cross-distro packaging scaffolds (Debian, RPM, Arch, Homebrew) with shared metadata templates.
- Added: Packaging helper module and scripts to render templates and build RPM/Arch artifacts.
- Added: Packaging docs covering structure, build commands, signing notes, and install commands.
- Changed: Auto-tag workflow now opens a PR for VERSION bumps instead of pushing directly to protected `main`.
- Changed: Tag existence checks now verify exact refs to avoid false matches (e.g., `0.10.0` vs `0.1.0`).

## 2026-01-08 — v0.9.1
- Added: `lib/package_publish.sh` for shared Debian/PPA publishing helpers.
- Added: package publish example script.
- Changed: packaging scripts now use shared helpers via `shlib_import`.
- Changed: download dialog gauge uses fixed sizing and no-shadow to avoid visual artifacts.
- Added: Debian packaging helpers (`scripts/build_deb_artifacts.sh`, `scripts/ppa_upload.sh`).
- Added: Homebrew packaging helpers (`scripts/build_brew_tarball.sh`, `scripts/gen_brew_formula.sh`, `scripts/publish_homebrew.sh`).

## 2025-12-26 — v0.9.0
- Changed: Unified script help rendering across `display_help`, `print_help`, and `show_help` with a shared renderer.
- Changed: `-h/--help` now prefers script-level header help when the caller script is known.
- Fixed: Header parsing now only reads the top comment block and captures parameter lines reliably without pulling unrelated script comments.

## 2025-12-20 — v0.8.0
- Added: `version` module (`version_bump`, `version_compare`) with support for optional version file paths and preserving prefixes/suffixes.
- Changed: `scripts/bump_version.sh` now delegates to `version_bump` and accepts `-f/--file`.
- Changed: `version_compare` now returns -1/0/1 (surfaced as 255/0/1 in shells) and keeps higher codes for errors (2 missing args, 3 invalid format).
- Docs: Added module docs and usage examples for version helpers.

## 2025-12-16 — v0.7.0
- Changed: Docker checks now distinguish missing CLI, stopped daemon, and permission errors for clearer guidance (2025-12-16).

## 2025-12-16 — v0.6.0
- Changed: `init_include` now finds the caller project root reliably and keeps debug logging safe under `set -e` (2025-12-16).

## 2025-11-27 — v0.5.0
- Added: `docker_status` in `lib/docker.sh` to show running containers and cross-check services from the current directory's `docker-compose.yml`, marking statuses with glyphs (✅ running, 💥 failed, ✖️ not running). Includes example `scripts/example_docker_status.sh` and updates to README/Makefile (2025-11-27).
- Changed: Tweak download notification messages for clarity in the dialog gauge (2025-11-05).

## 2025-11-03 — v0.3.0
- Added: Dialog-based download progress gauge via `dialog_download_file`, showing percent, size, speed, and ETA. Integrated into `file.sh::download_file` with automatic fallback to `curl`/`wget` when needed (2025-11-03).
- Added: Example scripts for downloads, dialog input, logging, env, Docker Compose, and JSON helpers; `make examples` target to run demos (2025-11-03).
- Changed: On download failures, display a `dialog` error with exit code and recent output before falling back to non-interactive download (2025-11-03).
- Docs: Expanded README with usage, compatibility notes, and `DOWNLOAD_USE_DIALOG` behavior (2025-11-03).

## 2025-10-22 — v0.2.0
- Added: Ollama helpers (`lib/ollama.sh`) and model installer script (`scripts/install_ollama_model.sh`) to install and manage models via dialog selection or CLI (2025-10-18).
- Added: `CHANGELOG.md` to document notable changes (2025-10-17).
- Added: `scripts/bump_version.sh` to bump semantic version string in `VERSION` (2025-10-22).
- Changed: README install instructions and guidance for using this repo as a Git submodule (2025-10-18, 2025-10-22).
- Maintenance: Purged `RELEASE_CHECKLIST.md` from history; updated version metadata (2025-10-17, 2025-10-22).
- Docs: Unified script help headers across `scripts/*` for consistent usage output (2025-10-22).

## 2025-10-17 — v0.1.0
- Initial release: Bootstrapped reusable Bash helpers with loader `helpers.sh` and core modules: `logging.sh`, `dialog.sh`, `os.sh`, `deps.sh`, `docker.sh`, `file.sh`, `json.sh`, `env.sh`, `ports.sh`, `browser.sh`, `traps.sh`, `certs.sh`, `hosts.sh`, `clipboard.sh`, and `help.sh` (2025-10-17).
- Added: Tag and release automation (`scripts/tag_release.sh`) (2025-10-17).

---

Historical notes prior to this changelog may be incomplete or summarized retroactively.
