# Security gates in the git hooks

The shared hooks refuse prohibited content before it leaves the machine.
Foxguard blocks new findings at or above its block level (default `high`),
and scanner diagnostics stay local:

| step | hook | on a hit |
|---|---|---|
| private repository names in a public repository (`check_private_names.sh`) | `commit-msg`, `pre-push` | block |
| credentials, through gitleaks (`check_sensitive.sh`) | `pre-commit`, `commit-msg`, `pre-push` | block |
| personal identifiers and PII (`check_sensitive.sh`) | `pre-commit`, `commit-msg`, `pre-push` | block |
| scanner results in staged blobs, outgoing history, tags and metadata | `pre-commit`, `commit-msg`, `pre-push` | block |
| foxguard static analysis of the changed files | `pre-push` | block on a new finding at or above the [block level](#block-levels); warning otherwise |

Order in `pre-push`: deletions-only and nothing-to-send shortcuts (a ref
already at the remote's commit sends nothing; when git sends no ref lines at
all, as for an up-to-date or rejected push, the commits of `HEAD` that the
remote does not have are checked instead, and with none the push passes),
private names, credentials,
personal identifiers and PII, foxguard, then hygiene and lint of the changed
files (`scripts/push_checks.sh`), then the repository's own `.githooks/pre-push`
(which still gets the ref lines). No tests run on push unless the repository
opts in ([Tests on push](git-hooks.md#tests-on-push-for-repositories-with-no-ci-test-gate)): `make test` or
`./dev test`. A repository hook cannot skip the checks: it runs after them. The
security steps live in `scripts/security_hooks.sh`; hygiene and lint are listed
in [What a push checks](git-hooks.md#what-a-push-checks).

## check_sensitive.sh

```bash
scripts/check_sensitive.sh --range origin/main..HEAD     # commits: added lines + messages
scripts/check_sensitive.sh --staged                      # the index
scripts/check_sensitive.sh --file pr-body.md             # a PR or issue body
gh pr view 12 --json body -q .body | scripts/check_sensitive.sh --stdin
scripts/check_sensitive.sh --list-identifiers            # what is checked, counts only
```

Content checks read added text. Filename and outgoing ref checks also cover
empty files, branches and annotated tag names. A commit that deletes a value passes; a push that
adds a value in one commit and removes it in the next is still refused, because
the push publishes both commits. Rewrite the commit that added it.

A pure rename checks the new filename. A merge commit is read as a combined diff: only
lines it adds against every parent (a conflict resolution) count; the rest
came from a parent, which is checked as its own commit. A pushed annotated tag
adds its message (without the signature). A binary file has no lines to read:
it is named as `binary file not checked`, never skipped silently.

A missing private-name list, gitleaks or checker script refuses the push; it
is never reported as "push allowed". Build the list and
install gitleaks before retrying. Mandatory checks cannot be bypassed with environment overrides.

A push checks what the target remote does not
have: a new branch is compared with that remote's refs only, so a commit
already on another remote (a private one) is still checked; a push to a bare
URL checks the branch's whole history. Private names are judged against the
push target's visibility, not origin's.

| exit | meaning | commit and push |
|---|---|---|
| 0 | check completed without a blocking issue | continue |
| 1 | prohibited content | refuse |
| 2 | check could not complete | refuse |

`SECURITY_GATE_ALLOW_UNCHECKED` and `SENSITIVE_ALLOW_UNCHECKED` do not permit an
unchecked commit or push. Repair the missing checker, scanner or input first.

### What it looks for

- **Credentials**: gitleaks on the pushed commits (`gitleaks git --log-opts`,
  or `detect` on gitleaks 8.18 and older), the staged changes, or the file. A
  committed `.gitleaks.toml` is ignored: the default rules always apply. Which
  gitleaks runs: see [Which scanner runs](#which-scanner-runs).
- **Personal terms**: every line of
  `${XDG_CONFIG_HOME:-~/.config}/script-helpers/sensitive-terms.txt`
  (`SENSITIVE_TERMS_FILE` overrides). One term per line, `#` comments, mode
  `0600`. It is never generated and never committed, so nothing can overwrite
  it. Put there what identifies you and is not a repository name: addresses,
  a VPN provider, a street, a family name.
- **This machine**, read at each run: non-loopback IPv4 and IPv6 addresses,
  default gateways, MAC addresses, the hostname and FQDN, the home directory.
  Loopback and Docker, bridge, veth and virbr interfaces are skipped. The
  public IP is checked only when cached:
  `scripts/check_sensitive.sh --refresh-public-ip` fetches it once (https only, 3 retries). A push makes
  no network call.
- **PII**: email addresses, phone numbers, US social security numbers, payment
  card numbers (Luhn-checked, known test numbers pass).

A MAC address is matched written with `:` or `-`. Terms match whole tokens,
case-insensitive: a term `192.0.2.10` matches
`192.0.2.10:8080` but not `192.0.2.100` or `1.192.0.2.10`. These pass:
RFC 5737 addresses (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`),
`2001:db8::/32`, addresses at `example.com`/`.org`/`.net`, `.test`, `.invalid`,
`noreply` addresses including `users.noreply.github.com`, and the git
identity's own email.

Values are never printed. A term is cited by its line in the terms file, a
machine identifier by its kind, a PII hit masked (`jan***om`).

### Allowing a false positive

Each allow is printed, so it shows in the output:

| how | scope |
|---|---|
| `sensitive:allow` on the line | that line (PII and terms) |
| `.git/sensitive-allow`, one value or `@domain` per line | that clone (PII only; local, never committed, so cloned content cannot allow itself) |
| `SENSITIVE_ALLOW="a@example.org,@example.net"` | one run |
| `gitleaks:allow` on the line | credentials, that line |
| `.git/gitleaksignore`, gitleaks fingerprints | credentials, that clone (a committed `.gitleaksignore` is ignored here, so a commit cannot list its own key; `preflight.sh`'s secret scan still reads it) |

`--no-inline-allow` ignores both `sensitive:allow` and `gitleaks:allow`.
Mandatory commit, push and publication checks use it: text cannot approve its
own suppression. The standalone checker retains inline allowances by default.

## foxguard

foxguard is a static-analysis scanner,
[0sec-labs/foxguard](https://github.com/0sec-labs/foxguard). The hook runs it on
the files a push adds or changes, as they are at the pushed tip. Every
diagnostic line is captured in an owner-only report outside the checkout. The
local hook shows that report path; inspect it locally. CI shows no path or
scanner output.

### Block levels

| `security.foxguardBlock` | A push is refused on a new finding of severity |
|---|---|
| `off` | never: findings, a missing foxguard, a failed scan and a file foxguard could not read are warnings |
| `critical` | critical |
| `high` (default) | high or critical |
| `medium` | medium, high or critical |
| `low` | any |

```bash
git config security.foxguardBlock medium     # in the repository
SCRIPT_HELPERS_FOXGUARD_BLOCK=critical git push
```

- **New** means at the pushed tip and not at the base: the commits next to the
  push that the remote already has (the remote's old tip for an update; for a
  new branch, where it leaves the remote's tracking refs). Findings are matched
  by rule, file and snippet with whitespace collapsed, not by line, so a finding
  that only moved is not new. A finding below the level, or already at the
  base, is a `WARNING`. With no base (a push to a bare URL, or tracking refs that
  do not describe the push target), every finding counts as new.
- **Precedence**: when both are set, the stricter applies, so the environment
  can tighten a repository's setting but not weaken it. Neither set: `high`.
- **A value that is not a level** (`git config security.foxguardBlock nope`)
  refuses every push; it is never read as `off`. `setup-hooks.sh --status`
  shows the effective level (`foxguard_block=` with `--porcelain`).
- **Fail closed**: at any level but `off`, the push is refused when the pinned
  foxguard is missing (install it: `setup-hooks.sh --install-foxguard`), when the scan
  fails, or when foxguard skips a changed file it should read (a parse error, a
  file over its 1 MB limit). A file type foxguard has no rules for is not a skip.
  foxguard knows an extension in lower case only; a file such as `app.PY` or
  `x.Js` still runs, so it is scanned as a copy with the extension in lower
  case and reported under its own name. `.C` and `.H` are scanned as C. One
  that does not parse as C is C++, which foxguard does not read: it is named
  as `not scanned` and does not refuse the push. When the base copy was such
  a file, a finding in the new one blocks as `the base copy could not be
  scanned`.
  foxguard tells a language by the extension, and a script runs by its first
  line: a file foxguard does not read for its name (`bin/deploy`, `tool.cgi`)
  that starts with `#!` and names `sh`, `bash`, `dash`, `ash`, `python*`,
  `pypy*`, `ruby`, `node`, `nodejs` or `php` (after `env`, its options and
  assignments) is scanned as a copy named with that language's extension
  (`deploy.sh`) and reported under its own name. One foxguard cannot parse
  is a template as often as not (`entry.sh.j2`, `run.erb`), or shell
  foxguard does not read (Gradle's `gradlew`: `for arg do`): it is named as
  `not scanned` and counted, and does not refuse the push, and as a base
  copy it is unscanned. Only a parse error is taken so: such a script that
  is too large or not UTF-8 refuses the push. A script in
  another language (`zsh`, `perl`) is not a skip. At `off` no copy is
  scanned: such a script is named as `not scanned: <path> (script)`.
  A file whose first line cannot be read is a skip and refuses the push
  (at `off`: `not scanned: <path> (cannot read)`).
  A `#!` line whose interpreter cannot be told (none named, or `-S` text
  with quotes, `\` or `$`) is named as `not scanned` and does not refuse
  the push.
  A working file the hook cannot write under `TMPDIR` (the file lists and
  maps, the list of skipped files, the base list, the configs, the copy of a
  file to scan) refuses the push too: a short list is never read as "nothing
  to scan" or "nothing skipped". The lists are counted and each copy is read
  back after the write, so a tool that loses its output without an error is
  caught as well.
- **Which files**: every file the tip adds or changes against the base,
  merges and type changes included; a renamed file is compared with its old
  path. Occurrences are counted per rule, file and snippet: an added copy of a
  flagged line is new, one that only moved is not. Without a base, every file
  of the tip. Each file is scanned on its own, so hidden paths and the ones
  foxguard skips as noise in a directory scan (`vendor/`, `node_modules/`,
  `build/`, `dist/`) are read too, each as a copy. A copy keeps the
  directories of the file, each with `d_` in front: foxguard tells an nginx
  or Apache config by its path, so `nginx/build/site.conf` is scanned as
  `d_nginx/d_build/site.conf`. A file foxguard calls noise by its name
  (`app.min.js`) is scanned as a copy named `app._min.js`: the rest of the
  name stays, because foxguard tells some files by it (`nginx.conf`,
  `Dockerfile.dev`, `haproxy.cfg`, `Cargo.lock`). Each is reported under its
  own name. foxguard calls only a file type it knows noise, so one that no
  copy got read is a skipped file (`noise path`), never a silent pass. A skipped
  file is named, with the cause. At `off` no copy is scanned: each changed
  file is scanned where it is, under the foxguard config of the working tree,
  so the warnings are those of `foxguard <file>` run by hand. A file foxguard
  does not read there is printed as `not scanned: <path> (<reason>)` and
  counted in a warning: `noise path` (a noise path or a noise name),
  `upper-case extension` (`app.PY`; whether foxguard reads the name in lower
  case is asked of an empty file under `TMPDIR`, and nothing of the file is
  copied), `parse error`, or foxguard's own reason. A file type it has no
  rules for is not named. A blocking level scans those files. A control character in a
  printed file name is shown as `?` (in a finding: `\xNN` or `\uNNNN`), so a
  carriage return in a name cannot draw over the line that reports it. At
  `off` the lines of foxguard's own report are shown the same way, without
  its progress; a message of its own (an unknown rule id in the config) is
  shown. The
  same goes for the C1 controls and the characters that reorder, hide or
  break text (U+202E, U+200E, U+200B, U+2028 and the like).
  A changed path with a tab or newline refuses the push. So does one whose
  name is not valid UTF-8, which foxguard cannot be given: the path is
  printed with the odd bytes as `\xNN`, and the remedy is to rename it. Two
  changed paths that are one file where the hook writes its copies (names
  that differ only in case or in Unicode form, under a `TMPDIR` on macOS or
  Windows, or a file named as a directory of the other path) refuse the push
  as well, because one of them could not be scanned:
  rename one, or point `TMPDIR` at a case-sensitive file system. On a
  case-sensitive file system both are scanned. Ignore files
  (`.ignore` and the like) are not written to the scanned tree, so a push
  cannot hide its own files. Inline suppressions (`# foxguard: ignore`, the word
  `foxguard` in any case) are defused in every scanned copy, so a push cannot silence a finding it adds; a
  suppressed finding the base already has is a `WARNING`.
- **A base copy foxguard could not read** (a parse error, or over 1 MB) says
  nothing about what was already there. A finding at or above the level in
  that file at the tip blocks; the block names the reason, and the base skip
  is printed. Review the file, and if the findings are not new, push again
  with `SCRIPT_HELPERS_FOXGUARD_ALLOW_UNSCANNED_BASE=1`: for that push they
  are a `WARNING` that names the override. Only the value `1` turns it on. It
  covers only files whose base copy was skipped: a new finding in any other
  file still blocks. With several bases, a file counts as skipped only when
  every base that has it skipped it. A base without the file says nothing
  about it (a symlink, submodule or directory at that path is not "without":
  the finding then blocks as new); a base that read its copy still judges the file, and a file no
  base has is new. A base that was not scanned skipped nothing: when
  the scan of a base fails, or the push has more than 8 bases, the override
  covers no file and the block says so. Once the readable copy is on the remote, the file is
  compared as usual and a new finding blocks, override or not.
- **Config**: the foxguard config (`.foxguard.yml` and the other names) is read
  from the base (the first boundary commit when there are several), never from
  the pushed commits, so a push cannot disable the rules that judge it. No base, or no config there: none. A push that adds or
  changes the config gets a `WARNING` that it takes effect once on the remote.

`scripts/foxguard_push_compare.py` does the matching on foxguard's JSON reports.

Which foxguard runs: see [Which scanner runs](#which-scanner-runs).

### Which scanner runs

The pins are the minimum: `CI_DEFAULT_GITLEAKS_VERSION`,
`CI_DEFAULT_FOXGUARD_VERSION` and the `CI_DEFAULT_*_SHA256_*` values in
`lib/ci_defaults.sh`. An older scanner has an older rule set, finds less, and
the scan still reports clean, so it is not run. Lookup order:

| gitleaks | Used when |
|---|---|
| `GITLEAKS_BIN` | set; run as given, its version is not checked |
| `gitleaks` on `PATH` | `gitleaks version` reports the pinned version or a newer one of the same major |
| `~/.cache/script-helpers/gitleaks/<pinned version>/gitleaks` | it exists |
| `gitleaks` on `PATH` | it reports a newer major; runs with a warning |

| foxguard | Used when |
|---|---|
| `FOXGUARD_CMD` | set; run as given, not checked |
| `~/.cache/script-helpers/foxguard/<pinned version>/foxguard` | its SHA-256 is the pinned one |
| `foxguard` on `PATH` | `foxguard --version` reports the pinned version or a newer one |

A version on `PATH` is compared as `[v]X.Y.Z` (`lib/scanner.sh`, one rule for
both tools):

| Version on `PATH`, against the pin | Result |
|---|---|
| equal (`8.30.1` or `v8.30.1` for a `v8.30.1` pin) | used |
| newer, same series (`8.44.0`; `0.14.7` for a `0.14.2` pin) | used |
| newer, breaking series: another major, or another minor of a `0.x` pin (`9.0.0`; `0.15.0`) | used, with a `WARNING` naming the found version, the pin and the install command |
| older (`8.18.4`; `0.14.0`) | not used |
| not `[v]X.Y.Z`: a prerelease (`8.31.0-rc1`), a dev build, no output | not used |

`GITLEAKS_BIN` and `FOXGUARD_CMD` are explicit overrides: whatever they name is
run, at any version, with no warning.

A scanner on `PATH` that is not used is replaced, not repaired: the pinned
release is downloaded, checked against its SHA-256 and put in
`~/.cache/script-helpers/`, with a message such as
`/usr/bin/gitleaks is gitleaks 8.18.4, older than the minimum v8.30.1; installing the pinned gitleaks v8.30.1 into the cache.`
The copy on `PATH` (brew, apt, scoop) is not touched. Nothing is installed in
CI or with `SCRIPT_HELPERS_NO_AUTO_INSTALL=1` (`PREFLIGHT_NO_INSTALL=1` for
preflight), and when the install fails (offline, a download that does not match
the pin) the result is the one for a missing scanner: the commit or push is
refused (foxguard at `off`: a warning), naming the binary passed over, for example
`Foxguard check failed: /usr/local/bin/foxguard is foxguard 0.14.0, older than the minimum 0.14.2.`

Also missing: another cached version (`foxguard/0.14.0/` next to a `0.14.2`
pin) and a cached foxguard with another SHA-256.

`check_sensitive.sh`, the pre-push hook, `ci_security.sh`, `foxguard_report.sh`,
`preflight.sh` and `preflight.ps1` use this lookup (the last four without the
two overrides); `setup-hooks.sh --status` reports its result. `preflight.ps1`
installs like `preflight.sh` (`ci_security.sh --install-gitleaks` /
`--install-foxguard`); a scanner still unusable after that is a `SKIP` with the
install command. `check_sensitive.sh` needs the `lib/` beside it for the pin:
the hook copies `setup-hooks.sh` stages carry it, and a lone copy of the script
refuses the credential scan instead of running an unchecked gitleaks (set
`GITLEAKS_BIN` to run one as given).

Install the pinned releases yourself:

```bash
bash scripts/setup-hooks.sh --install-gitleaks --install-foxguard   # or: scripts/ci_security.sh --install-gitleaks / --install-foxguard
```

No download is piped into a shell: an installer reads a file `fetch_to_file`
wrote, after its SHA-256 or (for an apt or rpm repository key,
`fetch_verified_gpg_key`) its fingerprint matched the pin.
`tests/deps_node_test.sh` fails on a `curl ... | bash` line in `lib/`,
`scripts/`, `templates/` or `bin/`.

The library's own code follows one convention where a caller's argument reaches
`curl`, `eval`, `rm`, `mv`, `source` or a path: check the value first, then copy
it with `printf -v <var> '%s' "$1"` and pass only the copy on. foxguard does not
follow taint through `printf -v`, so the copy reads as clean. Each such line
carries the comment `# checked above; printf -v marks the validated copy for
the scanner`. A foxguard release that tracks `printf -v` flags these lines again;
the check before each one is what makes them safe, not the copy.

## Workflow actions

`scripts/check_workflow_actions.sh` checks `.github/workflows` (or the files and
directories it is given) and exits 1 on any of:

| refused | allowed instead |
|---|---|
| a `uses:` outside the list | `actions/<name>@<40-hex sha>`, `github/<name>@<40-hex sha>`, `nikolareljin/ci-helpers/<path>@production`; owner and name lowercase |
| `actions/checkout` without `persist-credentials: false` in its step | pass the token to the one step that pushes, through its `env` |
| `secrets: inherit` | name each secret the called workflow needs |
| a flow-style step such as `- {uses: ...}` | write the step in block style |

A checkout that must keep the token says so on its `uses:` line:
`# persist-credentials-exception: <reason>`. An empty reason is refused.
Exit 2: unknown option, missing path, or no workflow file. CI runs it as
`make lint-workflows`.

## Auditing and cleaning a repository's history

A push checks what it sends. Some decisions need the whole history instead:
every commit, message, tag and file a repository ever held, on every branch.
`scripts/prepare_public.sh` audits all of it, builds a cleaned copy, and
re-checks the copy.

It works only on mirror clones in a work directory it creates, never writes
to the source, and never pushes. The source repository is left as it is; the
cleaned copy goes to a new repository.

```bash
# 1. Mirror, archive, audit every ref and every commit
scripts/prepare_public.sh audit --source ~/src/my-repo --work ~/audit/my-repo
#    -> report.txt / report.json: each hit with ref, commit, path, line, check,
#       and for a name hit the name; "Names found" sums them up with their codes

# 2. Choose what the copy keeps, then build it
scripts/prepare_public.sh plan-example > plan.txt     # edit it
scripts/prepare_public.sh clean --work ~/audit/my-repo --plan plan.txt
#    -> public.git, and changes.txt: each commit old -> new and what it changed
#       (files, message, identity; "parents" when only an earlier commit did)

# 3. Re-run the full audit on the copy; exit 0 only with zero hits
scripts/prepare_public.sh verify --work ~/audit/my-repo
```

| Check | Tool | Over |
|---|---|---|
| listed repository names | `check_private_names.sh --strict-ambiguous` | branch and tag names, added lines, file names, the printable text of binary files, commit and tag messages, identities |
| credentials | gitleaks (through `check_sensitive.sh`) | all refs, full history |
| personal terms, machine identifiers, PII | `check_sensitive.sh` | the same |
| machine names in author and committer emails (`@host.local`, `@localhost`) | this script | identities |
| static analysis (advisory, never a hit) | foxguard | the default branch on `audit`, every branch of the copy on `verify` |

The repository's own name is not a hit (`--self <name>`, by default the
source's directory name). A check that cannot run (no name list, no gitleaks)
makes the result exit 2, never a clean pass. A name your allowlist frees (an
everyday word that is also a repository name) is checked only in the shape of a
repository reference (`name.git`, "the name repo", `cd name`, a projects path,
`host/owner/name`), and a hit is a failure here; the report lists each such
name, so you can search for the plain word by hand. Content the
history does not hold is not checked either, and the result is exit 2: a Git
LFS file (only its pointer is in the history) and a binary file version over
50 MB. Drop those paths in the plan, or check them by hand.

The work directory, the mirror, its archive and the reports are readable by
you only (mode 0700/0600). Reports show the line around a listed name;
credentials and PII appear masked.

The plan file lists the refs the copy keeps (`ref refs/heads/main`), paths to
remove from all history (`drop`), paths to rename (`rename old==>new`), text
to replace in files and messages (`replace name==>CODE`, in `git filter-repo`
syntax) and `.mailmap` lines for authors (`mailmap`). Every other ref is left
out. A `drop` or `rename` path that is not in the history is refused, since a
mistyped path would leave the file in the copy. A plan that leaves no commit is
refused. Commit and tag signatures are not kept: the rewritten history is
unsigned. `clean` needs [git filter-repo](https://github.com/newren/git-filter-repo).

After `verify` passes: create the new repository, protect it, then push
`public.git` to it. Issues, pull requests and releases are not carried over;
recreate any that matter from reviewed text. To review history findings in an
editor, the [leak-lock](https://nikolareljin.github.io/leak-lock/) VS Code
extension shows secrets across the whole history.

## Turning it on

### In one repository (the default)

```bash
bash <script-helpers>/scripts/setup-hooks.sh                 # git hooks
bash <script-helpers>/scripts/setup-hooks.sh --claude-repo   # Claude Code hook, this repository only
bash <script-helpers>/scripts/setup-hooks.sh --uninstall     # undo the git hooks (add --claude-repo for the Claude hook)
```

Only untracked files change: keys in `.git/config`, `.claude/settings.local.json`
(listed in `.git/info/exclude`), and the hook copies outside the repository.
`git status` is the same before and after, and `--uninstall` restores the old
values. A tool that sets up many repositories (git-lantern) runs these per
repository.

Hooks that already run here keep running:

| Before setup | After setup |
|---|---|
| no hooks, and the hooks bundled with the `setup-hooks.sh` that runs | `core.hooksPath` points straight at them |
| committed `.githooks/`, or another (older) vendored script-helpers | chained: the current checks first, then those hooks as the target. A clone set up directly at them before reports `unscanned=yes`; `--repair` chains it |
| executable hooks in `.git/hooks` | chained |
| a local `core.hooksPath` from another tool (husky, an employer's tooling) | saved as `script-helpers.previous-hooksPath`, chained |
| a global `core.hooksPath` (an employer's, or `--global`) | chained; the global value is not touched |

Chained means `core.hooksPath` points at a per-repository copy of the wrappers
in `<data>/script-helpers/repo-hooks`, one for every git hook name, and each
runs, in order, stopping at the first failure:

1. the security checks, in your own repositories only (your GitHub account and
   the organisations in `script-helpers.owners`);
2. this repository's committed hooks (`script-helpers.hooks-target`);
3. what git ran before: the saved local `core.hooksPath`, else the global one,
   else `.git/hooks`, with git's arguments and stdin.

So a hook name only the other tool has (`commit-msg`, `post-checkout`) still
runs, and so does a hook added later to `.git/hooks` or to the saved path.

If another tool later rewrites or removes `core.hooksPath` (`husky install`,
`pre-commit install`), its hooks run and ours stop until repaired:

```bash
bash <script-helpers>/scripts/setup-hooks.sh --status --porcelain   # taken_over=yes
bash <script-helpers>/scripts/setup-hooks.sh --repair               # chain again
```

`--repair` makes the new value the previous one, so both run, and keeps the
value it replaced as `script-helpers.previous-hooksPath-history`. `--uninstall`
then restores the new tool's value: the setup that was there just before.
`--status --porcelain` prints one tab-separated line (`mode`, `taken_over`,
`core_hooksPath`, `expected`, `previous`, `target`, `claude_repo`, `global`,
`agents`, `unscanned`, `broken`) for tools that check many repositories.

`broken=yes` means `core.hooksPath` names a missing directory (a branch
without the hooks, a deleted copy), or the directory our setup points at has no
`pre-push`. No push checks run then, and git prints nothing. `--repair` sets it
up again. A repository's own hooks directory with only a `pre-commit` is not
broken.

Not reachable from git: hooks an IDE runs itself (a JetBrains or VS Code
pre-commit check) and server-side hooks. They are never touched, so they keep
working, but nothing here runs alongside them.

### On a whole machine (optional, off by default)

None of this changes code in any repository: it writes `~/.gitconfig`,
`~/.claude/settings.json` and copies outside every repository. It does change
what runs in every repository on the machine, so it is opt-in.

```bash
git config --global script-helpers.owners <your-github-user-or-org>[,<another>]
# Not needed for your own account when gh is signed in: setup records it as
# script-helpers.github-user. owners adds organisations.
bash <script-helpers>/scripts/setup-hooks.sh --global
bash <script-helpers>/scripts/setup-hooks.sh --status
```

`--global` copies the hooks and their own copy of the check scripts to
`${XDG_DATA_HOME:-~/.local/share}/script-helpers/git-hooks`, prints the current
global `core.hooksPath`, saves it, and points the global value at the copy. Each hook there calls `scripts/global-hooks/dispatch.sh`,
which runs the checks and then the hooks that were set before. The
copy does not depend on any checkout; run `--global` again to update it.

- Checked: a repository where the URL being pushed to (`pre-push`) or any
  fetch or push URL of any remote is on github.com under one of the owners:
  `https://github.com/<owner>/<repo>` (with or without `.git` or user info),
  `git@github.com:<owner>/<repo>`, `ssh://git@github.com/<owner>/<repo>`.
  Host and owner must match exactly, case-insensitive: `<owner>-fork` is
  another owner.
- Fails closed (`scripts/owner_scope.sh`): a URL that does not parse but has an
  owner as a whole path segment (`https://github.com.evil/<owner>/x`, a mirror
  on another host) is checked; remotes that cannot be listed mean checked.
  `SCRIPT_HELPERS_OWNERS` overrides the git config.
- Every other repository (another org, a fork of someone else's, no remote
  and a push elsewhere) gets a pure pass-through: the hook git would have run
  without the install runs (see Chaining) and nothing is added.
- No GitHub account or owners configured: `--global` refuses (exit 2), and an installed hook
  passes everything through with one notice per push.
- Chaining: after the checks, the hook git would have run without the install
  runs, with git's arguments and stdin, and its exit status is the hook's: the
  previous global hooks directory's `<hook>` if one was set, else an executable
  `.git/hooks/<hook>`. Committed hooks (`.githooks/<hook>`,
  `scripts/git-hooks/<hook>`, or a relative earlier `core.hooksPath`) run only
  in an owner's repository whose clone opted in locally with
  `git config --local script-helpers.trust-repo-hooks true` (the per-repository
  `setup-hooks.sh` sets it). Anywhere else they never run: that would execute
  code from whatever was cloned, which git does not do by itself. The checks
  and the scope logic always come from the installed copy, never from the
  repository.
- A repository with its own `core.hooksPath` ignores the global value. Run
  `setup-hooks.sh` in it: its own hooks are kept and chained (see above).

`bash <script-helpers>/scripts/setup-hooks.sh --global --uninstall` restores
the saved value (or unsets it) and removes the copy.

### Claude Code

Scope: the hook checks a command only when the session's repository (the
payload `cwd`) has its origin on github.com under a configured owner. The
origin is read as git uses it (`git remote get-url origin`, so
`url.<base>.insteadOf` aliases apply) and judged as the git hooks judge a URL:
one that does not parse but names an owner as a path segment
(`ssh://github.com/<owner>/x`, port 443) is in scope. Anywhere else (another owner, no repository, no usable `cwd`, no owners) it
exits 0 and does nothing. The command is not read to widen or narrow that, so
a command run from elsewhere that acts on an owner's repository (`cd`, `-C`,
`-R`, `gh api`, `curl`, a path) is out of scope by the owner's decision; that
repository's `pre-push` hook still covers its pushes.

In scope, `scripts/claude-hooks/pretooluse_private_names.sh` also runs
`check_sensitive.sh` on the text of a `gh pr create`, `gh issue comment`,
`git commit -m` and the like, and refuses the tool call on a hit.
It reads `-b`/`--body`, `--body-file`, `-t`, `-m`, `-F`, `gh api -f`/`-F`/
`--raw-field` (and `key=@file`), `--notes`/`--notes-file`, attached short
values (`-b'text'`), and sees the command behind `VAR=value`, `env` and git's
global options. `git tag -m` counts as publishing. `--no-verify` on a commit
or push is refused, and so is its short form `git commit -n` (also in a
cluster such as `-an`).

Every Bash call is also checked as a whole, whatever it looks like, because a
parser of shell commands always misses some shape bash runs (`bash -c`,
`$(...)`, backticks, quoting such as `g''it`, aliases):

- the whole command text, also with quotes and backslashes removed, plus every
  file it names that can be read (`--body-file X`, `-F X`, `@X`, `< X`), goes
  through the private-name check and `check_sensitive.sh --no-machine
  --no-inline-allow`. Paths after `cd` and `-C` are left out of the text.
  In scope, private names are checked in every command except one contained
  in a private repository (below): agents cite a private repository by its
  code in command text, never by name.
- contained: the private-name check is skipped (the sensitive-data checks
  still run) when the command, as the hook reads it, stays inside one
  repository whose every remote is a network URL listed `private` in the name
  list (a local path remote is never contained). A leading `cd` picks that
  repository; every other `cd`, every path (symlinks resolved, also inside a
  value such as `--opt=/x` or `-t..`) and every `gh -R`/`--repo` must stay in
  it, outside its git dir and outside any nested repository. `cd` takes only
  `/`, `./`, `../` or `~` paths (no
  `cd -`, no `CDPATH` lookup, no `~+`, `~-` or `~user` anywhere), and only at
  the start or after `;`, `&&` or `&`, with `&&` or the end of the command
  after it: elsewhere the next command can run in the old directory. After a
  `git` command that can rewrite the work tree (`checkout`, `switch`, `merge`,
  `pull`, `stash`, ...) or a `cp` or `mv` (they carry symlinks), only
  commands that cannot write count, without a redirection (no `cd`, `cp`,
  `mv`, `touch`, `mkdir`, `sort`, `uniq`, `file`): a path checked while
  missing can be a symlink by then. Only these commands count: `cd ls cat
  head tail wc grep rg sed diff sort uniq cut tr echo printf true pwd stat
  file mkdir touch cp mv`, `sed` only as `sed -n <a>,<b>p`, `rg` without
  `--pre`,
  `--hostname-bin` or `-z` (also inside `-iz`), `sort` without
  `--compress-program` or a prefix of it, `git` with a local subcommand
  or `push`/`fetch`/`pull` to a named remote (no `-C`, `-c`, `--git-dir`,
  `--output`, `--exec`, `-x`, `-O`, `--upload-pack`, `--receive-pack`,
  `--recurse-submodules`, or any prefix of those that git would accept), and `gh
  pr|issue create|edit|comment|view|list`. No `$`, backtick, backslash, glob,
  newline, `(`, `{`, operator other than `&& || ; | &` and redirections, or
  `VAR=value` prefix. Anything else, including a private file sent as the body
  of an issue in a public repository, gets the full check. Shell aliases,
  functions and `PATH` are trusted, as everywhere in this hook.
- refused outright: `--no-verify`, `git commit -n`, a `core.hooksPath`
  override (`-c`, `GIT_CONFIG_*`); a command that sets the gate's own
  overrides or configuration (`SECURITY_GATE_ALLOW_UNCHECKED=`,
  `SENSITIVE_ALLOW=`, `PRIVATE_NAMES_ALLOW=`, `HOME=`, `export ...`,
  `script-helpers.owners`, writing the allow, terms or name lists); and
  `eval`, `xargs`, `source` or a variable as the command next to a publishing
  verb. Overrides count only from the hook's own environment, set by the
  user.

The private-name check takes seconds on a large list, so a cheap test runs
first: if no listed name occurs in the text in any case, with `-`, `_`, `.`
and spaces ignored, the full check is not needed. The full check is one awk
pass over the list. Measured on a 4,800-name list: about 180 ms per ordinary
command, about 250 ms for a command that names a listed repository (about 14 s
with the old per-name loop). `tests/claude_hook_destinations_test.sh` holds a hit against
5,000 names under 2 s (5 s under Git Bash on Windows).
Nothing is allowed without that scan: another tool's payload (Write, Edit, if
the hook is wired to them) is scanned as every string of its input; a payload
that is not valid JSON or not UTF-8, or a machine without python3, has the raw
payload scanned, and a publishing command there is refused as "could not
check". The script's header lists every remaining way it allows a call. A check that could not run (no private-name list,
gitleaks missing, a checker error) refuses the call; only
`SECURITY_GATE_ALLOW_UNCHECKED=1`, set by the user, lets it through. A body
it cannot read (`--body-file -`, a missing file) and an unreadable payload for
a publishing command count as "could not check". The checkers' exit codes map
one to one: 0 allows, 1 refuses with the reason, 2 refuses as above.

### Other AI agents: Codex, Gemini, Copilot CLI, Cursor

The same check runs before each shell command these agents issue, through
`scripts/agent-hooks/agent_hook.sh <agent>`: it reads the agent's payload,
runs the Claude hook on the command, and refuses in the agent's own terms
(exit 2, plus its deny JSON). `--agent` writes that hook into each agent's
own hook file with `scripts/agent-hooks/merge_agent_hooks.py`, and `--claude`
writes the Claude Code one into `settings.json` with
`scripts/claude-hooks/merge_settings.py`; both keep every other key and hook.
If the check cannot run, the command is
refused, since Cursor otherwise lets a command through on a crash.

```bash
bash <script-helpers>/scripts/setup-hooks.sh --agent-repo all          # this repository
bash <script-helpers>/scripts/setup-hooks.sh --agent-repo codex,cursor --uninstall
bash <script-helpers>/scripts/setup-hooks.sh --agent all               # this user
```

| Agent | Project file | Event (matcher) | User file |
|---|---|---|---|
| Codex | `.codex/hooks.json` | `PreToolUse` (`Bash`) | `~/.codex/hooks.json` |
| Gemini | `.gemini/settings.json` | `BeforeTool` (`run_shell_command`) | `~/.gemini/settings.json` |
| Copilot CLI | `.github/hooks/script-helpers.json` | `preToolUse` (`bash\|powershell`) | `~/.copilot/hooks/script-helpers.json` |
| Cursor | `.cursor/hooks.json` | `beforeShellExecution` (`failClosed`) | `~/.cursor/hooks.json` |

As with `--claude-repo`: the project file is listed in `.git/info/exclude`
before it is written, a tracked or symlinked file is refused, other hooks in
the file stay, backups go under `.git/script-helpers/<agent>-backups`, and
uninstall removes the file and directories only when this script created
them. Codex and Gemini run a new project hook only after you trust it (Codex:
`/hooks`). `--status --porcelain` lists them as `agents=`. On Windows the
command names Git Bash's `bash.exe` by full path (a bare `bash` can be WSL's),
and Copilot gets a `powershell` command as well, which is the one it runs there.
The payload's `cwd` decides scope; without one, the directory the agent ran
the hook from is used. An empty payload, or one that is not a JSON object, is
refused.

## Set it up on a machine

Per repository is the default: see "In one repository" above. The commands
below are the optional machine-wide install, both gates for your user: the git
hooks (`--global`) and the Claude Code hook (`--claude`). Rerun at any time; a
second run changes nothing, and a run from a newer checkout updates the
installed copy.

### Prerequisites

| What | Why | Check |
|---|---|---|
| bash, git | the hooks are bash scripts | `git --version` |
| Python 3 (`python3`, or `python` on Windows) | parses the hook payload and merges `settings.json` | `python3 --version` |
| Git for Windows (Windows only) | Claude Code runs hooks through Git Bash | `git --version` in PowerShell |
| owners | only their github.com repositories are checked | your `gh` account (recorded by setup as `script-helpers.github-user`), plus `git config --global script-helpers.owners` |
| gitleaks | secret scan; without it every command in your repositories is refused as "could not check" | `setup-hooks.sh --install-gitleaks` installs the pinned build |
| private-name list | `~/.config/script-helpers/private-names.tsv`; without it every command in your repositories is refused as "could not check" | `refresh_private_names.sh`; codes and the old names of renamed repositories come from `private-names-codes.tsv` (see [usage](usage.md#codes-and-renamed-repositories)) |

### Linux and macOS

```bash
git config --global script-helpers.owners <your-github-user-or-org>
bash <script-helpers>/scripts/setup-hooks.sh --all
bash <script-helpers>/scripts/setup-hooks.sh --doctor
```

### Windows

PowerShell:

```powershell
git config --global script-helpers.owners <your-github-user-or-org>
powershell -NoProfile -ExecutionPolicy Bypass -File <script-helpers>\scripts\setup-hooks.ps1 --all
powershell -NoProfile -ExecutionPolicy Bypass -File <script-helpers>\scripts\setup-hooks.ps1 --doctor
```

Git Bash: the same commands as on Linux. `setup-hooks.ps1` finds Git Bash
(`CLAUDE_CODE_GIT_BASH_PATH`, next to `git.exe`, or the standard install
folders) and runs `setup-hooks.sh` with the same arguments. Without Git Bash it
stops with exit 2 and names what to install.

A tool that runs `setup-hooks.sh` itself asks for the same Git Bash with
`setup-hooks.ps1 --print-bash`: it prints the `bash.exe` path and exits 0, or
exits 2 with the message above. Ask once per run and keep the path.

### What it writes

| Command | Writes |
|---|---|
| (none) | `core.hooksPath` and `script-helpers.*` keys in this repository's `.git/config`; when chaining, the wrapper copy in `<data>/script-helpers/repo-hooks` |
| `--claude-repo` | one entry in this repository's `.claude/settings.local.json` and a line in `.git/info/exclude`; the hook copy in `<data>/script-helpers/claude-repo-hooks`; backups in `.git/script-helpers/claude-backups` |
| `--global` | the hooks copy in `<data>/script-helpers/git-hooks`; global `core.hooksPath` (old value saved) |
| `--claude` | the hook copy in `<data>/script-helpers/claude-hooks`; one `PreToolUse` entry in `${CLAUDE_CONFIG_DIR:-~/.claude}/settings.json` (matcher `Bash`, timeout 60, `"shell": "bash"`, and `"onFailure": "block"` when `claude --version` is 2.1.295 or newer), after a `settings.json.bak-<time>` copy |
| `--all` | both |
| `--managed` | the entry in the OS managed settings file, and the hook copy in `script-helpers/` beside it (admin only, see below) |

`<data>` is `%LOCALAPPDATA%` on Windows, else `${XDG_DATA_HOME:-~/.local/share}`.
Every other key and hook in `settings.json` is kept; an older entry for the
same hook (another path) is replaced. A `settings.json` that is not valid JSON
is refused (exit 3) and left as it is. CRLF line endings and a BOM are kept.

`--managed` writes `/etc/claude-code/managed-settings.json` (Linux),
`/Library/Application Support/ClaudeCode/managed-settings.json` (macOS) or
`C:\Program Files\ClaudeCode\managed-settings.json` (Windows). No user or
project setting can turn that off. It needs an admin shell (`sudo bash
setup-hooks.sh --managed`, or an elevated PowerShell); without write access it
refuses with exit 2 and never runs sudo itself.

### Undo

```bash
bash <script-helpers>/scripts/setup-hooks.sh --all --uninstall      # or --global / --claude / --managed
bash <script-helpers>/scripts/setup-hooks.sh --uninstall            # in a repository: its git hooks
bash <script-helpers>/scripts/setup-hooks.sh --claude-repo --uninstall
```

This removes only the script-helpers entry and the installed copies, and
restores the saved global `core.hooksPath`.

### Troubleshooting

- `--status` shows what is installed and the prerequisites; `--doctor` also
  runs four probes through the installed hook, from a throwaway repository
  under the first owner, and prints the time each took: a private name from
  your list, an SSN-shaped number and a push that skips the hooks must each be
  refused for that reason, with the deny decision on stdout; `ls` must pass.
  A refusal for another reason (no name list, no gitleaks, a crash) is a
  failure, and the hook's own first lines are shown. The probed name is never
  printed.
- Without `"onFailure": "block"` (Claude Code older than 2.1.295), a hook
  that times out, or exits with anything but 0 or 2, lets the command run;
  `--status` and `--doctor` warn about it. Update Claude Code and run
  `--claude` again. The timeout is 60 s; the hook normally answers in well
  under 1 s. A `--doctor` probe near the limit means something is wrong.
- A refusal is exit 2 with the reason on stderr, and the same reason as a
  `PreToolUse` deny decision (JSON) on stdout.
- In Claude Code, `/hooks` lists the entry. Settings are read when a session
  starts: open a new session after installing.
- `no owners configured` (exit 2): sign in to `gh` and run setup again, or set the owners (above).
- A hook copy that was deleted fails open; `--doctor` reports it, and
  `--claude` reinstalls it.
- `--status` says `BROKEN` when the entry runs a file that does not exist, and
  `STALE` when it runs a file outside the installed copy, such as a checkout
  that a branch switch or pull changes or removes. `--doctor` fails on both;
  `--claude` fixes both. For scripts, `--status --porcelain --claude` prints
  `claude_user=ok|absent|broken|stale|unknown` (unknown: no Python to read the
  settings), `hook=` and `installed=`.

## Local-only results, before transport

The problem was publication of diagnostic files and scanner output. Masking a
secret or using a private remote still discloses result metadata. Gitleaks and
Foxguard results must never be committed, pushed, uploaded, or quoted remotely.

`scripts/check_scan_output.sh` checks staged blobs and every outgoing commit,
including reports deleted in a later commit. It checks annotated tags, report
content under changed names, supported archives, and publication text. Exit 2
also refuses publication. Reports above the inspection limit or unreadable
archives require local inspection rather than an unchecked push.

Text is read as UTF-8, or as UTF-16 by its byte order mark. Data with NUL bytes
is also read as UTF-16 without a mark (byte order from where the NUL bytes sit)
and with the NUL bytes removed; each reading gets every check. A result summary
line counts anywhere on a line. Other report content (JSON, a CSV header,
native fields and statuses) counts only at the start of a line in `.py`, `.sh`,
`.ps1`, `.yml` and `.yaml` files, where a statement names a scanner without
being its output. In every other file it also counts after other text on the
line. A file with one of those suffixes is source only without NUL bytes or
with a byte order mark: its other readings follow the rule for every other
file. The report marker counts only alone on its line in those files and in
`.js`, `.cjs` and `.mjs` files, where a statement writes it; no other rule
differs for the three. Its line ends at a line feed, a carriage return or any
other character that ends a line (form feed, U+2028 and the like).

A JSON value printed over several lines also counts when each of its lines
starts with the same number of other characters, as in a quoted reply or a log
with timestamps. Text with more unclosed JSON values than the check decodes
(16 times the length of the text plus 4 MiB) cannot be checked: exit 2. A line
of a value printed that way counts whole, and as 16 characters at least.

Objects up to 64 MiB are inspected whole. A larger executable (ELF, Mach-O or
PE) is read in 8 MiB chunks; each chunk carries the last unfinished line (at
most 64 KiB) into the next, so a result line that crosses a chunk boundary is
still found. Memory depends on the chunk size, not the file size.

Compressed or archived data embedded in the executable (gzip, bzip2, xz, zip,
tar, and zstd on Python 3.14 or newer) is decoded and scanned with the same
rules, nested containers included. No external decoder is run. Decoded members
go to `check_sensitive.sh` in batches of up to 64 MiB, not one process per
member. Signature bytes that do not decode are not a finding: Go binaries carry
them as code.

A file above 64 MiB that cannot be fully checked is incomplete, not refused:
a non-executable, data above the decode limits (64 MiB per member, 512 MiB per
file, 300 s), an encrypted or unsupported member, or scanner JSON keys
(`RuleID`, `Fingerprint`, `finding_counts`). Locally the checker prints
`WARNING: security check incomplete: <path>: could not fully check: <reason>`
and exits 3. With `GITHUB_ACTIONS=true` or `--non-blocking` it prints a
`::warning` annotation with the path and reason and exits 0. A scanner result
found anywhere still exits 1, in CI too: every file above 64 MiB is still
scanned as text to its end, whatever part of it could not be decoded. The hooks
in `security_hooks.sh` keep checker output in the private report but show the
incomplete-check lines (path and reason only) on the terminal, or as the
annotation in CI. Each embedded member is scanned on its own, so a result line
split across two members, or one stored base64-encoded, is not found. The largest object checked is
`CHECK_SCAN_OUTPUT_MAX_MIB` or `--max-mib` (1..2048, default 2048); a larger
one is incomplete, and an invalid value exits 2.

### Built binaries and packages

`check_publication.sh` sorts each file by its magic bytes and headers, not its
name. A decodable container (gzip, xz, bzip2, zstd, zip, tar, cpio, ar, rpm) is
always decoded first, whatever its name or trailer.

| Type | Recognised by | Decoded |
|---|---|---|
| ELF, Mach-O (thin and fat), PE | a valid header with its tables inside the file | embedded data, above 64 MiB |
| AppImage | a valid ELF with `AI` at byte 8 | no: the squashfs payload |
| deb, other ar archives | `!<arch>` | yes: every member, then its tarball |
| rpm | lead magic | yes: the cpio payload (gzip, xz, bzip2; zstd on Python 3.14) |
| APK, AAB, JAR | zip with `AndroidManifest.xml`, `classes.dex`, `BundleConfig.pb` or `META-INF/MANIFEST.MF` | yes: every member, streamed one at a time when they total more than 64 MiB |
| disk image (dmg) | `koly` trailer, no container magic | no |
| byte-split part | name ends in `.split-NNN`, no container magic, not UTF-8 text | no |

A built binary, and binary data inside a package (a member that is not text),
gets the secrets-only profile (`check_sensitive.sh --binary`). Its printable
runs (UTF-8, UTF-16LE and UTF-16BE, from 3 characters) are checked for
credentials (gitleaks), personal terms, this machine's identifiers, and a home
directory path such as `/home/<name>/`, `/Users/<name>/` or
`C:\Users\<name>\`, also after a flag such as `-I` or `LDFLAGS=`. A web URL
(`https://host/home/x/`) or a longer path (`/opt/home/x/`) is not a home. These do not block in a built binary: email, phone, SSN
and card patterns (third-party libraries carry them), and the home of a CI
runner user (`runner`, `runneradmin`, `github`, `root`) or of Homebrew on Linux
(`linuxbrew`). A Rust release binary built on a runner embeds
`/home/runner/.cargo/registry/...`; the same binary built on a workstation
embeds the developer's home and is refused. Two more cases do not block:

- A home path that is the value of an SVG authoring attribute
  (`inkscape:export-filename="`, `sodipodi:docbase="`, `sodipodi:absref="`),
  including the shortened `export-file/home/<name>/` form left in compressed
  bytes. GTK carries theme SVGs with the artist's path there, so every Tauri
  AppImage held one. Any other attribute keeps the check.
- A gitleaks `generic-api-key` match that spans two printable runs. Its
  pattern allows a newline after `key=`, so Dart symbol names such as
  `RawKeyEventDataIos.==` followed by the next symbol matched in a Flutter
  `libapp.so`. Every other rule, and a match within one run, still blocks.

A text member keeps every check, inside a package too: a `.json`, `.xml`,
`.txt` or other text-suffixed member, or any member that is UTF-8 text. Two
exceptions, both inside a recognised package (deb, rpm, APK/AAB/JAR, or the
members of a `.app` bundle in a tarball, one with `Contents/Info.plist` and a
Mach-O in `Contents/MacOS/`):

- License and documentation text: a member named exactly `LICENSE`,
  `LICENCE`, `COPYING`, `NOTICE`, `NOTICES`, `COPYRIGHT`, `copyright`, `ThirdPartyNotices`,
  `ThirdPartyNotice`, `THIRD-PARTY-NOTICES` or `THIRD_PARTY_NOTICES` (any case, with
  no extension or `.txt`, `.md`, `.html`, `.rst`), or `LICENSES.<name>.html`;
  or, under `usr/share/doc/` or `usr/share/licenses/`, a `.txt`, `.md`,
  `.html`, `.rst`, `changelog*` or `readme*` member. Email, phone, SSN and
  card patterns do not block there; credentials, personal terms, machine
  identifiers and a local home path do. A compressed member is named
  without its `.gz`, `.Z`, `.bz2`, `.xz` or `.zst` suffix, so Flutter's
  `NOTICES.Z` and a deb's `changelog.Debian.gz` count. The member path is normalized first;
  a path with a `..` component, or a link, keeps every check.
- A deb `control` file's `Maintainer`, `Uploaders` and `Changed-By` fields.

A loose `LICENSE` file, or one in a plain tarball, keeps every check.
File names keep the full check. Magic bytes alone (a text file that starts
with `\x7fELF`) do not make a file a binary.

Data inside a built binary that cannot be decoded (the AppImage squashfs, a
disk image, a split part, zstd without Python 3.14, 7z) has its raw bytes
checked for secrets by the checker itself. On Python 3.14 the zstd blocks of
an AppImage's squashfs payload are also decoded; they hold packaged files, so
they get the same secrets-only profile. The hooks and CI get the same
check as `check_publication.sh`; when that check runs, the file is not
incomplete. Anything else that cannot be decoded is still incomplete (exit 3
locally), and a crash, a checker error or a truncated package still exits 2.
Each downgrade is named on stderr as `NOTICE: security policy: <path>:
<category>`, never with a value, count or snippet.

A byte-split part is a range of another file, so a compressed file split into
parts cannot be decoded, and a secret that crosses a part boundary is not
found. Check the whole file before it is split.

`/scans/`, `/scan-results/`, `/security-reports/`, and scanner report patterns are
ignored. Hooks also reject force-added files. Ordinary scanner configuration
and reviewed synthetic false-positive ignores remain allowed.

Local hook diagnostics use a private run directory beneath
`${XDG_STATE_HOME:-$HOME/.local/state}/script-helpers/scans/`. Report commands
reject destinations inside any Git worktree, including another checkout.
`foxguard_report.sh` shows its local report path. Inspect the file locally;
never paste its content into an issue, PR, commit, release, or CI job.

Before metadata publication, run `scripts/check_publication.sh --file <text>`.
The installed tool hooks also inspect parsed publication text.

On runners, `scripts/install-publication-hooks.sh --ci` installs trusted copies
outside the checkout and sets job-wide Git hook configuration through
`GITHUB_ENV`. Subsequent clones and local repository hook settings do not bypass
the outbound check. The caller supplies external `RUNNER_TEMP` storage.

CI names the failing tool and a verified branch. Unsafe or unverifiable branch
text becomes "your working branch". A refusal says:
"Gitleaks check failed" or "Foxguard check failed", the branch, and
https://nikolareljin.github.io/leak-lock/. Check out the branch locally, run
Scan Repository in Leak-Lock, fix the issues, then rerun repository tests before pushing.
It publishes no report path, counts, snippets, fingerprints, report artifacts,
security uploads, or clean-scan statement. Temporary runner diagnostics are
deleted, not uploaded. A post-push CI check is secondary merge protection,
not prevention of the initial upload.

Git can deliberately disable client hooks. A controlled writer with exclusive
remote-write credentials is required to close that separate bypass.

`scripts/check_scan_output.py` implements the object and report parser;
`scripts/local_security_report.py` allocates private local files.
`scripts/publication-hook.sh` is the runner hook installed by the CI installer.
`scripts/guard_gh.py` checks the text, input files and release assets of a
GitHub CLI command before the real CLI sends them. The CI installer puts this
wrapper first on `GITHUB_PATH`; interactive and server-generated publication
bodies are refused.

A command runs only when the wrapper lists it. An alias, an extension, or a
subcommand it does not know is refused, and so are `gh alias set`,
`gh alias import`, `gh extension exec`, `gh gist edit` and every `gh codespace`
subcommand except `list`, `view`, `logs`, `stop`, `delete` and `rebuild`.
This holds inside every group, because gh runs an alias set inside a group
(`gh auth <alias>`, `gh repo deploy-key <alias>`) like one at the top: `auth`,
`config`, `secret`, `search`, `attestation`, `repo autolink`, `repo deploy-key`,
`repo gitignore`, `repo license` and `issue artifact` run only the subcommands
gh ships. Of the short names gh has for a group, `cs`, `rs`, `ext` and
`extensions` are read as the group; `at` and `agent` are refused, and
`gh help` takes the full name only: a gh without the short name would run an
alias or an extension of that name.
`--help`, `-h` and `--version` run when they are the only argument. Before a
command they are refused: gh still runs an alias after them, and reads `-h` as
an option that takes the next argument (`repo create -h` is `--homepage`).
`gh help` takes a help topic or one of the groups every gh has (`pr`, `issue`,
`release`, `repo`, `api`, `auth` and the like) and no option:
`gh help <extension> <arguments>` runs the extension, and a gh without a newer
group (`attestation`, `discussion`, `project`) may have one of that name.

| Kind | Commands | What happens |
|---|---|---|
| Unchecked | `completion`, `help`, `version`, and the subcommands of `auth`, `config` and `secret` | Runs as it is: none sends the caller's text, and a secret value is meant to be one |
| Read-only | `pr list`, `pr view`, `issue view`, `release download`, `repo clone`, `run view`, `extension list`, `browse`, `status`, and the subcommands of `search` and `attestation` | Arguments are checked (a `--search` query, for example); output is shown as it comes |
| Sending | `api`, and the other subcommands of `pr`, `issue`, `release`, `gist`, `workflow`, `label`, `variable`, `repo`, `project`, `run`, `cache`, `ssh-key`, `gpg-key`, `discussion`, `agent-task`, `ruleset`, `extension` | Arguments and files are checked; output is captured and checked before it is shown |

What is checked in a sending command:

| Input | Examples |
|---|---|
| Every argument | `--body`, `--title`, `--comment`, `--notes`, `--subject`, `--description`, `-f key=value` |
| Files named by an option | `--body-file`, `--notes-file`, `-F` (outside `api` and `workflow run`), `--input`, `--attach`, `--from-file`, `variable set --env-file` |
| Files named by a typed field | `api -F key=@file`, `workflow run -F key=@file` |
| Operands that are files | `release create` and `release upload` assets, `gist create` files, `issue artifact create` files, the key of `ssh-key add`, `gpg-key add` and `repo deploy-key add` |
| Standard input | `--body-file -`, `--notes-file -`, `--input -` |

The wrapper copies each of these files, and standard input, into a private
directory, checks the copy and names the copy to gh, under the same file name,
option and `#label`. A file that changes after the check is not what gh sends.
gh gets no standard input of its own. The copies of one command need that much
free space under `TMPDIR`, which the CI installer sets to a directory in the
runner's temporary directory; they are removed when the command ends.

gh puts an uploaded `--attach` file in place of a link to it in the body
(`![shot](./shot.png)`), and finds that link by the path of the file. The copy
has another path, so the wrapper refuses a body that links to a file `--attach`
names, and says so: the link would stay as written, pointing at a local path,
and the upload would be added at the end instead. This covers `--body`, a body
file, standard input and the documents of `issue artifact create`; the link
forms are `](path)`, `](<path>)` and `[label]: path` (in a quote or a list
item too), relative to the body file's directory or the working directory. A
link written inside code counts as well, though gh leaves that one alone. Take
the link out of the body: gh adds the attachment at the end. A file name in
plain text (`see shot.png`) is not a link.

How a sending command must be written:

- Only `-R`, `--repo` and `--hostname` may stand between a group and its
  subcommand (`gh issue --repo owner/name create ...`). gh hands anything else
  there to the subcommand as an option or an operand, so it is refused.
- An option is `--long`, `--long=value`, `-x`, `-x value`, or `-xvalue` for
  `-b`, `-t`, `-F`, `-R` (and `-n` in `release`, `-c` in `pr close`, `-f` for a
  field, `-X`, `-H`, `-q` in `api`). Grouped short options (`-sd`, `-dF notes.md`)
  and `-x=value` are refused: write `-s -d`.
- A value that starts with a dash may follow `--body`, `--title`, `--notes`,
  `--subject`, `--description`, `--name`, `--comment`, `--text`, `--readme`
  and `--value`. For any other option write it as `--option=value`
  (`--label=-wontfix`).
- A value that follows its option as an argument of its own, and an operand
  after `--`, must not be written like an option that reads a file (`-Fnotes.md`,
  `-sF`, `--body-file`, `--input=payload.json`, `--template`) or that takes the
  text from the commits, the tag or a local repository (`--fill`,
  `--generate-notes`, `-f` in `pr create`, `--source`, `-s` and `--push` in
  `repo create`). gh takes it for that option when the option before takes a
  value the wrapper does not list (`pr edit --base`). Text that starts this way
  goes in `--body=...` or a body file.
- `pr create`, `issue create`, `release create`, a comment and a review need a
  body option (`--body`, `--notes` or a file), except `pr review --approve`
  and `comment --delete-last`.
  Its value may be empty (`--notes ""`): gh then asks for nothing.
- `--web`, `--editor`, `--fill`, `--template`, `--recover`, `--generate-notes`,
  `--notes-from-tag` and their short forms (`-w`, `-e`, `-f`, `-T`) are refused
  where they give the body; so are `repo create --source` and `--push`.
- A value gh would read from standard input without an option naming it is
  refused: `workflow run --json`, `variable set` without `--env-file` or a
  `--body` that is not empty, `gist create` and `ssh-key add` without a file,
  a typed field `key=@-`.
- A path that is not a regular file (a pipe, a terminal, a directory) is
  refused. Use `-` for standard input.
- A raw field (`-f`, `--raw-field`) sends `@name` as text and names no file.
- A field needs `key=value`. Only `api` takes one without a value, `key[]`,
  which is an empty array.

`scripts/security_notice.sh` supplies the shared failure message. It accepts a
checker name and optional local report path, uses `SH_SECURITY_BRANCH` or GitHub
branch context (then Git), and prints the Leak-Lock link and local remediation.
Unknown checker names become Security; report paths are suppressed in CI.

`scripts/remote_excludes.sh` decides which commits a push target already has,
for `check_sensitive.sh`, `check_scan_output.py` and `security_hooks.sh` alike.
It prints the commit ids of `refs/remotes/<remote>/`, and refuses (exit 1, so
the whole range is checked) unless `<remote>` is configured, its push URLs equal
its fetch URL after `insteadOf`/`pushInsteadOf`, its fetch refspecs write only
under `refs/remotes/<remote>/`, and no other remote's refspec writes there.

`security_python` in `scripts/security_notice.sh` resolves a working Python 3.8
or newer from `PATH`. It tries `python3`, then `python`, and skips launchers
that cannot execute. It prints the executable path and returns 0 on success,
or returns 1 when neither interpreter is available. It installs nothing.

Archive checks inspect member names, directories and link targets with Gitleaks and PII checks. More than 2,000 members, more than 4 nested archive or compression layers (a `.tar.gz` inside a `.tar.gz` is 4), excessive JSON nesting or an unavailable scanner refuses publication.
