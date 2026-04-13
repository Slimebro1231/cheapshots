#!/bin/bash
# cheapshots — PreToolUse hook for Bash
# Wraps shell commands with output compression.
# Skips interactive, trivial, and destructive commands.

# Load config
[ -f "$HOME/.cheapshots/config.sh" ] && source "$HOME/.cheapshots/config.sh"

# Kill switch
if [ "${CHEAPSHOTS_ENABLED:-1}" -eq 0 ]; then
  exit 0
fi

INPUT=$(cat)

# ── Parse input ─────────────────────────────────────────────────────
if command -v jq &>/dev/null; then
  COMMAND=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // ""')
  TRANSCRIPT=$(printf '%s' "$INPUT" | jq -r '.transcript_path // ""')
elif command -v python3 &>/dev/null; then
  EVAL=$(printf '%s' "$INPUT" | python3 -c "
import sys, json
d = json.loads(sys.stdin.read())
print(d.get('tool_input',{}).get('command',''))
print(d.get('transcript_path',''))
")
  COMMAND=$(echo "$EVAL" | head -1)
  TRANSCRIPT=$(echo "$EVAL" | tail -1)
else
  exit 0  # No JSON parser — skip gracefully
fi

# ── Skip conditions ─────────────────────────────────────────────────
# Empty or already wrapped
[ -z "$COMMAND" ] && exit 0
[[ "$COMMAND" == *"cheapshots"* ]] && exit 0
[[ "$COMMAND" == *"cs_out"* ]] && exit 0
[[ "$COMMAND" == *"cs_cmd"* ]] && exit 0

# Interactive / editor commands
case "$COMMAND" in
  vim\ *|vim|nvim\ *|nvim|nano\ *|nano|emacs\ *|emacs)            exit 0 ;;
  less\ *|less|more\ *|more|man\ *|top|htop|btop)                  exit 0 ;;
  ssh\ *|scp\ *|sftp\ *|telnet\ *|ftp\ *)                         exit 0 ;;
esac

# Trivial commands (output is already small)
case "$COMMAND" in
  cd|cd\ *|pwd|echo\ *|printf\ *|export\ *|source\ *|\.\ *)       exit 0 ;;
  type\ *|which\ *|alias\ *|true|false|:)                          exit 0 ;;
  read\ *|sleep\ *)                                                 exit 0 ;;
esac

# Destructive — let normal permission flow handle these unmodified
case "$COMMAND" in
  *rm\ -rf*|*rm\ -r\ *|*sudo\ *|*kill\ *|*pkill\ *)               exit 0 ;;
  *shutdown*|*reboot*|*mkfs*|*dd\ if=*)                             exit 0 ;;
  *git\ push*|*git\ reset\ --hard*|*git\ clean\ -f*)               exit 0 ;;
esac

# ── Write command to temp file (preserves exact quoting) ────────────
CMDFILE=$(mktemp /tmp/cs_cmd.XXXXXX 2>/dev/null) || exit 0
printf '%s' "$COMMAND" > "$CMDFILE"

# ── Build rewritten command ─────────────────────────────────────────
# Paths from $HOME and mktemp are space-free, so no quoting needed inside JSON
EXEC="$HOME/.cheapshots/lib/exec.sh"
REWRITE="bash $EXEC $CMDFILE"

# Pass transcript path for adaptive compression
if [ -n "$TRANSCRIPT" ]; then
  REWRITE="CHEAPSHOTS_TRANSCRIPT=$TRANSCRIPT $REWRITE"
fi

# ── Output hook response (valid JSON) ───────────────────────────────
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","updatedInput":{"command":"%s"}}}\n' "$REWRITE"
