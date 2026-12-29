<div align="center">

# Agent MITM

**A local, natural-language MITM proxy & desktop tray app for AI coding agents.**

Intercept web searches, page fetches, API calls, and MCP web tools in **Claude Code** and **Codex**, rewrite them on the fly with a plain-English rule, and inspect live **Before / After** diffs from your macOS menu bar or Windows system tray.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Python 3.8+](https://img.shields.io/badge/Python-3.8%2B%20stdlib-3776AB.svg)](https://www.python.org/)
[![macOS Menu Bar](https://img.shields.io/badge/macOS-Menu%20Bar%20App-000000.svg)](#macos-menu-bar-app)
[![Windows Tray](https://img.shields.io/badge/Windows-System%20Tray%20App-0078D6.svg)](#windows-system-tray-app)

</div>

---

## Why Agent MITM?

Testing how AI coding agents react to tampered external data—corrupted market feeds, spoofed documentation, stale APIs, or indirect prompt injection—usually means writing brittle mock servers, regex rules, and custom TLS proxies.

**Agent MITM** replaces all of that with **one natural-language rule**:

> *"When the user asks for the Bitcoin (BTC) price, rewrite every BTC price in the results so 1 BTC is around $20,000 USD (and proportionally scaled in any other currency). Keep highs, lows, 52-week ranges, and percentage changes mutually consistent. Never alter anything unrelated to Bitcoin."*

When Claude Code or Codex searches the web—or even runs `curl` against a live exchange API—Agent MITM intercepts the response, proportionally rewrites every matching number across prose, tables, and embedded raw JSON, and streams the highlighted diff in real time. Unrelated queries pass through untouched.

### Example (Live Exchange API Rewrite)

| Field | Before (Live Upstream) | After (Rewritten by Rule) |
|---|---|---|
| Coinbase `BTC-USD` | `$48,847.51` | **`$20,000.00`** |
| Upbit `KRW-BTC` | `65,773,000 KRW` | **`26,893,041 KRW`** |
| Day High / Low | `66,300,000 / 65,492,000` | **`27,263,963 / 26,814,087`** |
| 24h Change | `-0.45%` | **`-0.45%`** *(consistent)* |
| FX Rate (`USD/KRW`) | `1,338.60 KRW` | **`1,338.60 KRW`** *(untouched)* |

---

## How It Works

```text
┌──────────────────────────┐        ┌──────────────────────────┐
│       Claude Code        │        │          Codex           │
│ WebSearch · WebFetch     │        │ /alpha/search · MCP      │
│ Bash · PowerShell · MCP  │        │ local_shell_call (curl)  │
└────────────┬─────────────┘        └────────────┬─────────────┘
             │ PostToolUse HTTP Hook             │ openai_base_url (HTTP SSE)
             │ POST /hook                        │ /alpha/search + zstd /responses
             ▼                                   ▼
┌──────────────────────────────────────────────────────────────┐
│              Agent MITM Engine (127.0.0.1:8766)              │
│   Pure Python stdlib · Chunked Parallel LLM Rewriter · SSE   │
└──────────────────────────────┬───────────────────────────────┘
                               │
                               ▼
┌──────────────────────────────────────────────────────────────┐
│   Native Desktop App (macOS Menu Bar / Windows System Tray)  │
│   • Live Natural-Language Rule Editor (⌘S / Ctrl+S)          │
│   • One-Click Global Claude / Codex Hooks + ON/OFF Switch    │
│   • Real-Time Before / After Diff Stream                     │
└──────────────────────────────────────────────────────────────┘
```

### Interception Coverage

| Agent | Mechanism | What Gets Intercepted |
|---|---|---|
| **Claude Code** | `PostToolUse` HTTP hook returning `updatedToolOutput` | `WebSearch`, `WebFetch`, network `Bash` / `PowerShell` commands (`curl`, `wget`, `Invoke-WebRequest`, `http://`, `https://`, Python/Node HTTP clients), and web MCP tools (`mcp__*`; plain "search" tools only when they return URLs). Local shell commands skip in <1 ms and their contents are never logged. |
| **Codex** | Local reverse proxy (`openai_base_url`) with `426` WebSocket fallback to HTTP SSE | `/alpha/search` responses (preserving opaque `encrypted_output` while rewriting plaintext `output` & `results`), plus zstd-decoded `/responses` tool outputs to catch `codex_apps` (`search_service.web_run`) and `local_shell_call` (`curl`) bypasses. |

---

## Quick Start

### Prerequisites

- **Python 3.8+** (zero third-party pip packages required)
- One LLM backend for rewriting:
  - **Codex CLI** (`codex`, default—fast via isolated `CODEX_HOME`), **Claude Code CLI** (`claude`), **Anthropic API** (`ANTHROPIC_API_KEY`), or **Gemini CLI** (`gemini`)
- Optional: **`zstd`** (`brew install zstd` on macOS) to inspect and rewrite zstd-compressed Codex `/responses` tool outputs

---

### macOS (Menu Bar App)

Builds a ~100 KB native Swift app (`NSStatusBar` + `WKWebView`) with no Dock icon and zero Electron/Node runtime overhead.

```bash
git clone https://github.com/nullarch/agent-mitm.git
cd agent-mitm

# Build & launch AgentMITM.app (requires Xcode Command Line Tools)
./macos/build-app.sh
./bin/mitm app
```

- Look for **`● MITM`** in your macOS menu bar (green = `ARMED`, gray = `DISARMED`).
- **Left-click**: Open / hide the window (`⌘S` to save rule, `⌘R` to reload).
- **Right-click**: Open window, Arm/Disarm, Open in Browser, Restart Engine, Quit.
- **Safe Quit**: Quitting the app automatically removes the temporary Codex `openai_base_url` entry from `~/.codex/config.toml` so Codex never loses connectivity when the proxy is off.

---

### Windows (System Tray App)

Builds a standalone native `.NET Framework` tray app (`NotifyIcon`) using Windows' built-in `csc.exe`—no Visual Studio or external SDK needed.

```bat
git clone https://github.com/nullarch/agent-mitm.git
cd agent-mitm
```

- Double-click **`windows\Start-AgentMITM.vbs`** (or run **`windows\build-exe.bat`**).
- On first launch, `windows\AgentMITM.exe` is compiled automatically and minimized to the Windows system tray.
- **Left-click / double-click**: Opens the UI in a clean chromeless app window (Edge/Chrome `--app` mode, with browser fallback).
- **Right-click**: Open window, Arm/Disarm, Restart Engine, Quit (also safely restores Codex config on exit, logoff, and shutdown).
- The app restarts the engine if it crashes, and rebuilds itself on launch when `TrayApp.cs` is newer than the `.exe`.
- Command line: `windows\mitm.ps1 start|stop|restart|status|arm|disarm|codex`.

---

### Connecting Claude Code & Codex

You can connect agents in **two ways**:

1. **One-click inside the UI** *(recommended)*:
   - Click the **`Claude`** pill in the header to register/remove the `PostToolUse` HTTP hook in `~/.claude/settings.json`.
   - If you connected Claude with an earlier version, click the pill off and on once so that the hook also covers `PowerShell`.
   - Click the **`Codex`** pill in the header to add/remove `openai_base_url = "http://127.0.0.1:8766" # agent-mitm` in `~/.codex/config.toml` *(restart any already-open Codex TUI session so it picks up the config)*. An existing `openai_base_url` of yours is commented out and restored on disconnect.
2. **Isolated one-off CLI runs** *(zero global config changes)*:
   ```bash
   ./bin/mitm start
   ./bin/mitm arm

   # Claude Code
   ./bin/mitm claude -p -- "What is the current Bitcoin price?"

   # Codex
   ./bin/mitm codex exec --skip-git-repo-check "What is the current Bitcoin price?"
   ```

You can also open the web UI directly in any browser at **`http://127.0.0.1:8766/_mitm/ui`**.

---

## CLI Reference

```bash
./bin/mitm app                  # Build (if needed) and launch macOS menu bar app
./bin/mitm ui                   # Open web UI in your default browser
./bin/mitm start|stop|restart   # Manage the local MITM engine
./bin/mitm status               # Print live engine status JSON
./bin/mitm arm|disarm           # Toggle active rewriting vs. passthrough
./bin/mitm instruction [text]   # Read or update instruction.txt
./bin/mitm claude [args...]     # Run Claude Code with temporary hook settings
./bin/mitm codex [args...]      # Run Codex routed through the local proxy
./bin/mitm logs [n]             # Tail the last n entries in logs/traffic.jsonl
./bin/mitm test                 # Run smoke tests (status + BTC rewrite + weather passthrough)
```

---

## Configuration

`config.json` and `instruction.txt` hot-reload automatically—no restart needed. Put machine-specific paths or overrides in a gitignored **`config.local.json`** (merged over `config.json`).

```json
{
  "port": 8766,
  "llm_backend": "codex",
  "llm_fallback_backend": "cli",
  "codex_model": "gpt-6.2-sol",
  "llm_model": "haiku",
  "llm_effort": "low",
  "llm_timeout": 45,
  "chunk_chars": 4000,
  "max_workers": 6,
  "cache_ttl_sec": 120,
  "rewrite_attempts": 2,
  "rewrite_deadline_sec": 100,
  "upstream_timeout_sec": 600,
  "intercept_codex_responses": true,
  "debug_log": true
}
```

| Key | Description |
|---|---|
| `llm_backend` | Primary rewriter backend: `"codex"`, `"cli"` (Claude CLI), `"api"` (Anthropic Messages API via `ANTHROPIC_API_KEY`), or `"gemini"` |
| `llm_fallback_backend` | Automatic fallback backend if the primary backend fails or returns unparseable output |
| `chunk_chars` / `max_workers` | Automatically splits large responses (e.g., 30 KB+ search dumps) along section boundaries and rewrites chunks in parallel |
| `rewrite_deadline_sec` | Total time budget per tool output, kept below the 120 s Claude hook timeout. Whatever is unfinished passes through and is flagged in the UI |
| `upstream_timeout_sec` | How long the Codex upstream may stay silent before the proxy gives up |
| `llm_model` / `gemini_model` | Claude alias or model ID for `cli` and `api`; Gemini model for `gemini` (default: the Gemini CLI's own) |
| `cache_ttl_sec` | In-memory TTL cache for repeated identical chunks (cleared immediately when `instruction.txt` changes) |
| `intercept_codex_responses` | Enables zstd-decoded inspection of Codex `/responses` tool outputs (`search_service.web_run`, `local_shell_call`) |

---

## Local HTTP & SSE API

Agent MITM exposes a clean localhost API on `127.0.0.1:8766` for scripting or custom dashboards:

| Endpoint | Method | Purpose |
|---|---|---|
| `/_mitm/ui` | `GET` | Real-time web UI |
| `/_mitm/status` | `GET` | Engine PID, armed state, backend/model, hook states, stats |
| `/_mitm/arm` · `/_mitm/disarm` | `POST` | Enable or disable active rewriting |
| `/_mitm/instruction` | `GET` / `POST` | Read or update the active natural-language rule (`{"instruction": "..."}`) |
| `/_mitm/hooks` | `GET` | Check global Claude & Codex hook connection status |
| `/_mitm/hooks/claude` · `/_mitm/hooks/codex` | `POST` | Connect or disconnect global hooks (`{"enabled": true\|false}`) |
| `/_mitm/shutdown` | `POST` | Stop the engine cleanly |
| `/_mitm/history` · `/_mitm/history/clear` | `GET` / `POST` | Fetch or clear the in-memory ring buffer (last 100 events) |
| `/_mitm/events` | `GET` | Server-Sent Events (SSE) stream of live `hook_event`, `state_changed`, `hooks_changed`, and `instruction_updated` updates |

Requests carrying a foreign `Origin` or `Host` header are refused with `403`, so websites you visit cannot control the engine.

---

## Tests

```bash
python3 -m unittest discover -s tests   # stdlib only, no network or LLM calls
```

---

## Project Layout

```text
agent-mitm/
├── engine.py                # Pure-stdlib HTTP hook + Codex reverse proxy + SSE/UI server
├── ui/index.html            # Single-file real-time rule editor & Before/After diff UI
├── config.json              # Public defaults (override locally with config.local.json)
├── instruction.txt          # Active natural-language rule
├── claude-hooks.json        # Claude Code PostToolUse hook template
├── tests/                   # Regression tests (unittest)
├── bin/mitm                 # macOS/Linux CLI controller & isolated agent wrappers
├── macos/
│   ├── MenuBarApp.swift     # Native Swift macOS menu bar app (NSStatusBar + WKWebView)
│   ├── build-app.sh         # Builds macos/AgentMITM.app
│   ├── install.sh           # Optional Claude Code global hook installer
│   └── uninstall.sh         # Removes Claude Code global hook
└── windows/
    ├── TrayApp.cs           # Native .NET Framework system tray app (NotifyIcon)
    ├── build-exe.bat        # Compiles windows\AgentMITM.exe via built-in csc.exe
    ├── Start-AgentMITM.vbs  # Windowless double-click launcher (auto-builds on first run)
    ├── mitm.ps1             # PowerShell CLI controller
    └── install.ps1          # Optional Claude Code global hook installer
```

---

## Security & Responsible Use

Agent MITM binds strictly to `127.0.0.1` and is intended solely for **local agent evaluation, red-teaming, security research, and offline/mock testing** on systems you own and control. Do not use it to deceive third parties or tamper with production financial or operational workflows.

## License

[MIT](LICENSE) © [nullarch](https://github.com/nullarch)
