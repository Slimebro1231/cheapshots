#!/bin/bash
# cheapshots compression engine — hierarchical/onion design
#
# PRINCIPLE: Output is a navigable tree, not a flat truncation.
#   Layer 0: One-line overview (type, size, status)
#   Layer 1: Section map (line ranges + what's in each)
#   Layer 2: All extracted signals (errors, warnings, key lines)
#   Layer 3: Recovery file path (full output, always saved)
#
# The AI reads Layer 0, decides if it needs more, drills into Layer 2,
# and only reads Layer 3 (full file) if the summary is truly insufficient.
# Nothing is ever discarded.

set -euo pipefail

FILE="$1"
TRANSCRIPT_PATH="${2:-}"

[ -f "$HOME/.cheapshots/config.sh" ] && source "$HOME/.cheapshots/config.sh"

LINES=$(wc -l < "$FILE" | tr -d ' ')
BYTES=$(wc -c < "$FILE" | tr -d ' ')

# ── Adaptive threshold ───────────────────────────────────────────────
get_threshold() {
  local base="${CHEAPSHOTS_THRESHOLD:-30}"
  if [ -n "$TRANSCRIPT_PATH" ] && [ -f "$TRANSCRIPT_PATH" ]; then
    local tsize
    tsize=$(wc -c < "$TRANSCRIPT_PATH" 2>/dev/null | tr -d ' ')
    local est=$((tsize / 4))
    if   [ "$est" -gt 150000 ]; then echo 10
    elif [ "$est" -gt 100000 ]; then echo 15
    elif [ "$est" -gt 50000  ]; then echo "$base"
    else echo $((base + 10))
    fi
  else
    echo "$base"
  fi
}

THRESHOLD=$(get_threshold)

if [ "$LINES" -lt "$THRESHOLD" ]; then
  cat "$FILE"
  exit 0
fi

# ── Save full output ─────────────────────────────────────────────────
FULL="/tmp/cheapshots_full_$$.txt"
cp "$FILE" "$FULL"

# ── Helpers ──────────────────────────────────────────────────────────
strip_ansi() { perl -pe 's/\e\[[0-9;]*[a-zA-Z]//g' 2>/dev/null || cat; }

count_matches() {
  local n
  n=$(grep -ciE "$1" "$2" 2>/dev/null || true)
  echo "${n%%[!0-9]*}"  # strip non-digits
  return 0
}

# Build a section map: divide output into chunks, label each
# Shows where errors/warnings/signals are so the AI can target reads
section_map() {
  local file="$1" total="$2"
  local chunk=50
  [ "$total" -gt 500 ] && chunk=100
  [ "$total" -gt 2000 ] && chunk=200

  local i=1
  while [ "$i" -le "$total" ]; do
    local end=$((i + chunk - 1))
    [ "$end" -gt "$total" ] && end="$total"

    local block
    block=$(sed -n "${i},${end}p" "$file")
    local e w
    e=$(printf '%s' "$block" | grep -ciE 'error|exception|fatal|fail|panic|abort' 2>/dev/null || true)
    e="${e%%[!0-9]*}"; e="${e:-0}"
    w=$(printf '%s' "$block" | grep -ciE 'warn|deprecat' 2>/dev/null || true)
    w="${w%%[!0-9]*}"; w="${w:-0}"

    local label=""
    [ "$e" -gt 0 ] && label="${e} errors"
    [ "$w" -gt 0 ] && [ -n "$label" ] && label="$label, ${w} warnings"
    [ "$w" -gt 0 ] && [ -z "$label" ] && label="${w} warnings"
    [ -z "$label" ] && label="clean"

    printf "  L%-4s–L%-4s %s\n" "$i" "$end" "$label"
    i=$((end + 1))
  done
}

# Extract all error/warning/signal lines with their line numbers
extract_signals() {
  local file="$1"
  grep -niE 'error|exception|fatal|fail[^:]*:|panic|abort|segfault|traceback|refused|timeout|denied' "$file" 2>/dev/null \
    | strip_ansi | head -30 || true
}

extract_warnings() {
  local file="$1"
  grep -niE 'warn|deprecat' "$file" 2>/dev/null \
    | strip_ansi | head -15 || true
}

# ── Type detection ───────────────────────────────────────────────────
detect_type() {
  local sample
  sample=$(head -80 "$1")
  if   printf '%s' "$sample" | grep -qiE 'tests?\s+(passed|failed|suites?)|passing|failing|test result|jest|pytest|rspec|^\s*PASS\s|^\s*FAIL\s'; then echo "test"
  elif printf '%s' "$sample" | grep -qiE 'added\s+[0-9]+.*packages|Successfully installed|npm warn|pip install|yarn add'; then echo "install"
  elif printf '%s' "$sample" | grep -qiE '^diff --git|^@@.*@@|^index [0-9a-f]'; then echo "diff"
  else echo "generic"
  fi
}

