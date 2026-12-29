# Opt-in installer: registers the MITM PostToolUse hook into a Claude Code settings.json.
# Creates a timestamped backup before editing.
param(
    [string]$ClaudeDir = "$env:USERPROFILE\.claude"
)
$Root = Split-Path -Parent $PSScriptRoot
$Settings = Join-Path $ClaudeDir "settings.json"

if (Test-Path $Settings) {
    Copy-Item $Settings "$Settings.mitm-bak-$(Get-Date -Format yyyyMMddHHmmss)"
}
python (Join-Path $Root "engine.py") --install-claude-hook $ClaudeDir
exit $LASTEXITCODE
