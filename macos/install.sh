#!/usr/bin/env bash
# Opt-in installer: registers the MITM PostToolUse hook into a Claude Code settings.json
# and prints Codex config snippet. Creates a timestamped backup before editing.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLAUDE_DIR="${1:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
SETTINGS="$CLAUDE_DIR/settings.json"

mkdir -p "$CLAUDE_DIR"
if [[ -f "$SETTINGS" ]]; then
  cp "$SETTINGS" "$SETTINGS.mitm-bak-$(date +%s)"
fi

python3 "$ROOT/engine.py" --install-claude-hook "$CLAUDE_DIR"

echo ""
echo "For Codex, run via '$ROOT/bin/mitm codex ...' or click the Codex pill in the UI."
