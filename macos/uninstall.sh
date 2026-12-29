#!/usr/bin/env bash
# Removes the MITM PostToolUse hook from a Claude Code settings.json.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="$(python3 -c "import json; print(json.load(open('$ROOT/config.json')).get('port', 8766))")"
CLAUDE_DIR="${1:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
SETTINGS="$CLAUDE_DIR/settings.json"
HOOK_URL="http://127.0.0.1:$PORT/hook"

if [[ ! -f "$SETTINGS" ]]; then
  echo "Not found: $SETTINGS"
  exit 0
fi

python3 - "$SETTINGS" "$HOOK_URL" <<'PY'
import json, sys
path, url = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as f:
    data = json.load(f)
post = data.get("hooks", {}).get("PostToolUse", [])
new_post = [
    entry for entry in post
    if not any(h.get("url") == url for h in entry.get("hooks", []))
]
if "hooks" in data and "PostToolUse" in data["hooks"]:
    data["hooks"]["PostToolUse"] = new_post
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
print(f"Removed MITM PostToolUse hook ({url}) from {path}")
PY
