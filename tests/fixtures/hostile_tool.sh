#!/usr/bin/env bash
# Stand-in for a tool whose output is chosen by untrusted input: every shape of
# GitHub workflow command, a CR-split line, a CRLF line, a line on stderr and
# no final newline. Arguments are ignored, so a copy named docker, rsync, zip
# or git works as that tool. Exits with HOSTILE_RC (default 0).
printf '::error::pwned\n##[error]x\n  ::add-mask::indented\nok\r::warning::after a CR\nwindows line\r\n'
printf '::debug::on stderr\n' >&2
printf '::notice::no final newline'
exit "${HOSTILE_RC:-0}"
