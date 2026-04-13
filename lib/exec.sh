#!/bin/bash
# cheapshots exec — run a command with output compression
# Usage: exec.sh <command_file>
# The command file contains the original shell command.
# CHEAPSHOTS_TRANSCRIPT env var optionally points to the transcript file.

CMDFILE="${1:-}"

if [ ! -f "$CMDFILE" ]; then
  echo "cheapshots: command file not found" >&2
  exit 1
fi

CMD=$(cat "$CMDFILE")
rm -f "$CMDFILE"

# Safety: if anything fails, just run the command directly
TMPOUT=$(mktemp /tmp/cs_out.XXXXXX 2>/dev/null) || { eval "$CMD"; exit $?; }
trap 'rm -f "$TMPOUT"' EXIT

# Run the original command, merge stdout+stderr
eval "$CMD" > "$TMPOUT" 2>&1
EC=$?

# Compress and output
COMPRESS="$HOME/.cheapshots/lib/compress.sh"
if [ -x "$COMPRESS" ]; then
  bash "$COMPRESS" "$TMPOUT" "${CHEAPSHOTS_TRANSCRIPT:-}" || cat "$TMPOUT"
else
  cat "$TMPOUT"
fi

exit $EC
