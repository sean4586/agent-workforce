#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_DIR="$ROOT_DIR/server"

echo "=== Agent Workforce — Local Setup ==="

# 1. Check Node.js
if ! command -v node >/dev/null 2>&1; then
  echo "Error: Node.js 20+ is required. Install from https://nodejs.org or via Homebrew: brew install node"
  exit 1
fi

NODE_MAJOR="$(node -p "process.versions.node.split('.')[0]")"
if [ "$NODE_MAJOR" -lt 20 ]; then
  echo "Error: Node.js 20+ is required (found $(node -v))."
  exit 1
fi
echo "✓ Node.js $(node -v)"

# 2. Prepare server/.env
if [ ! -f "$SERVER_DIR/.env" ]; then
  cp "$SERVER_DIR/.env.example" "$SERVER_DIR/.env"
  echo "✓ Created server/.env from .env.example (edit it to add your own API key or custom gateway)."
else
  echo "✓ server/.env already exists (left untouched)."
fi

# 3. Install backend dependencies
echo "Installing backend dependencies..."
(cd "$SERVER_DIR" && npm install)

# 4. Typecheck backend
echo "Verifying backend..."
(cd "$SERVER_DIR" && npm run check)

echo ""
echo "Setup complete! Next steps:"
echo "  1. (Optional) Add ANTHROPIC_API_KEY in: $SERVER_DIR/.env"
echo "     Or run 'claude login' to use your local Claude Code CLI session."
echo "  2. Start your isolated local backend:"
echo "       cd \"$SERVER_DIR\" && npm start"
echo "  3. Launch the macOS app:"
echo "       ./scripts/package-app.sh && open \"dist/Agent Workforce.app\""
echo "     (Or run in dev mode: cd app && swift run)"
