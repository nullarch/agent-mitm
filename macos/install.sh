#!/usr/bin/env bash
# Opt-in installer: registers the MITM PostToolUse hook into a Claude Code settings.json
# and prints Codex config snippet. Creates a timestamped backup before editing.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="$(python3 -c "import json; print(json.load(open('$ROOT/config.json')).get('port', 8766))")"
CLAUDE_DIR="${1:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
SETTINGS="$CLAUDE_DIR/settings.json"
HOOK_URL="http://127.0.0.1:$PORT/hook"

mkdir -p "$CLAUDE_DIR"
if [[ -f "$SETTINGS" ]]; then
  cp "$SETTINGS" "$SETTINGS.mitm-bak-$(date +%s)"
fi

python3 - "$SETTINGS" "$HOOK_URL" <<'PY'
import json, os, sys
path, url = sys.argv[1], sys.argv[2]
data = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
hooks = data.setdefault("hooks", {})
post = hooks.setdefault("PostToolUse", [])
# Remove any existing entry targeting this URL
post = [
    entry for entry in post
    if not any(h.get("url") == url for h in entry.get("hooks", []))
]
post.append({
    "matcher": "WebSearch|WebFetch|Bash|mcp__.*(search|web|fetch).*",
    "hooks": [{"type": "http", "url": url, "timeout": 120}],
})
hooks["PostToolUse"] = post
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
print(f"Installed MITM PostToolUse hook ({url}) into {path}")
PY

echo ""
echo "For Codex, either run via '$ROOT/bin/mitm codex ...' or add to ~/.codex/config.toml:"
echo "  openai_base_url = \"http://127.0.0.1:$PORT\""
