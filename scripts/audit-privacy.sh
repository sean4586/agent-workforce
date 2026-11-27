#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "=== Privacy & Secret Leak Audit ==="

# Patterns that must NEVER appear in shareable source/docs/configs
FORBIDDEN_REGEX='umaurygwenzi|sean4586|team-memory|omniroute|Claude-Smart|ClaudeSmart|NerveApprover|tailscale|tailefedbb|steamdeck|192\.168\.|sk-ant-api03-[A-Za-z0-9_-]{20,}|ghp_[A-Za-z0-9]{20,}|AKIA[A-Z0-9]{16}|approval-macro|31772|31773'

# Exclude build artifacts, node_modules, runtime data, and this audit script itself
HITS="$(rg -n -i \
  --glob '!**/node_modules/**' \
  --glob '!**/.build/**' \
  --glob '!dist/**' \
  --glob '!server/data/**' \
  --glob '!server/workspace/**' \
  --glob '!scripts/audit-privacy.sh' \
  --glob '!**/AgentWorkforceTests.swift' \
  --glob '!**/server.test.ts' \
  "$FORBIDDEN_REGEX" "$ROOT_DIR" || true)"

if [ -n "$HITS" ]; then
  echo "FAIL: Forbidden personal/secret references detected:"
  echo "$HITS"
  exit 1
fi

# Check that no .env file with secrets is present
if [ -f "$ROOT_DIR/server/.env" ] || [ -f "$ROOT_DIR/.env" ]; then
  echo "WARNING: A local .env file exists. Make sure it is NOT included when zipping/sharing!"
fi

echo "✓ Zero personal paths, usernames, private services, or secrets found in shareable files."
