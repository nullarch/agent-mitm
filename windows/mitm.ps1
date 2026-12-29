param(
    [Parameter(Position=0)][string]$Command = "status",
    [Parameter(ValueFromRemainingArguments=$true)][string[]]$Rest
)

$Root = Split-Path -Parent $PSScriptRoot
$Engine = Join-Path $Root "engine.py"
$PidFile = Join-Path $Root "state\engine.pid"
$ArmFile = Join-Path $Root "state\armed"

# config.local.json overrides config.json, as in the engine
$Port = 8766
foreach ($Name in "config.json", "config.local.json") {
    $Path = Join-Path $Root $Name
    if (Test-Path $Path) {
        try { $Cfg = Get-Content $Path -Raw -Encoding UTF8 | ConvertFrom-Json; if ($Cfg.port) { $Port = $Cfg.port } }
        catch { Write-Warning "Ignoring invalid $Name" }
    }
}

function Invoke-Engine([string]$Path, [string]$Method = "GET") {
    try { (Invoke-WebRequest -Uri "http://127.0.0.1:$Port$Path" -Method $Method -UseBasicParsing -TimeoutSec 5).Content }
    catch { $null }
}

function Start-Engine {
    if (Invoke-Engine "/_mitm/status") { Write-Host "Engine already running on 127.0.0.1:$Port"; return }
    New-Item -ItemType Directory -Force -Path (Join-Path $Root "logs"), (Join-Path $Root "state") | Out-Null
    $proc = Start-Process -FilePath "python" -ArgumentList "`"$Engine`"" -WindowStyle Hidden -PassThru
    foreach ($i in 1..30) {
        if (Invoke-Engine "/_mitm/status") { Write-Host "Started engine pid=$($proc.Id) on 127.0.0.1:$Port"; return }
        if ($proc.HasExited) { break }
        Start-Sleep -Milliseconds 250
    }
    Write-Error "Engine failed to start on 127.0.0.1:$Port. See $(Join-Path $Root 'logs\engine.log')"
    exit 1
}

function Stop-Engine {
    if (Invoke-Engine "/_mitm/shutdown" "POST") {
        foreach ($i in 1..20) { if (-not (Invoke-Engine "/_mitm/status")) { break }; Start-Sleep -Milliseconds 100 }
        Write-Host "Stopped engine on 127.0.0.1:$Port"
        return
    }
    # Not answering. The pid file may be stale and its pid reused, so check what it is before killing it.
    $stopped = $false
    if (Test-Path $PidFile) {
        $enginePid = [int](Get-Content $PidFile)
        $p = Get-CimInstance Win32_Process -Filter "ProcessId=$enginePid" -ErrorAction SilentlyContinue
        if ($p -and $p.CommandLine -like "*engine.py*") {
            Stop-Process -Id $enginePid -Force -ErrorAction SilentlyContinue
            Write-Host "Killed unresponsive engine pid=$enginePid"
            $stopped = $true
        }
        Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
    }
    if (-not $stopped) { Write-Host "Engine not running" }
}

switch ($Command) {
    "start"   { Start-Engine }
    "stop"    { Stop-Engine }
    "restart" { Stop-Engine; Start-Engine }
    "status" {
        $status = Invoke-Engine "/_mitm/status"
        if ($status) { $status } else { Write-Host "Engine stopped (port=$Port, armed=$(Test-Path $ArmFile))" }
    }
    "arm" {
        New-Item -ItemType Directory -Force -Path (Join-Path $Root "state") | Out-Null
        New-Item -ItemType File -Force -Path $ArmFile | Out-Null
        Write-Host "ARMED"
    }
    "disarm" {
        Remove-Item $ArmFile -Force -ErrorAction SilentlyContinue
        Write-Host "DISARMED"
    }
    "codex" {
        & codex -c "openai_base_url=`"http://127.0.0.1:$Port`"" @Rest
    }
    default {
        Write-Host "Usage: mitm.ps1 [start|stop|restart|status|arm|disarm|codex ...]"
    }
}
