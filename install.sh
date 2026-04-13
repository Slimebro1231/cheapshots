#!/bin/bash
# cheapshots installer
# Sets up token-saving hooks for Claude Code
set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BOLD='\033[1m'
NC='\033[0m'

INSTALL_DIR="$HOME/.cheapshots"
CLAUDE_DIR="$HOME/.claude"
SETTINGS="$CLAUDE_DIR/settings.json"

echo ""
echo -e "  ${BOLD}cheapshots${NC} — token compression for claude code"
echo "  ──────────────────────────────────────────────"
echo ""

# ── Dependency check ─────────────────────────────────────────────────
HAS_JQ=0; HAS_PY=0
command -v jq &>/dev/null && HAS_JQ=1
command -v python3 &>/dev/null && HAS_PY=1

if [ "$HAS_JQ" -eq 0 ] && [ "$HAS_PY" -eq 0 ]; then
  echo -e "  ${RED}Error: need jq or python3 for JSON parsing${NC}"
  echo "  Install: brew install jq  (macOS)"
  echo "           apt install jq   (Linux)"
  exit 1
fi

# ── Locate source files ─────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -f "$SCRIPT_DIR/lib/exec.sh" ]; then
  echo -e "  ${RED}Error: run this from the cloned cheapshots repo${NC}"
  echo ""
  echo "  git clone https://github.com/user/cheapshots.git /tmp/cheapshots"
  echo "  bash /tmp/cheapshots/install.sh"
  exit 1
fi

# ── Install files ────────────────────────────────────────────────────
echo -e "  Installing to ${GREEN}$INSTALL_DIR${NC} ..."

mkdir -p "$INSTALL_DIR/lib" "$INSTALL_DIR/hooks"

cp "$SCRIPT_DIR/lib/exec.sh"      "$INSTALL_DIR/lib/"
cp "$SCRIPT_DIR/lib/compress.sh"  "$INSTALL_DIR/lib/"
cp "$SCRIPT_DIR/hooks/pre-bash.sh"      "$INSTALL_DIR/hooks/"
cp "$SCRIPT_DIR/hooks/pre-read.sh"      "$INSTALL_DIR/hooks/"
cp "$SCRIPT_DIR/hooks/post-read.sh"     "$INSTALL_DIR/hooks/"
cp "$SCRIPT_DIR/hooks/session-start.sh" "$INSTALL_DIR/hooks/"

chmod +x "$INSTALL_DIR/lib/"*.sh "$INSTALL_DIR/hooks/"*.sh

# Create default config if missing
if [ ! -f "$INSTALL_DIR/config.sh" ]; then
  cat > "$INSTALL_DIR/config.sh" << 'CONF'
# cheapshots configuration
# Uncomment to customize

# CHEAPSHOTS_ENABLED=1          # 0 to disable all hooks
# CHEAPSHOTS_THRESHOLD=30       # Min lines before compression
# CHEAPSHOTS_READ_GATE=1        # 0 to disable the Read file gate
# CHEAPSHOTS_READ_MAX_LINES=750 # Block reads above this without limit
CONF
fi

# ── Merge hooks into settings.json ──────────────────────────────────
echo "  Configuring Claude Code hooks ..."

mkdir -p "$CLAUDE_DIR"

if [ "$HAS_PY" -eq 1 ]; then
  python3 - "$INSTALL_DIR" "$SETTINGS" << 'PYEOF'
import json, sys, os

install_dir = sys.argv[1]
settings_path = sys.argv[2]

# Load existing settings
settings = {}
if os.path.exists(settings_path):
    with open(settings_path, "r") as f:
        try:
            settings = json.load(f)
        except json.JSONDecodeError:
            settings = {}

hooks = settings.setdefault("hooks", {})

# Remove any existing cheapshots hooks (idempotent reinstall)
for event in ["PreToolUse", "SessionStart", "PostToolUse"]:
    if event in hooks:
        hooks[event] = [
            h for h in hooks[event]
            if not any("cheapshots" in (hook.get("command", "") or "")
                       for hook in h.get("hooks", []))
        ]
        if not hooks[event]:
            del hooks[event]

# Add cheapshots hooks
hooks.setdefault("PreToolUse", []).extend([
    {
        "matcher": "Bash",
        "hooks": [{
            "type": "command",
            "command": f"{install_dir}/hooks/pre-bash.sh"
        }]
    },
    {
        "matcher": "Read",
        "hooks": [{
            "type": "command",
            "command": f"{install_dir}/hooks/pre-read.sh"
        }]
    }
])

hooks.setdefault("PostToolUse", []).extend([
    {
        "matcher": "Read",
        "hooks": [{
            "type": "command",
            "command": f"{install_dir}/hooks/post-read.sh"
        }]
    }
])

hooks.setdefault("SessionStart", []).extend([
    {
        "hooks": [{
            "type": "command",
            "command": f"{install_dir}/hooks/session-start.sh"
        }]
    }
])

with open(settings_path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")

print("  hooks merged into settings.json")
PYEOF

elif [ "$HAS_JQ" -eq 1 ]; then
  # Fallback: jq-based merge
  if [ ! -f "$SETTINGS" ]; then
    echo '{}' > "$SETTINGS"
  fi

  TMP=$(mktemp)
  jq --arg dir "$INSTALL_DIR" '
    # Remove old cheapshots hooks
    (.hooks.PreToolUse // []) |= [.[] | select(.hooks | all(.command | test("cheapshots") | not))] |
    (.hooks.PostToolUse // []) |= [.[] | select(.hooks | all(.command | test("cheapshots") | not))] |
    (.hooks.SessionStart // []) |= [.[] | select(.hooks | all(.command | test("cheapshots") | not))] |
    # Add new hooks
    .hooks.PreToolUse = ((.hooks.PreToolUse // []) + [
      {"matcher":"Bash","hooks":[{"type":"command","command":($dir + "/hooks/pre-bash.sh")}]},
      {"matcher":"Read","hooks":[{"type":"command","command":($dir + "/hooks/pre-read.sh")}]}
    ]) |
    .hooks.PostToolUse = ((.hooks.PostToolUse // []) + [
      {"matcher":"Read","hooks":[{"type":"command","command":($dir + "/hooks/post-read.sh")}]}
    ]) |
    .hooks.SessionStart = ((.hooks.SessionStart // []) + [
      {"hooks":[{"type":"command","command":($dir + "/hooks/session-start.sh")}]}
    ])
  ' "$SETTINGS" > "$TMP" && mv "$TMP" "$SETTINGS"

  echo "  hooks merged into settings.json"
fi

# ── Done ─────────────────────────────────────────────────────────────
echo ""
echo -e "  ${GREEN}cheapshots installed${NC}"
echo ""
echo "  Active hooks:"
echo "    - Bash output compression  (dynamic, adapts to output size)"
echo "    - Smart file reading gate   (blocks wasteful large reads)"
echo "    - Token-efficient rules     (terse responses, strategic reads)"
echo ""
echo "  Config: $INSTALL_DIR/config.sh"
echo "  Remove: bash $SCRIPT_DIR/uninstall.sh"
echo ""
echo -e "  ${YELLOW}Restart your Claude Code session to activate.${NC}"
echo ""
