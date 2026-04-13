#!/bin/bash
# cheapshots — PostToolUse hook for Read
# After a file is read, records it and reminds Claude to summarize
# so it never needs to re-read the same file.

[ -f "$HOME/.cheapshots/config.sh" ] && source "$HOME/.cheapshots/config.sh"
[ "${CHEAPSHOTS_ENABLED:-1}" -eq 0 ] && exit 0

INPUT=$(cat)

# ── Parse ────────────────────────────────────────────────────────────
if command -v jq &>/dev/null; then
  FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // ""')
  SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // ""')
elif command -v python3 &>/dev/null; then
  EVAL=$(printf '%s' "$INPUT" | python3 -c "
import sys, json
d = json.loads(sys.stdin.read())
print(d.get('tool_input',{}).get('file_path',''))
print(d.get('session_id',''))
")
  FILE_PATH=$(echo "$EVAL" | head -1)
  SESSION_ID=$(echo "$EVAL" | tail -1)
else
  exit 0
fi

[ -z "$FILE_PATH" ] && exit 0

# ── Record this read ─────────────────────────────────────────────────
if [ -n "$SESSION_ID" ]; then
  READS_FILE="/tmp/cheapshots_reads_${SESSION_ID}.txt"
  # Append file path if not already recorded
  if ! grep -qxF "$FILE_PATH" "$READS_FILE" 2>/dev/null; then
    echo "$FILE_PATH" >> "$READS_FILE"
  fi
fi

# ── Nudge Claude to retain key info ─────────────────────────────────
printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"[cheapshots] You just read %s. Retain the key information from this document in your response or working memory. If you need to reference it later, use your notes rather than re-reading the full file."}}\n' "$FILE_PATH"
