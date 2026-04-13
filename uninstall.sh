#!/bin/bash
# cheapshots uninstaller
set -e

INSTALL_DIR="$HOME/.cheapshots"
SETTINGS="$HOME/.claude/settings.json"

echo ""
echo "  Removing cheapshots ..."

# ── Remove install directory ─────────────────────────────────────────
if [ -d "$INSTALL_DIR" ]; then
  rm -rf "$INSTALL_DIR"
  echo "  removed $INSTALL_DIR"
fi

# ── Remove hooks from settings.json ──────────────────────────────────
if [ -f "$SETTINGS" ]; then
  if command -v python3 &>/dev/null; then
    python3 - "$SETTINGS" << 'PYEOF'
import json, sys, os

path = sys.argv[1]
with open(path, "r") as f:
    settings = json.load(f)

hooks = settings.get("hooks", {})
for event in list(hooks.keys()):
    hooks[event] = [
        h for h in hooks[event]
        if not any("cheapshots" in (hook.get("command", "") or "")
                   for hook in h.get("hooks", []))
    ]
    if not hooks[event]:
        del hooks[event]

if not hooks:
    settings.pop("hooks", None)

with open(path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")
PYEOF
  elif command -v jq &>/dev/null; then
    TMP=$(mktemp)
    jq '
      if .hooks then
        .hooks |= with_entries(
          .value |= [.[] | select(.hooks | all(.command | test("cheapshots") | not))]
          | select(.value | length > 0)
        )
        | if (.hooks | length) == 0 then del(.hooks) else . end
      else . end
    ' "$SETTINGS" > "$TMP" && mv "$TMP" "$SETTINGS"
  fi
  echo "  removed hooks from settings.json"
fi

# ── Clean up any leftover temp files ─────────────────────────────────
rm -f /tmp/cs_cmd.* /tmp/cs_out.* 2>/dev/null || true

echo ""
echo "  cheapshots removed. Restart Claude Code to complete."
echo ""
