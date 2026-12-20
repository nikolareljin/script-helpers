"""Validate gh publication payloads before the real CLI sends them."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

TOOL_NAME = "Security"
BASH = shutil.which("bash") or "bash"

# A command runs only when it is listed here; an alias, an extension or a
# subcommand this file does not know is refused.
#
# Unchecked: no subcommand of these groups sends the caller's text to GitHub,
# and `secret` and the `auth` token are values that are meant to be secret.
UNCHECKED_FAMILIES = {"auth", "completion", "config", "help", "secret", "version"}
# Read-only (and `codespace` stop, delete, rebuild, which take a name only):
# what they send (a search query, a name) is checked, and their output is
# GitHub's, shown as it comes.
READ_FAMILIES = {"attestation", "browse", "search", "status"}
READ_VERBS = {
    "agent-task": {"list", "view"},
    "alias": {"list", "ls"},
    "cache": {"list", "ls"},
    "codespace": {"list", "ls", "view", "logs", "stop", "delete", "rebuild"},
    "cs": {"list", "ls", "view", "logs", "stop", "delete", "rebuild"},
    "discussion": {"list", "ls", "view"},
    "ext": {"list", "ls"},
    "extension": {"list", "ls"},
    "extensions": {"list", "ls"},
    "gist": {"list", "ls", "view", "clone"},
    "gpg-key": {"list", "ls"},
    "issue": {"list", "ls", "view", "status"},
    "label": {"list", "ls"},
    "org": {"list", "ls"},
    "pr": {"list", "ls", "view", "status", "diff", "checks", "checkout", "co"},
    "project": {"list", "ls", "view", "field-list", "item-list"},
    "release": {"list", "ls", "view", "download", "verify", "verify-asset"},
    "repo": {"list", "ls", "view", "clone", "sync", "set-default", "read-dir", "read-file", "gitignore", "license"},
    "rs": {"list", "ls", "view"},
    "ruleset": {"list", "ls", "view"},
    "run": {"list", "ls", "view", "watch", "download"},
    "ssh-key": {"list", "ls"},
    "variable": {"list", "ls", "get"},
    "workflow": {"list", "ls", "view"},
}
# Sending: arguments, named files and file operands are checked, and the
# output is captured and checked. `api` is one too, whatever follows it.
# Not here, so refused: `gist edit`, `alias set` and `alias import` (an alias
# would hide the command it runs), `extension exec`, and every `codespace`
# subcommand that takes files, a stream or free text.
SEND_VERBS = {
    "agent-task": {"create"},
    "alias": {"delete"},
    "cache": {"delete"},
    "discussion": {"create", "comment", "edit"},
    "ext": {"create", "install", "remove", "uninstall", "upgrade"},
    "extension": {"create", "install", "remove", "uninstall", "upgrade"},
    "extensions": {"create", "install", "remove", "uninstall", "upgrade"},
    "gist": {"create", "new", "delete", "rename"},
    "gpg-key": {"add", "delete"},
    "issue": {
        "create", "new", "artifact", "close", "comment", "delete", "develop", "edit", "lock", "pin",
        "reopen", "transfer", "unlock", "unpin",
    },
    "label": {"clone", "create", "delete", "edit"},
    "pr": {
        "create", "new", "close", "comment", "edit", "lock", "merge", "ready", "reopen", "revert",
        "review", "unlock", "update-branch",
    },
    "project": {
        "close", "copy", "create", "delete", "edit", "field-create", "field-delete", "item-add",
        "item-archive", "item-create", "item-delete", "item-edit", "link", "mark-template", "unlink",
    },
    "release": {"create", "new", "delete", "delete-asset", "edit", "upload"},
    "repo": {"create", "new", "archive", "autolink", "delete", "deploy-key", "edit", "fork", "rename", "unarchive"},
    "rs": {"check"},
    "ruleset": {"check"},
    "run": {"cancel", "delete", "rerun"},
    "ssh-key": {"add", "delete"},
    "variable": {"delete", "remove", "set"},
    "workflow": {"disable", "enable", "run"},
}
CREATE_VERBS = {"create", "new"}
# The body would come from a browser, an editor, the server or the commits.
REFUSED_FLAGS = {
    "--web", "--editor", "--fill", "--fill-first", "--fill-verbose", "--generate-notes",
    "--notes-from-tag", "--recover",
}
# Their short forms, by group: -e is --env in `variable`, -w is --allow-write in `repo`.
REFUSED_SHORT_FLAGS = {"pr": {"-w", "-e", "-T"}, "issue": {"-w", "-e", "-T"}, "gist": {"-w"}}
# Commands whose operands are files gh uploads: (leading operands that are not
# files, options with a value that only these commands have).
FILE_OPERANDS = {
    ("release", "create"): (1, {"--discussion-category", "--notes-start-tag", "--target"}),
    ("release", "new"): (1, {"--discussion-category", "--notes-start-tag", "--target"}),
    ("release", "upload"): (1, set()),
    ("gist", "create"): (0, {"--desc", "-d", "--filename", "-f"}),
    ("gist", "new"): (0, {"--desc", "-d", "--filename", "-f"}),
    ("ssh-key", "add"): (0, {"--type"}),
    ("gpg-key", "add"): (0, set()),
    ("repo", "deploy-key"): (1, set()),
}


def next_word(args, start):
    """Find the next subcommand the way gh does: an option before it takes the
    following argument as its value, unless it is --help or holds its value."""
    i = start
    while i < len(args):
        token = args[i]
        if token == "--":
            break
        if token and not token.startswith("-"):
            return token, i
        takes_next = "=" not in token and token not in {"--help", "-h"} and (token.startswith("--") or len(token) == 2)
        i += 2 if takes_next else 1
    return "", len(args)


def main():
    global TOOL_NAME
    if sys.argv[1:] in (["-h"], ["--help"]):
        print(__doc__)
        return 0
    executable, *args = sys.argv[1:]
    if not args:
        return subprocess.call([executable])
    command_start = 0
    while command_start < len(args) and args[command_start].startswith("-"):
        token = args[command_start]
        if token in {"-R", "--repo", "--hostname"}:
            command_start += 2
        elif token.startswith(("--repo=", "--hostname=")) or token.startswith("-R") and len(token) > 2:
            command_start += 1
        elif token in {"--help", "-h", "--version"}:
            return subprocess.call([executable, *args])
        else:
            return 1
    if command_start >= len(args):
        return 1
    family = args[command_start]
    verb, verb_index = next_word(args, command_start + 1)
    status = None if family in UNCHECKED_FAMILIES else check_and_send(executable, args, family, verb, verb_index)
    if status is None:
        return subprocess.call([executable, *args])
    return status


def sending_payload(args, family, verb, verb_index, temp):
    """Parse a sending command strictly. Return (texts, files, rewritten
    arguments), or None when the command is refused.

    An option is `--long`, `--long=value`, `-x`, `-x value`, or `-xvalue` for
    the short options known here to take a value. Grouped short options
    (`-dF`) and `-x=value` are refused: which letters are options depends on
    the command."""
    command = (family, verb)
    fields = family == "api" or command == ("workflow", "run")
    body_flags = {"--body", "-b", "--notes"}
    text_flags = body_flags | {"--title", "-t", "--subject", "--description", "--desc", "--name", "-R", "--repo", "--hostname"}
    file_flags = {"--body-file", "--notes-file", "--input", "--attach", "--env-file", "--from-file"}
    field_flags = {"--field", "-F", "--raw-field", "-f"} if fields else set()
    refused = REFUSED_FLAGS | REFUSED_SHORT_FLAGS.get(family, set())
    if not fields:
        file_flags.add("-F")
    if family == "release":
        body_flags.add("-n")
    if family == "api":
        text_flags |= {"-X", "--method", "-H", "--header", "-q", "--jq"}
    if family in {"pr", "issue"}:
        refused.add("--template")
        if verb in {"close", "reopen"}:
            text_flags |= {"--comment", "-c"}
        if family == "pr" and verb in CREATE_VERBS:
            refused.add("-f")
    if command == ("variable", "set"):
        file_flags.add("-f")
    if command == ("workflow", "run"):
        # Inputs read from standard input are not checked here.
        refused.add("--json")
    if family == "repo" and verb in CREATE_VERBS:
        # These push a local repository.
        refused |= {"--source", "-s", "--push"}
    leading, operand_values = FILE_OPERANDS.get(command, (None, set()))
    if command == ("repo", "deploy-key") and next_word(args, verb_index + 1)[0] != "add":
        leading = None
    text_flags |= body_flags | operand_values
    value_flags = text_flags | file_flags | field_flags
    texts = args[:]
    files = []
    rewritten = args[:]
    operands = []
    seen = set()
    has_body = False
    positional = False
    i = 0
    while i < len(args):
        token = args[i]
        if positional or token == "-" or not token.startswith("-"):
            if i > verb_index:
                operands.append(token)
            i += 1
            continue
        if token == "--":
            positional = True
            i += 1
            continue
        if token.startswith("--"):
            flag, separator, value = token.partition("=")
            inline = bool(separator)
        elif len(token) == 2:
            flag, inline, value = token, False, ""
        else:
            flag, inline, value = token[:2], True, token[2:]
            if flag not in value_flags or value.startswith("="):
                return None
        seen.add(flag)
        if flag in refused:
            return None
        if inline:
            texts.append(value)
        if flag not in value_flags:
            i += 1
            continue
        if not inline:
            i += 1
            if i >= len(args):
                return None
            value = args[i]
        if flag in field_flags:
            if "=" not in value:
                return None
            field = value.split("=", 1)[1]
            # Only a typed field reads a file; a raw one sends "@name" as text.
            if flag in {"--field", "-F"} and field.startswith("@"):
                files.append(field[1:])
            else:
                texts.append(field)
        elif flag in file_flags:
            has_body = True
            if flag == "--attach":
                value = value.split("#", 1)[0]
            elif value == "-":
                path = Path(temp) / "input"
                if not path.exists():
                    path.write_bytes(sys.stdin.buffer.read())
                    path.chmod(0o600)
                value = str(path)
                rewritten[i] = (flag + "=" if token.startswith("--") else flag) + value if inline else value
            files.append(value)
        else:
            has_body = has_body or flag in body_flags and bool(value)
        i += 1
    if leading is not None:
        # Without a file operand gh reads standard input, which is not checked here.
        names = operands[leading:]
        if "-" in names or not names and family != "release":
            return None
        files.extend(name.split("#", 1)[0] if family == "release" else name for name in names)
        has_body = has_body or family == "gist"
    if command == ("variable", "set") and not has_body:
        # gh would read the value from standard input or ask for it.
        return None
    if command == ("agent-task", "create") and not has_body and not operands:
        return None
    has_body = has_body or command == ("pr", "review") and bool(seen & {"--approve", "-a"})
    if family in {"pr", "issue", "release", "gist"} and verb in CREATE_VERBS | {"comment", "review"} and not has_body:
        return None
    return texts, files, rewritten


def check_and_send(executable, args, family, verb, verb_index):
    """Check what the command sends. Return its exit status, 1 when it is refused,
    or None for a read-only command that passed: the caller runs it."""
    global TOOL_NAME
    read_only = family in READ_FAMILIES or verb in READ_VERBS.get(family, ())
    if not read_only and family != "api" and verb not in SEND_VERBS.get(family, ()):
        return 1
    checker = Path(__file__).with_name("check_publication.sh").as_posix()
    with tempfile.TemporaryDirectory(prefix="publication-") as temp:
        os.chmod(temp, 0o700)
        if read_only:
            # Text only, however an option holds it: --search=text, -Stext.
            texts, files, rewritten = args[:], [], args
            for token in args:
                if token.startswith("-"):
                    texts.append(token.partition("=")[2])
                    texts.extend(token[at:] for at in range(2, min(len(token), 10)))
        else:
            parsed = sending_payload(args, family, verb, verb_index, temp)
            if parsed is None:
                return 1
            texts, files, rewritten = parsed
        payload = Path(temp) / "text"
        payload.write_text("\n".join(texts))
        payload.chmod(0o600)
        for path in [str(payload), *files]:
            # Only a regular file can be read once here and again, unchanged, by gh.
            if path == "-" or not Path(path).is_file():
                return 1
            result = subprocess.run([BASH, checker, "--file", path], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if result.returncode:
                for tool in ("Gitleaks", "Foxguard"):
                    if result.stderr.startswith((tool + " check failed.").encode()):
                        TOOL_NAME = tool
                return 1
        if read_only:
            return None
        response = subprocess.run([executable, *rewritten], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        for name, data in (("stdout", response.stdout), ("stderr", response.stderr)):
            path = Path(temp) / name
            path.write_bytes(data)
            path.chmod(0o600)
            result = subprocess.run([BASH, checker, "--file", str(path)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if result.returncode:
                return 1
        sys.stdout.buffer.write(response.stdout)
        sys.stderr.buffer.write(response.stderr)
        return response.returncode


if __name__ == "__main__":
    try:
        status = main()
    except (OSError, ValueError):
        status = 1
    if status:
        subprocess.run([BASH, Path(__file__).with_name("security_notice.sh").as_posix(), TOOL_NAME], check=False)
    sys.exit(status)
