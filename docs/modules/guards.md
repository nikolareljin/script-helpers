# guards

Shared base for guard scripts: every rule has a stable id and a level (`error`, `warn` or `off`), failures are reported as GitHub annotations in Actions and as plain text elsewhere, and the run ends with a summary table. The exit status is non-zero only when an `error`-level rule failed, so `warn` never blocks. It also prints text from untrusted input (a file name, a tool's log) so that none of it runs as a GitHub workflow command. Needs no other module; runs on bash 3.2.

Level resolution
----------------

The first match wins:

| # | Source | Example |
|---|---|---|
| 1 | `--rule-level id=level` | `--rule-level dist.size=error` |
| 2 | `.wp-guards.yml` `rules:` map | `dist.size: error` |
| 3 | `WP_GUARDS_RULE_LEVELS` (set by CI wrappers) | `dist.size=error,dist.dotfiles=warn` |
| 4 | `--level level` | `--level warn` |
| 5 | `.wp-guards.yml` `level:` | `level: warn` |
| 6 | `WP_GUARDS_LEVEL` (set by CI wrappers) | `warn` |
| 7 | the default given to `guards_rule_register` | |

A per-rule level from any source beats every global level, so `--level warn` lowers only the rules nobody set by id. Within each group the command line wins, then the file, then the CI environment.

`.wp-guards.yml` is flat YAML, read without yq: a top-level `level:` and a `rules:` map of `id: level` on indented lines. Comments, quotes and CRLF line endings are accepted; other top-level keys are ignored. An invalid level anywhere is refused with exit 2.

```yaml
level: warn
rules:
  dist.size: error
  meta.license-file: off
```

Example
-------

```bash
source scripts/script-helpers/helpers.sh
shlib_import guards

guards_rule_register dist.dotfiles error
guards_rule_register dist.size warn
guards_load_config || exit 2          # .wp-guards.yml, when present
guards_parse_args "$@" || exit 2      # --level, --rule-level, --config
set -- "${GUARDS_REST[@]+"${GUARDS_REST[@]}"}"

if [[ -e dist/.env ]]; then guards_fail dist.dotfiles ".env in the package" dist/.env; else guards_pass dist.dotfiles; fi
guards_pass dist.size
guards_summary                         # exit status: 1 only on an error-level failure
```

In GitHub Actions a failure prints `::error file=dist/.env,title=dist.dotfiles::.env in the package` (`::warning` at `warn`); locally `ERROR [dist.dotfiles] dist/.env: .env in the package`.

Functions
---------

- guards_rule_register id default_level
  - Purpose: Register a rule. The id is lower-case letters, digits, `.`, `_`, `-`.
  - Returns: 0; 2 on an invalid id or level, or an id already registered.

- guards_parse_args args...
  - Purpose: Take `--level X`, `--rule-level id=X` (also the `--flag=value` forms) and `--config FILE`; every other argument is kept, in order, in the `GUARDS_REST` array.
  - Returns: 0; 2 on a missing value, a malformed pair, an invalid level or a `--config FILE` that starts with `-` (`--config=FILE` takes any name).

- guards_require_value "$@"
  - Purpose: Inside an option loop, with `$1` the option: check that a value follows and that it does not start with `-`, so `--main-file --help` is a missing value and not a file named `--help`. An empty value passes. For a password or free text use `require_value` from [help](help.md), which checks only that a value follows.
  - Output (stderr): `<script>: <option> needs a value`, with the refused value printed through `guards_clean`.
  - Returns: 0; 2 when the option is the last argument or the value starts with `-`.

- guards_set_level level
  - Purpose: Set the command-line global level (source 2). Returns 2 on an invalid level.

- guards_set_rule_level id=level
  - Purpose: Add a command-line per-rule level (source 1); the last one for an id wins. Returns 2 when malformed.

- guards_load_config [file]
  - Purpose: Read `.wp-guards.yml` (or `file`). A missing default file is not an error; a missing named file is.
  - Returns: 0; 2 on a missing named file or an invalid line under `rules:` or `level:`.

- guards_level id
  - Purpose: Print the resolved level of a rule.
  - Returns: 0; 2 on an unknown rule or an invalid `WP_GUARDS_LEVEL` / `WP_GUARDS_RULE_LEVELS`, checked even when a command-line level decides.

- guards_valid_level level
  - Purpose: Return 0 for `error`, `warn` or `off`, 1 otherwise.

- guards_pass id
  - Purpose: Record a pass. A rule that already failed stays failed. Returns 2 on an unknown rule.

- guards_fail id message [file] [line]
  - Purpose: Record and report a failure at the rule's level. An `off` rule prints nothing and is not counted.
  - Output (stdout): with `GITHUB_ACTIONS=true`, `::error file=F,line=L,title=id::message` or `::warning ...`, with `%`, CR, LF (and `:` `,` in properties) escaped; otherwise `ERROR [id] F:L: message` or `WARN [id] ...` on one line, with control characters as `?` and `##[` as `##?`. Either way the message, file and line may hold untrusted text.
  - Returns: 0; 2 on an unknown rule or an invalid level setting.

- guards_summary
  - Purpose: Print the table of rule, level and result (`pass`, `fail`, `off`, `not run`), append it as Markdown to `GITHUB_STEP_SUMMARY` when set, and warn about a `--rule-level` or file entry naming no registered rule.
  - Returns: 1 when an `error`-level rule failed; 2 on an invalid level setting; else 0.

- guards_reset
  - Purpose: Forget every rule, result, level setting and the `guards_set_repo_root` directory (for tests and scripts that run several passes).

File paths from the repository root
-----------------------------------

A guard checks a plugin directory and knows its files by their path in the plugin. A GitHub annotation attaches only to a path from the repository root, so with the plugin in `plugins/my-plugin` the guard puts that prefix before each path it hands to `guards_fail`:

```bash
rel="$(guards_file_prefix "$plugin_dir")" || exit 2     # plugins/my-plugin, or empty
guards_fail meta.stable-tag "no Stable tag: line" "$(guards_repo_file "$rel" readme.txt)"
# ::error file=plugins/my-plugin/readme.txt,title=meta.stable-tag::no Stable tag: line
```

- guards_set_repo_root dir
  - Purpose: Name the repository root (a guard's `--repo-root`). `guards_file_prefix` then uses this directory alone.
  - Returns: 0; 2 when `dir` is empty or no directory.

- guards_file_prefix dir [fallback-root...]
  - Purpose: Print the path of `dir` relative to the repository root, without a final `/`; nothing when `dir` is the root or in no root. The root is the first that holds `dir`: `GITHUB_WORKSPACE`, then each `fallback-root` (for example `"$PWD"`). After `guards_set_repo_root` it is that directory alone. Paths are compared as given and, when both exist, with symlinks resolved.
  - Output (stdout): the prefix, no newline.
  - Returns: 0; 2 when `dir` is empty, or not inside the `guards_set_repo_root` directory.

- guards_repo_file prefix path
  - Purpose: Print `path` (relative to the plugin directory) as a path from the repository root: `prefix/path` with `.` parts dropped and `x/..` pairs resolved by name, so `../CHANGELOG.md` under `plugins/my-plugin` is `plugins/CHANGELOG.md`. With an empty prefix, and for an absolute or empty path, the path is printed unchanged.
  - Output (stdout): the path, no newline.

Untrusted text
--------------

A guard script prints text it does not control: file names, header values, the output of a tool that read the checked files. The Actions runner runs a log line as a workflow command when it starts with `::name` (after leading blanks) or holds `##[name]` anywhere, and it ends a line at a CR as well as an LF. So `::add-mask::` or `::error::` in a zip member name would run.

| Text | Use |
|---|---|
| a value inside a message of your own | `guards_clean` |
| the same, in a message printed with `echo -e` (`log_info`, `log_warn`, `log_error`) | `guards_clean_e` |
| a failure | `guards_fail`, as it is |
| a usage error (`[guards] ...`, which quotes `.wp-guards.yml`) | nothing: it is printed through `guards_clean` |
| a command the caller of the script typed, in such a message | `guards_typed_e` |
| a tool's log, printed whole | `guards_log_untrusted` |
| a tool's output, printed while it runs | `guards_run_untrusted` |

```bash
unzip -q "$zip" -d "$tmp/unz" > "$tmp/unzip.log" 2>&1 \
  || { guards_log_untrusted unzip "$tmp/unzip.log"; exit 2; }
echo "Checking $(guards_clean "$slug")"
log_info "Building $(guards_clean_e "$version" 0)"
guards_run_untrusted phpunit ./vendor/bin/phpunit
guards_run_untrusted --keep-stdout wp wp plugin check "$slug" --format=json > report.json
```

A tool that takes minutes (a test run, a dependency install) goes through `guards_run_untrusted`, which prints while the tool runs: a run that hangs shows where it stopped, and a cancelled job keeps what was printed. `guards_log_untrusted` is for a log that is only worth showing when the step failed.

- guards_clean text [max]
  - Purpose: Print the text as it may go to a CI log: control and non-ASCII bytes become `?`, `::` becomes `:?` and `##[` becomes `##?`, cut to `max` characters (default 80; `0` is no limit).
  - Output (stdout): the cleaned text, no newline.
  - Dependencies: `tr`.

- guards_clean_e text [max]
  - Purpose: `guards_clean`, with every backslash doubled, for a value in a message printed with `echo -e` (`log_info`, `log_warn`, `log_error`). There `\n\x3a\x3aerror\x3a\x3ax`, which `guards_clean` leaves alone, prints a line that starts with `::error::`. `max` counts before the doubling.
  - Output (stdout): the cleaned text, no newline.
  - Dependencies: `sed`, `tr`.

- guards_typed_e text
  - Purpose: Print the text with every backslash doubled and nothing else changed, so `echo -e` (`log_info`, `log_warn`, `log_error`) prints it as it was typed: `printf "a\nb"` stays on one line. For a value the caller of the script wrote, such as a command. It does not make untrusted text safe: that is `guards_clean_e`.
  - Output (stdout): the text, no newline added.
  - Dependencies: `sed`.

- guards_log_untrusted prefix file...
  - Purpose: Print the files on stderr so that no line is a workflow command: a CR before the LF is dropped, any other CR starts a new line, every line starts with `prefix: `, `##[` becomes `##?`, and the last line ends with a newline. When `GITHUB_ACTIONS` is set the block sits between `::stop-commands::<token>` and `::<token>::`; the token is 32 random hex digits, new on every call, and the closing line is always a line of its own. A missing, unreadable or empty file is skipped; when all are, nothing is printed.
  - Args: `prefix` is letters, digits, space, `.`, `_` and `-`, starting with a letter or digit.
  - Returns: 0; 2 on a bad prefix. A log that cannot be read is not an error.
  - Dependencies: `od`, `tr` and `/dev/urandom` for the token.

- guards_run_untrusted [--keep-stdout] prefix command [args...]
  - Purpose: Run the command (a program or a shell function) and print its stdout and stderr on stderr, line by line while it runs, the way `guards_log_untrusted` prints a file. A command that prints nothing adds no line, not even the `::stop-commands::` pair. With `--keep-stdout` the command's stdout is left alone, for `> file` or `$(...)`, and only its stderr is printed that way.
  - Args: `prefix` as for `guards_log_untrusted`.
  - Returns: the command's exit code, whatever `errexit` and `pipefail` are in the caller; 2 on a bad prefix or no command.
  - Notes: The command runs in a subshell (a `cd` or a variable it sets does not reach the caller), with `set -e` as the caller has it, and reads the caller's stdin. Its stdout and stderr are pipes, not a terminal, and `--keep-stdout` uses file descriptor 3. The call returns when the command does: a process the command left running in the background is not waited for, what it prints later is not shown, and its next write to that output fails (redirect a background server's output yourself). In Actions, workflow commands are off from the command's first line to its end, also for the caller's own output on stdout: print annotations before or after. A job killed in between leaves the block open. The lines pass through a bash loop: tens of thousands a second, so a tool that prints millions of lines is slowed down.
  - Dependencies: `od`, `tr` and `/dev/urandom` for the token.
