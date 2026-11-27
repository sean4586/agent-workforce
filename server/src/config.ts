import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const SERVER_ROOT = path.resolve(__dirname, '..');
export const STARTER_AGENTS_DIR = path.join(SERVER_ROOT, 'starter-agents');

/** Load key=value pairs from server/.env without overwriting already-set process.env keys. */
export function loadDotEnv(envPath = path.join(SERVER_ROOT, '.env')): void {
  if (!fs.existsSync(envPath)) return;
  const raw = fs.readFileSync(envPath, 'utf8');
  for (const rawLine of raw.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const eq = line.indexOf('=');
    if (eq <= 0) continue;
    const key = line.slice(0, eq).trim();
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) continue;
    if (process.env[key] !== undefined) continue;
    let value = line.slice(eq + 1).trim();
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1);
    }
    process.env[key] = value;
  }
}

loadDotEnv();

export const PORT = Number(process.env.WORKFORCE_PORT ?? process.env.PORT ?? 4877);
export const DATA_DIR = path.resolve(
  process.env.WORKFORCE_DATA_DIR ?? path.join(SERVER_ROOT, 'data'),
);
export const AGENTS_DIR = path.join(DATA_DIR, 'agents');
export const BOSS_STYLE = path.join(DATA_DIR, 'boss.md');
export const DEFAULT_WORKSPACE = path.resolve(
  process.env.WORKFORCE_PROJECT_DIR ?? path.join(SERVER_ROOT, 'workspace'),
);
export const CONFIG_FILE = path.join(DATA_DIR, 'config.json');

export const DEFAULT_BOSS_MODEL = process.env.BOSS_MODEL || 'claude-sonnet-4-5';
export const DEFAULT_WORKER_MODEL = process.env.WORKER_MODEL || 'claude-sonnet-4-5';
export const MAX_CONCURRENT_BOSSES = Math.max(
  1,
  Number(process.env.WORKFORCE_MAX_BOSSES ?? 3) || 3,
);
export const MAX_TASKS_PER_AGENT = Math.max(
  1,
  Number(process.env.WORKFORCE_MAX_TASKS_PER_AGENT ?? 3) || 3,
);

export interface Settings {
  projectDir: string;
  bossModel: string;
}

/** Ensure runtime directories exist and seed clean starter agents on first launch. */
export function ensureBootstrap(): void {
  fs.mkdirSync(DATA_DIR, { recursive: true });
  fs.mkdirSync(AGENTS_DIR, { recursive: true });
  fs.mkdirSync(DEFAULT_WORKSPACE, { recursive: true });

  if (!fs.existsSync(BOSS_STYLE)) {
    const starterBoss = path.join(STARTER_AGENTS_DIR, 'boss.md');
    if (fs.existsSync(starterBoss)) {
      fs.copyFileSync(starterBoss, BOSS_STYLE);
    }
  }

  const existingAgents = fs.readdirSync(AGENTS_DIR).filter((f) => f.endsWith('.md'));
  if (existingAgents.length === 0 && fs.existsSync(STARTER_AGENTS_DIR)) {
    for (const file of fs.readdirSync(STARTER_AGENTS_DIR)) {
      if (!file.endsWith('.md') || file === 'boss.md') continue;
      fs.copyFileSync(path.join(STARTER_AGENTS_DIR, file), path.join(AGENTS_DIR, file));
    }
  }

  if (!fs.existsSync(CONFIG_FILE)) {
    saveSettings({ projectDir: DEFAULT_WORKSPACE, bossModel: DEFAULT_BOSS_MODEL });
  }
}

export function loadSettings(): Settings {
  try {
    const parsed = JSON.parse(fs.readFileSync(CONFIG_FILE, 'utf8')) as Partial<Settings>;
    const projectDir =
      typeof parsed.projectDir === 'string' && parsed.projectDir.trim()
        ? path.resolve(parsed.projectDir)
        : DEFAULT_WORKSPACE;
    const bossModel =
      typeof parsed.bossModel === 'string' && parsed.bossModel.trim()
        ? parsed.bossModel.trim()
        : DEFAULT_BOSS_MODEL;
    return { projectDir, bossModel };
  } catch {
    return { projectDir: DEFAULT_WORKSPACE, bossModel: DEFAULT_BOSS_MODEL };
  }
}

export function saveSettings(patch: Partial<Settings>): Settings {
  const current = loadSettings();
  const next: Settings = {
    projectDir:
      typeof patch.projectDir === 'string' && patch.projectDir.trim()
        ? path.resolve(patch.projectDir.trim())
        : current.projectDir,
    bossModel:
      typeof patch.bossModel === 'string' && patch.bossModel.trim()
        ? patch.bossModel.trim()
        : current.bossModel,
  };
  fs.mkdirSync(DATA_DIR, { recursive: true });
  const tmp = `${CONFIG_FILE}.tmp.${process.pid}`;
  fs.writeFileSync(tmp, JSON.stringify(next, null, 2) + '\n', { mode: 0o600 });
  fs.renameSync(tmp, CONFIG_FILE);
  return next;
}

/** Detect whether the Claude Code CLI binary is available on PATH (or CLAUDE_CODE_PATH). */
export function detectClaudeCli(): string | null {
  if (process.env.CLAUDE_CODE_PATH && fs.existsSync(process.env.CLAUDE_CODE_PATH)) {
    return process.env.CLAUDE_CODE_PATH;
  }
  try {
    const out = execFileSync('which', ['claude'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    return out || null;
  } catch {
    return null;
  }
}

export function isProviderConfigured(): { configured: boolean; mode: 'api-key' | 'custom-gateway' | 'claude-cli' | 'none' } {
  if (process.env.ANTHROPIC_BASE_URL && (process.env.ANTHROPIC_AUTH_TOKEN || process.env.ANTHROPIC_API_KEY)) {
    return { configured: true, mode: 'custom-gateway' };
  }
  if (process.env.ANTHROPIC_API_KEY) {
    return { configured: true, mode: 'api-key' };
  }
  if (detectClaudeCli()) {
    return { configured: true, mode: 'claude-cli' };
  }
  return { configured: false, mode: 'none' };
}
