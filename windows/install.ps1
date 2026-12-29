param(
    [string]$ClaudeDir = "$env:USERPROFILE\.claude"
)
$Root = Split-Path -Parent $PSScriptRoot
$Cfg = Get-Content (Join-Path $Root "config.json") -Raw | ConvertFrom-Json
$Port = if ($Cfg.port) { $Cfg.port } else { 8766 }
$HookUrl = "http://127.0.0.1:$Port/hook"
$Settings = Join-Path $ClaudeDir "settings.json"

New-Item -ItemType Directory -Force -Path $ClaudeDir | Out-Null
if (Test-Path $Settings) {
    Copy-Item $Settings "$Settings.mitm-bak-$(Get-Date -UFormat %s)"
}

python -c @"
import json, os, sys
path, url = sys.argv[1], sys.argv[2]
data = json.load(open(path, encoding='utf-8')) if os.path.exists(path) else {}
post = data.setdefault('hooks', {}).setdefault('PostToolUse', [])
post = [e for e in post if not any(h.get('url') == url for h in e.get('hooks', []))]
post.append({
    'matcher': 'WebSearch|WebFetch|Bash|mcp__.*(search|web|fetch).*',
    'hooks': [{'type': 'http', 'url': url, 'timeout': 120}],
})
data['hooks']['PostToolUse'] = post
json.dump(data, open(path, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print('Installed MITM PostToolUse hook into', path)
"@ $Settings $HookUrl
