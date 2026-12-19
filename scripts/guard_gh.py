"""Validate gh publication payloads before the real CLI sends them."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

TOOL_NAME = "Security"
BASH = shutil.which("bash") or "bash"

# Every command has its arguments checked, so a subcommand, alias or extension
# this file does not know has too. The only groups that run unchecked are the
# ones below: no subcommand of theirs sends the caller's text to GitHub, and
# `secret` and the `auth` token are values that are meant to be secret.
UNCHECKED_FAMILIES = {"auth", "completion", "config", "help", "secret", "version"}
# Read-only commands: what they send (a search query, a name) is checked, and
# their output is GitHub's, shown as it comes.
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
    "pr": {"list", "ls", "view", "status", "diff", "checks", "checkout"},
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
# A codespace takes files, a stream or free text in every other subcommand
# (cp, ssh, ports, jupyter, code, create, edit), and none of it can be checked here.
ONLY_READ_VERBS = {"codespace", "cs"}
# Families whose flags are known here. In any other one, -F may be a field or a file.
KNOWN_FAMILIES = set(READ_VERBS) | {"api"}
CREATE_VERBS = {"create", "new"}
REFUSED_FLAGS = {
    "--web", "--editor", "--fill", "--fill-first", "--fill-verbose", "--generate-notes",
    "--notes-from-tag", "--recover",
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


def split_option(token, short_values):
    """Return (flag, value); value is None when it is the next argument."""
    if token.startswith("--"):
        flag, separator, value = token.partition("=")
        return flag, value if separator else None
    if len(token) > 2 and token[:2] in short_values:
        value = token[2:]
        return token[:2], value[1:] if value.startswith("=") else value
    return token, None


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


def check_and_send(executable, args, family, verb, verb_index):
    """Check what the command sends. Return its exit status, 1 when it is refused,
    or None for a read-only command that passed: the caller runs it."""
    global TOOL_NAME
    text_flags = {"--body", "-b", "--title", "-t", "--notes", "-n", "--name"}
    file_flags = {"--body-file", "--notes-file", "--input", "--attach", "--env-file"}
    field_flags = {"--field", "--raw-field"}
    read_only = family in READ_FAMILIES or verb in READ_VERBS.get(family, ())
    if family in ONLY_READ_VERBS and not read_only:
        return 1
    known = family in KNOWN_FAMILIES
    fields = family == "api" or family == "workflow" and verb == "run"
    if fields:
        field_flags |= {"-F", "-f"}
    else:
        file_flags.add("-F")
    if family == "variable" and verb == "set":
        file_flags.add("-f")
    names = {flag.split("=", 1)[0] for flag in args}
    if not read_only:
        if names & REFUSED_FLAGS or "--template" in names and family in {"pr", "issue", "api"}:
            return 1
        if family == "pr" and verb in CREATE_VERBS and "-f" in args:
            return 1
        if family == "gist" and verb == "edit":
            return 1
    checker = Path(__file__).with_name("check_publication.sh").as_posix()
    texts = args[:]
    files = []
    rewritten = args[:]
    has_body = False
    value_flags = text_flags | file_flags | field_flags
    with tempfile.TemporaryDirectory(prefix="publication-") as temp:
        os.chmod(temp, 0o700)

        i = 0
        while i < len(args):
            token = args[i]
            flag, value = split_option(token, value_flags)
            inline = value is not None
            if flag in value_flags:
                if not inline:
                    i += 1
                    if i >= len(args):
                        if read_only:
                            # Last, so not an option with a value here: `browse -n`.
                            break
                        return 1
                    value = args[i]
                if flag in text_flags:
                    texts.append(value)
                    has_body = has_body or flag in {"--body", "-b", "--notes", "-n"}
                elif flag in field_flags:
                    if "=" not in value:
                        return 1
                    field = value.split("=", 1)[1]
                    # Only a typed field reads a file; a raw one sends "@name" as text.
                    if flag in {"--field", "-F"} and field.startswith("@"):
                        files.append(field[1:])
                    else:
                        texts.append(field)
                elif flag == "-F" and not known and value != "-" and not os.path.lexists(value):
                    # Unknown command: a field here, as in `api`, or text.
                    field = value.split("=", 1)[1] if "=" in value else ""
                    if field.startswith("@"):
                        files.append(field[1:])
                    texts.append(field or value)
                else:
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
            elif inline:
                texts.append(value)
            elif token.startswith("-") and not token.startswith("--") and len(token) > 2:
                # Grouped short options, or one holding its value: -dF notes.md, -cText.
                # Which letters are options depends on the command, so nothing is
                # consumed here: a file such an option may name is checked as well.
                texts.extend(token[at:].lstrip("=") for at in range(2, min(len(token), 10)))
                has_body = has_body or any(letter in token for letter in "bFn")
                for at in range(2, len(token)):
                    flag = "-" + token[at]
                    if flag not in file_flags | field_flags:
                        continue
                    value = token[at + 1:] or (args[i + 1] if i + 1 < len(args) else "")
                    if flag in field_flags:
                        field = value.split("=", 1)[1] if "=" in value else ""
                        value = field[1:] if flag == "-F" and field.startswith("@") else ""
                    if value == "-":
                        return 1
                    # Anything that exists is checked as a file, and refused below when
                    # it is not a regular one (a pipe, a device, a directory). lexists:
                    # text that is too long for a path is not an error.
                    if value and os.path.lexists(value):
                        files.append(value)
            elif "=" in token:
                # A field of a command not known here: key=value.
                texts.append(token.split("=", 1)[1])
            i += 1
        operands = []
        i = verb_index + 1
        skipped = value_flags | {"--repo", "-R"}
        if family == "gist":
            skipped |= {"--desc", "-d", "--filename", "-f"}
        else:
            skipped |= {"--target", "--discussion-category", "--notes-start-tag"}
        while i < len(args):
            token = args[i]
            if token == "--":
                operands.extend(args[i + 1:])
                break
            if token in skipped:
                i += 2
                continue
            if not token.startswith("-"):
                operands.append(token)
            i += 1
        # Tag and asset operands, excluding option values.
        if family == "release" and verb in CREATE_VERBS | {"upload"}:
            files.extend(name.split("#", 1)[0] for name in operands[1:])
        elif family == "gist" and verb in CREATE_VERBS:
            files.extend(operands)
        elif family == "alias" and verb == "import":
            files.extend(operands)
        if family == "workflow" and verb == "run" and "--json" in names or family == "variable" and verb == "set" and not has_body:
            # gh would read the value from standard input or ask for it, and neither
            # is checked here: pass --body, -f key=value or a file.
            return 1
        has_body = has_body or family == "gist" and verb in CREATE_VERBS and bool(files)
        has_body = has_body or family == "pr" and verb == "review" and any(a in args for a in ("--approve", "-a"))
        if family in {"pr", "issue", "release", "gist"} and verb in CREATE_VERBS | {"comment", "review"} and not has_body:
            return 1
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
            # Its output is GitHub's, shown as it comes. Standard input copied to a
            # file in this directory would be gone by then.
            return None if rewritten == args else 1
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
