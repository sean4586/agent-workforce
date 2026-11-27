# Agent Workforce

A standalone, shareable macOS desktop app + clean local Node.js backend for commanding, monitoring, and approving a team of AI agents.

## What's Inside

- **`app/` — Native macOS SwiftUI App** (macOS 14+, zero external Swift dependencies)
  - **Agents Tab**: Live On-Duty strip, Approve Modes panel (Safe Allowlist / Approve-All / Emergency Stop + Lock), filterable grouped Roster grid, live Activity Feed, Assign Work & Hire Agent sheets.
  - **Setup Guide Tab**: Built-in interactive setup guide with live backend/provider health checks, copyable terminal commands, and a 1-click **Run Interactive Demo** button.
  - **Settings Tab**: Backend URL/port, workspace folder, coordinator model, accent theme, and reduced-motion toggle.
- **`server/` — Clean, Zero-Secret Local Backend** (Node.js 20+ / TypeScript)
  - Binds strictly to `127.0.0.1:4877` with Host/Origin/Sec-Fetch-Site protection.
  - Ships with 5 generic starter agents (`coder`, `researcher`, `reviewer`, `tester`, `writer`) + Lead Coordinator (`boss`).
  - Runs each user's own AI provider credentials via `server/.env` (or local `claude login`) in an isolated workspace (`settingSources: []`) so nothing mixes between users.
  - Built-in secret redaction on all logs, WebSocket events, and approval previews.

## Quick Start (2 Minutes)

```bash
# 1. Run one-command setup
./scripts/setup.sh

# 2. (Optional) Add your own API key in server/.env (or use `claude login`)
open -e server/.env

# 3. Start your isolated local backend (port 4877)
cd server && npm start

# 4. In a second terminal, package and launch the macOS app
./scripts/package-app.sh
open "dist/Agent Workforce.app"
```

Once the app opens, switch to the **Setup Guide** tab and click **Run Interactive Demo** to test live agent activity and interactive approval cards immediately (no API key required for the demo).

See [SETUP_GUIDE.md](./SETUP_GUIDE.md) for full instructions, provider options (Anthropic API, Claude Code CLI, Ollama/LiteLLM/OpenRouter), approval safety modes, and troubleshooting.
