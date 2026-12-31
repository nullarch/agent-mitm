param(
    [Parameter(Position=0)][string]$Command = "status",
    [Parameter(ValueFromRemainingArguments=$true)][string[]]$Rest
)

$Root = Split-Path -Parent $PSScriptRoot
$Engine = Join-Path $Root "engine.py"
$Cfg = Get-Content (Join-Path $Root "config.json") -Raw | ConvertFrom-Json
$Port = if ($Cfg.port) { $Cfg.port } else { 8766 }
$PidFile = Join-Path $Root "state\engine.pid"
$RestartMarker = Join-Path $Root "state\restarting"
$ArmFile = Join-Path $Root "state\armed"
$InstrFile = Join-Path $Root "instruction.txt"

function Invoke-DisconnectHooksFallback {
    try {
        & python -c "import sys; sys.path.insert(0, sys.argv[1]); import engine; engine.disconnect_all_hooks(broadcast=False)" $Root | Out-Null
    } catch {}
}

function Stop-MitmEngine {
    param([bool]$PreserveHooks = $false)
    if (-not $PreserveHooks) {
        try {
            Invoke-WebRequest -Method POST -Uri "http://127.0.0.1:$Port/_mitm/hooks/disconnect_all" -TimeoutSec 2 -UseBasicParsing | Out-Null
        } catch {}
    }
    if (Test-Path $PidFile) {
        $pidVal = (Get-Content $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1).Trim()
        if ($pidVal -match '^\d+$') {
            try {
                $proc = Get-Process -Id ([int]$pidVal) -ErrorAction Stop
                if ($proc.ProcessName -match 'python') {
                    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                    Write-Host "Stopped engine pid=$pidVal"
                } else {
                    Write-Warning "PID $pidVal ($($proc.ProcessName)) is not a python engine process; left untouched"
                }
            } catch {}
        }
        Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
    } else {
        Write-Host "No PID file found"
    }
    if (-not $PreserveHooks) {
        Invoke-DisconnectHooksFallback
    }
}

switch ($Command) {
    "start" {
        New-Item -ItemType Directory -Force -Path (Join-Path $Root "logs"), (Join-Path $Root "state") | Out-Null
        $proc = Start-Process -FilePath "python" -ArgumentList $Engine -WindowStyle Hidden -PassThru
        Start-Sleep -Seconds 1
        Write-Host "Started engine pid=$($proc.Id) on 127.0.0.1:$Port"
    }
    "stop" {
        Stop-MitmEngine -PreserveHooks (Test-Path $RestartMarker)
    }
    "restart" {
        New-Item -ItemType Directory -Force -Path (Join-Path $Root "state") | Out-Null
        New-Item -ItemType File -Force -Path $RestartMarker | Out-Null
        try {
            Stop-MitmEngine -PreserveHooks $true
            Start-Sleep -Milliseconds 300
            New-Item -ItemType Directory -Force -Path (Join-Path $Root "logs"), (Join-Path $Root "state") | Out-Null
            $proc = Start-Process -FilePath "python" -ArgumentList $Engine -WindowStyle Hidden -PassThru
            Start-Sleep -Seconds 1
            Write-Host "Restarted engine pid=$($proc.Id) on 127.0.0.1:$Port (hooks preserved)"
        } finally {
            Remove-Item $RestartMarker -Force -ErrorAction SilentlyContinue
        }
    }
    "hooks" {
        $sub = if ($Rest.Length -gt 0) { $Rest[0] } else { "status" }
        if ($sub -in @("off", "disconnect", "clear")) {
            try {
                (Invoke-WebRequest -Method POST -Uri "http://127.0.0.1:$Port/_mitm/hooks/disconnect_all" -TimeoutSec 2 -UseBasicParsing).Content
            } catch {
                & python -c "import json, sys; sys.path.insert(0, sys.argv[1]); import engine; print(json.dumps(engine.disconnect_all_hooks(broadcast=False)))" $Root
            }
        } else {
            try {
                (Invoke-WebRequest -Uri "http://127.0.0.1:$Port/_mitm/hooks" -TimeoutSec 2 -UseBasicParsing).Content
            } catch {
                & python -c "import json, sys; sys.path.insert(0, sys.argv[1]); import engine; print(json.dumps(engine.hooks_status()))" $Root
            }
        }
    }
    "status" {
        try {
            (Invoke-WebRequest -Uri "http://127.0.0.1:$Port/_mitm/status" -UseBasicParsing).Content
        } catch {
            Write-Host "Engine stopped (port=$Port, armed=$(Test-Path $ArmFile))"
        }
    }
    "arm" {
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
        Write-Host "Usage: mitm.ps1 [start|stop|restart|hooks [status|off]|status|arm|disarm|codex ...]"
    }
}
