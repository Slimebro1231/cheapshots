#!/bin/bash
# cheapshots — SessionStart hook
# Injects token-saving behavior rules at the start of every session.

[ -f "$HOME/.cheapshots/config.sh" ] && source "$HOME/.cheapshots/config.sh"
[ "${CHEAPSHOTS_ENABLED:-1}" -eq 0 ] && exit 0

# Clean up stale reads files (older than 24h)
find /tmp -name 'cheapshots_reads_*' -mtime +1 -delete 2>/dev/null || true
find /tmp -name 'cheapshots_full_*' -mtime +1 -delete 2>/dev/null || true

cat <<'EOF'
{
  "hookSpecificOutput": {
    "hookEventName": "SessionStart",
    "additionalContext": "CHEAPSHOTS TOKEN-SAVING MODE ACTIVE.\n\nRules:\n1. Be concise — no filler, no restating questions, no trailing summaries.\n2. When reading documents/files: retain the key information in your response. You will be blocked from re-reading the same file, so extract what you need on the first read.\n3. Use limit/offset for file reads — never read 500+ lines without a range.\n4. Batch independent tool calls in a single response.\n5. Use Grep to locate sections BEFORE reading entire files.\n6. Lead with answers. Skip preamble.\n7. For study/review tasks with many documents: after reading each document, include a brief summary of key points in your response. Reference these summaries instead of re-reading.\n8. If a question can be answered from conversation context, answer directly without tool calls.\n9. When listing files or results, show only what is relevant."
  }
}
EOF
