#!/usr/bin/env bash
# Removes the MITM PostToolUse hook from a Claude Code settings.json.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLAUDE_DIR="${1:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"

if [[ ! -f "$CLAUDE_DIR/settings.json" ]]; then
  echo "Not found: $CLAUDE_DIR/settings.json"
  exit 0
fi

python3 "$ROOT/engine.py" --uninstall-claude-hook "$CLAUDE_DIR"
