#!/usr/bin/env bash
# SCRIPT: ci_docs_only.sh
# DESCRIPTION: Print true when every changed path is documentation, so CI can skip the shell and Windows jobs.
# USAGE: scripts/ci_docs_only.sh [--base <rev> --head <rev>] [-h]
# PARAMETERS:
#   --base <rev>  Compare this revision ...
#   --head <rev>  ... with this one (git diff --name-only base head).
#                 Without both, the changed paths are read from stdin, one per line.
#   -h, --help    Show this help message.
# EXIT_CODES:
#   0  Printed true or false (also -h/--help).
#   2  Unknown argument, or only one of --base and --head.
# EXAMPLE:
#   scripts/ci_docs_only.sh --base HEAD^1 --head HEAD
# ----------------------------------------------------
#
# Documentation is docs/**, site/** and any *.md outside tests/ and templates/
# (fixtures and shipped files), except CHANGELOG.md and docs/commands.md. A
# CHANGELOG-only release PR gates the tag, and docs/commands.md is generated
# and checked by tests/command_reference_test.sh, so both run the full
# suite. An empty list, or a diff git cannot produce, prints false.
set -euo pipefail

usage() { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; }

base="" head=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) [[ $# -ge 2 ]] || { echo "--base needs a value" >&2; exit 2; }; base="$2"; shift 2;;
    --head) [[ $# -ge 2 ]] || { echo "--head needs a value" >&2; exit 2; }; head="$2"; shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown argument: $1" >&2; exit 2;;
  esac
done
if [[ -n "$base" && -z "$head" ]] || [[ -z "$base" && -n "$head" ]]; then
  echo "--base and --head go together" >&2
  exit 2
fi

is_doc() {
  case "$1" in
    CHANGELOG.md|docs/commands.md|tests/*|templates/*) return 1;;
    docs/*|site/*|*.md) return 0;;
    *) return 1;;
  esac
}

if [[ -n "$base" ]]; then
  if ! paths="$(git diff --name-only --no-renames "$base" "$head" 2>/dev/null)"; then
    echo false
    exit 0
  fi
else
  paths="$(cat)"
fi

seen=0
while IFS= read -r p; do
  [[ -n "$p" ]] || continue
  seen=1
  if ! is_doc "$p"; then
    echo false
    exit 0
  fi
done <<< "$paths"

if [[ "$seen" -eq 1 ]]; then echo true; else echo false; fi
