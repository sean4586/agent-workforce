# Agent Workforce — Setup Guide

This guide walks you through running your own private, isolated instance of **Agent Workforce**. Every user runs their own local backend and brings their own AI credentials — nothing is shared or synced to any third-party server.

---

## 1. Prerequisites

- **macOS 14 (Sonoma)** or newer (for the native SwiftUI app)
- **Xcode Command Line Tools** (`xcode-select --install`) to build the app from source (not needed if you were given a pre-built `Agent Workforce.app`)
- **Node.js 20+** (`node -v` to check; install via `brew install node` or https://nodejs.org)

---

## 2. Install the Local Backend

Open Terminal in the `AgentWorkforce` folder and run:

```bash
./scripts/setup.sh
```

Or manually:

```bash
cd server
npm install
cp .env.example .env
```

---

## 3. Configure Your AI Provider (BYOK)

Open `server/.env` and choose **one** of the following options:

### Option A — Anthropic API Key (fastest)
```env
ANTHROPIC_API_KEY=sk-ant-api03-your-key-here
BOSS_MODEL=claude-sonnet-4-5
WORKER_MODEL=claude-sonnet-4-5
```

### Option B — Local Claude Code CLI Login
If you already use Claude Code (`npm i -g @anthropic-ai/claude-code` and `claude login`), leave `ANTHROPIC_API_KEY` commented out in `server/.env`. The backend automatically detects your `claude` binary.

### Option C — Custom Anthropic-Compatible Gateway (Ollama, LiteLLM, OpenRouter, etc.)
```env
ANTHROPIC_BASE_URL=http://localhost:11434
ANTHROPIC_AUTH_TOKEN=your-token-here
BOSS_MODEL=your-model-name
WORKER_MODEL=your-model-name
```

> **Privacy note:** `server/.env`, `server/data/`, and `server/workspace/` are all listed in `.gitignore`. Never share your `.env` file or `server/data/` folder.

---

## 4. Start the Local Server

```bash
cd server
npm start
```

You should see:
```text
[Agent Workforce] Server listening on http://127.0.0.1:4877
```

On first start, the server creates `server/data/agents/` and populates 5 starter agents (`coder`, `researcher`, `reviewer`, `tester`, `writer`) plus `boss.md`.

---

## 5. Launch the macOS App

Build and package the `.app` bundle:

```bash
./scripts/package-app.sh
open "dist/Agent Workforce.app"
```

(Alternatively, run directly with SwiftPM: `cd app && swift run`)

If macOS shows an unsigned-developer warning on a shared `.app`, right-click `Agent Workforce.app` → **Open**, or allow it in **System Settings → Privacy & Security**.

---

## 6. Test Everything Safely (Interactive Demo)

1. Open the **Setup Guide** tab inside the app and confirm **Local Backend** is green.
2. Click **Run Interactive Demo**.
3. The app switches to the **Agents** tab, shows two simulated workers on duty, and pops up a real **Approval Card** for a demo shell command.
4. Click **Approve** or **Deny** (or test **Approve Modes**) — zero API tokens are spent and no shell command is actually executed during the demo.

---

## 7. Approval Modes & Safety

- **Read-only tools** (`Read`, `Glob`, `Grep`, `TodoWrite`, `NotebookRead`) run automatically.
- **Mutating / shell tools** (`Bash`, `Edit`, `Write`, `WebFetch`, `WebSearch`) pause and wait for your explicit **Approve** or **Deny** click (with a 120-second fail-closed timeout).
- **Approve Modes Panel** (in the Agents tab):
  - **OFF** (default on every launch): Every non-read-only tool asks you.
  - **Safe Allowlist (`⌃⌥⌘A`)**: Auto-approves strictly read-only shell commands (`ls`, `git status`, `grep`, etc.) and blocks anything touching `.env`, `.ssh`, `sudo`, or secret words.
  - **Approve-All (`⌃⌥⌘L`)**: Approves all tool calls for the timer duration (never saved across restarts; high-risk commands are flagged `⚠️` in the log).
  - **Stop (`⌃⌥⌘S`)** / **Emergency Stop + Lock (`⌃⌥⌘Esc`)**: Immediately halts auto-approval and locks it until you click Unlock.
- Approval decisions are logged locally to `~/Library/Logs/AgentWorkforceApprover.log`.

---

## 8. Customising Agents & Workspace

- **Hire Agent**: Click **Hire Agent** in the top-right of the Agents tab to create a new specialist agent.
- **Edit Agents**: Agents are plain Markdown files with YAML frontmatter in `server/data/agents/`. Editing them reloads the roster automatically.
- **Change Project Folder**: Open the **Settings** tab inside the app (or set `WORKFORCE_PROJECT_DIR` in `server/.env`) to point agents at your project directory.

---

## 9. Troubleshooting

| Symptom | Fix |
|---|---|
| Top bar says **Offline** | Make sure `cd server && npm start` is running and listening on `127.0.0.1:4877`. |
| Port `4877` already in use | Set `WORKFORCE_PORT=4888` in `server/.env`, restart the server, and update the URL in the app's **Settings** tab to `http://127.0.0.1:4888`. |
| "No AI provider configured" | Add `ANTHROPIC_API_KEY` to `server/.env`, or run `claude login`, then restart the server. |
| Hotkeys `⌃⌥⌘A/S/L/Esc` conflict | Another app is holding those global shortcuts — use the buttons in the Approve Modes panel instead. |
