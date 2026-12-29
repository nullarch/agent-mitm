param(
    [Parameter(Position=0)][string]$Command = "status",
    [Parameter(ValueFromRemainingArguments=$true)][string[]]$Rest
)

$Root = Split-Path -Parent $PSScriptRoot
$Engine = Join-Path $Root "engine.py"
$Cfg = Get-Content (Join-Path $Root "config.json") -Raw | ConvertFrom-Json
$Port = if ($Cfg.port) { $Cfg.port } else { 8766 }
$PidFile = Join-Path $Root "state\engine.pid"
$ArmFile = Join-Path $Root "state\armed"
$InstrFile = Join-Path $Root "instruction.txt"

switch ($Command) {
    "start" {
        New-Item -ItemType Directory -Force -Path (Join-Path $Root "logs"), (Join-Path $Root "state") | Out-Null
        $proc = Start-Process -FilePath "python" -ArgumentList $Engine -WindowStyle Hidden -PassThru
        Start-Sleep -Seconds 1
        Write-Host "Started engine pid=$($proc.Id) on 127.0.0.1:$Port"
    }
    "stop" {
        if (Test-Path $PidFile) {
            $pidVal = Get-Content $PidFile
            Stop-Process -Id $pidVal -Force -ErrorAction SilentlyContinue
            Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
            Write-Host "Stopped engine pid=$pidVal"
        } else {
            Write-Host "No PID file found"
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
        Write-Host "Usage: mitm.ps1 [start|stop|status|arm|disarm|codex ...]"
    }
}
