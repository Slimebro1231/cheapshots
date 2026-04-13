#!/bin/bash
# cheapshots — PreToolUse hook for Read
#
# Two gates:
#   1. Re-read gate: if this file was already read in this session,
#      block it and tell Claude to use its existing notes/context.
#      Targeted re-reads (with limit/offset) are always allowed.
#   2. Size gate: if the file is huge and no limit/offset, deny with
#      a structural summary so Claude can make an informed targeted read.

[ -f "$HOME/.cheapshots/config.sh" ] && source "$HOME/.cheapshots/config.sh"

if [ "${CHEAPSHOTS_ENABLED:-1}" -eq 0 ] || [ "${CHEAPSHOTS_READ_GATE:-1}" -eq 0 ]; then
  exit 0
fi

INPUT=$(cat)

# ── Parse ────────────────────────────────────────────────────────────
if command -v jq &>/dev/null; then
  FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // ""')
  LIMIT=$(printf '%s' "$INPUT" | jq -r '.tool_input.limit // ""')
  SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // ""')
elif command -v python3 &>/dev/null; then
  EVAL=$(printf '%s' "$INPUT" | python3 -c "
import sys, json
d = json.loads(sys.stdin.read())
ti = d.get('tool_input', {})
print(ti.get('file_path', ''))
print(ti.get('limit', ''))
print(d.get('session_id', ''))
")
  FILE_PATH=$(echo "$EVAL" | sed -n '1p')
  LIMIT=$(echo "$EVAL" | sed -n '2p')
  SESSION_ID=$(echo "$EVAL" | sed -n '3p')
else
  exit 0
fi

HAS_LIMIT=0
if [ -n "$LIMIT" ] && [ "$LIMIT" != "null" ] && [ "$LIMIT" != "0" ] && [ "$LIMIT" != "None" ]; then
  HAS_LIMIT=1
fi

# ── Gate 1: Re-read detection ───────────────────────────────────────
# Targeted re-reads (with limit/offset) are fine — Claude is drilling in
if [ "$HAS_LIMIT" -eq 0 ] && [ -n "$SESSION_ID" ] && [ -n "$FILE_PATH" ]; then
  READS_FILE="/tmp/cheapshots_reads_${SESSION_ID}.txt"
  if grep -qxF "$FILE_PATH" "$READS_FILE" 2>/dev/null; then
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"[cheapshots] You already read this file in this session. Use the information from your earlier read. If you need specific details, re-read with limit/offset to target the exact section."}}\n'
    exit 0
  fi
fi

# ── Gate 2: Large file without range ─────────────────────────────────
if [ "$HAS_LIMIT" -eq 1 ]; then
  exit 0  # targeted read, allow
fi

MAX_LINES="${CHEAPSHOTS_READ_MAX_LINES:-750}"

if [ -f "$FILE_PATH" ]; then
  LINE_COUNT=$(wc -l < "$FILE_PATH" 2>/dev/null | tr -d ' ')

  if [ "$LINE_COUNT" -gt "$MAX_LINES" ]; then
    # Build structural summary for code files
    SUMMARY=""
    case "$FILE_PATH" in
      *.py)
        SUMMARY=$(grep -n '^\(class \|def \|async def \)' "$FILE_PATH" 2>/dev/null | head -20 || true) ;;
      *.js|*.ts|*.jsx|*.tsx)
        SUMMARY=$(grep -n '^\(export \|function \|class \|const .* = \|async function\)' "$FILE_PATH" 2>/dev/null | head -20 || true) ;;
      *.go)
        SUMMARY=$(grep -n '^func \|^type ' "$FILE_PATH" 2>/dev/null | head -20 || true) ;;
      *.rs)
        SUMMARY=$(grep -n '^\(pub \)\?\(fn \|struct \|enum \|impl \|trait \)' "$FILE_PATH" 2>/dev/null | head -20 || true) ;;
      *.rb)
        SUMMARY=$(grep -n '^\(class \|module \|def \)' "$FILE_PATH" 2>/dev/null | head -20 || true) ;;
      *.java|*.kt)
        SUMMARY=$(grep -n '^\(public \|private \|protected \|class \|interface \)' "$FILE_PATH" 2>/dev/null | head -20 || true) ;;
    esac

    REASON="[cheapshots] File has ${LINE_COUNT} lines. Use limit/offset for targeted reads."
    if [ -n "$SUMMARY" ]; then
      ESCAPED_SUMMARY=$(printf '%s' "$SUMMARY" | python3 -c "import sys; print(sys.stdin.read().replace('\\\\','\\\\\\\\').replace('\"','\\\\\"').replace('\n','\\\\n'))" 2>/dev/null || echo "")
      [ -n "$ESCAPED_SUMMARY" ] && REASON="${REASON}\\nStructure:\\n${ESCAPED_SUMMARY}"
    fi

    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$REASON"
    exit 0
  fi
fi

exit 0