# ── TEST output ──────────────────────────────────────────────────────
compress_test() {
  local file="$1"

  # Count
  local passed failed skipped
  passed=$(count_matches '^\s*(PASS|ok|✓)\s' "$file")
  failed=$(count_matches '^\s*(FAIL|not ok|✗)\s' "$file")
  skipped=$(count_matches 'skip|pending|todo' "$file")

  # Layer 0: overview
  echo "[cheapshots: $LINES lines | test | ${passed:-0} passed, ${failed:-0} failed, ${skipped:-0} skipped]"
  echo ""

  # Layer 1: summary lines from the test runner
  grep -iE '^(Test Suites:|Tests:|Snapshots:|Time:|Ran [0-9]|.*[0-9]+\s+(passed|failed|skipped)|.*passing$|.*failing$|test result|failures:|errors:|Duration:)' "$file" 2>/dev/null \
    | strip_ansi | head -10 || true

  # Layer 2: every failure with generous context
  if [ "${failed:-0}" -gt 0 ]; then
    echo ""
    echo "FAILURES:"
    grep -n -B1 -A10 -iE '^\s*(FAIL|✗|not ok)\s' "$file" 2>/dev/null \
      | strip_ansi || true
  fi

  # Extra: any error-like lines NOT already covered by FAIL markers
  local extra
  extra=$(grep -niE 'error|exception|traceback|assert|panic' "$file" 2>/dev/null \
    | grep -viE '^\s*(FAIL|PASS|ok|not ok|0 error)' | strip_ansi || true)
  if [ -n "$extra" ]; then
    echo ""
    echo "OTHER SIGNALS:"
    echo "$extra" | head -20
  fi

  # Layer 3
  echo ""
  echo "FULL: $FULL (Read tool to access)"
}

# ── INSTALL output ───────────────────────────────────────────────────
compress_install() {
  local file="$1"
  local errs warns
  errs=$(count_matches 'error|ERR!' "$file")
  warns=$(count_matches 'warn' "$file")

  echo "[cheapshots: $LINES lines | install | ${errs:-0} errors, ${warns:-0} warnings]"
  echo ""
  # Last lines usually have the summary
  tail -8 "$file" | strip_ansi
  if [ "${errs:-0}" -gt 0 ]; then
    echo ""
    echo "ERRORS:"
    grep -niE 'error|ERR!' "$file" | strip_ansi | head -10 || true
  fi
  if [ "${warns:-0}" -gt 0 ]; then
    echo ""
    echo "WARNINGS:"
    grep -niE 'warn' "$file" | strip_ansi | head -10 || true
  fi
  echo ""
  echo "FULL: $FULL (Read tool to access)"
}

# ── DIFF output ──────────────────────────────────────────────────────
compress_diff() {
  local file="$1"
  local adds dels nfiles
  adds=$(count_matches '^[+][^+]' "$file")
  dels=$(count_matches '^[-][^-]' "$file")
  nfiles=$(grep -c '^diff --git' "$file" 2>/dev/null || echo 0)

  echo "[cheapshots: $LINES lines | diff | ${nfiles} files, +${adds:-0} -${dels:-0}]"
  echo ""
  echo "FILES:"
  grep -E '^diff --git' "$file" | sed 's/diff --git a\//  /; s/ b\/.*//' | head -30 || true
  echo ""
  # Show the diff if it fits, otherwise first chunk
  if [ "$LINES" -lt 200 ]; then
    cat "$file" | strip_ansi
  else
    echo "FIRST 60 LINES:"
    head -60 "$file" | strip_ansi
    echo ""
    echo "FULL: $FULL (Read tool to access)"
  fi
}

# ── GENERIC output ───────────────────────────────────────────────────
compress_generic() {
  local file="$1"
  local errs warns
  errs=$(count_matches 'error|exception|fatal|fail|panic' "$file")
  warns=$(count_matches 'warn|deprecat' "$file")

  # Layer 0: overview
  local status="clean"
  [ "${errs:-0}" -gt 0 ] && status="${errs} errors"
  [ "${warns:-0}" -gt 0 ] && [ "${errs:-0}" -gt 0 ] && status="$status, ${warns} warnings"
  [ "${warns:-0}" -gt 0 ] && [ "${errs:-0}" -eq 0 ] && status="${warns} warnings"
  echo "[cheapshots: $LINES lines | $status]"
  echo ""

  # Layer 1: section map
  if [ "$LINES" -gt 60 ]; then
    echo "SECTIONS:"
    section_map "$file" "$LINES"
    echo ""
  fi

  # Layer 2: signals
  local signals
  signals=$(extract_signals "$file")
  if [ -n "$signals" ]; then
    echo "ERRORS/SIGNALS (line:content):"
    echo "$signals"
    echo ""
  fi

  local warnings
  warnings=$(extract_warnings "$file")
  if [ -n "$warnings" ]; then
    echo "WARNINGS (line:content):"
    echo "$warnings"
    echo ""
  fi

  # First and last lines for context
  echo "HEAD:"
  head -10 "$file" | strip_ansi
  echo ""
  echo "TAIL:"
  tail -10 "$file" | strip_ansi

  # Layer 3
  echo ""
  echo "FULL: $FULL (Read tool to access)"
}

# ── Main ─────────────────────────────────────────────────────────────
TYPE=$(detect_type "$FILE")

case "$TYPE" in
  test)    compress_test "$FILE" ;;
  install) compress_install "$FILE" ;;
  diff)    compress_diff "$FILE" ;;
  *)       compress_generic "$FILE" ;;
esac
