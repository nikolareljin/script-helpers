# Reads a CI log the way the GitHub Actions runner does and prints every line
# it would run as a workflow command, except the caller's own.
#
# Usage: tr '\r' '\n' < log | awk -v ours='<ERE>' -f tests/fixtures/workflow_commands.awk
#   ours   lines the script under test prints on purpose (its annotations).
#
# - CR ends a line, like LF: turn it into LF before this program (tr above).
# - '::name' is a command after leading blanks; '##[name]' anywhere in a line.
# - Between '::stop-commands::<token>' and a line that is exactly '::<token>::'
#   nothing is a command. A token behind other text does not end the block.
# Output: 'COMMAND: <line>' per unwrapped command, 'UNCLOSED: <token>' for a
# block that never ends, 'BLOCKS: <n>' last. Nothing but BLOCKS means clean.
tok != "" { if ($0 == "::" tok "::") tok = ""; next }
{ l = $0; sub(/^[ \t]+/, "", l) }
l ~ /^::stop-commands::[^:]+$/ { tok = substr(l, 18); blocks++; next }
ours != "" && l ~ ours { next }
l ~ /^::/ || index(l, "##[") > 0 { print "COMMAND: " $0 }
END {
  if (tok != "") print "UNCLOSED: " tok
  print "BLOCKS: " (blocks + 0)
}
