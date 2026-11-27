import fs from 'node:fs';
import path from 'node:path';
import YAML from 'yaml';
import { AGENTS_DIR, BOSS_STYLE, DEFAULT_WORKER_MODEL, loadSettings } from './config.ts';
import { emit } from './events.ts';
import { ensureAgentStatus } from './status.ts';

export type AgentRole = 'worker' | 'validator';

export interface Agent {
  name: string;
  description: string;
  model: string;
  color: string;
  prompt: string;
  role: AgentRole;
}

const PALETTE = [
  '#4cc9f0',
  '#f72585',
  '#b5e48c',
  '#ffd166',
  '#c77dff',
  '#ff9f1c',
  '#2ec4b6',
  '#e76f51',
];

const NAME_RE = /^[a-z][a-z0-9-]{1,40}$/;

export function validName(name: string): boolean {
  return NAME_RE.test(name) && name !== 'boss';
}

function parseAgentFile(file: string, index: number): Agent | null {
  try {
    const raw = fs.readFileSync(file, 'utf8');
    const match = raw.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n?([\s\S]*)$/);
    if (!match) return null;
    const fm = (YAML.parse(match[1]) ?? {}) as Record<string, unknown>;
    const name = typeof fm.name === 'string' ? fm.name.trim() : '';
    if (!name || !NAME_RE.test(name)) return null;
    return {
      name,
      description: String(fm.description ?? ''),
      model: String(fm.model ?? DEFAULT_WORKER_MODEL),
      color: String(fm.color ?? PALETTE[index % PALETTE.length]),
      prompt: match[2].trim(),
      role: fm.role === 'validator' ? 'validator' : 'worker',
    };
  } catch {
    return null;
  }
}

export function listAgents(): Agent[] {
  if (!fs.existsSync(AGENTS_DIR)) return [];
  const files = fs
    .readdirSync(AGENTS_DIR)
    .filter((f) => f.endsWith('.md'))
    .sort();
  const agents = files
    .map((f, i) => parseAgentFile(path.join(AGENTS_DIR, f), i))
    .filter((a): a is Agent => a !== null);
  ensureAgentStatus('boss');
  for (const a of agents) ensureAgentStatus(a.name);
  return agents;
}

export function getAgent(name: string): Agent | undefined {
  return listAgents().find((a) => a.name === name);
}

export function saveAgent(agent: Agent): Agent {
  if (!validName(agent.name)) {
    throw new Error('Agent name must be 2–41 lowercase letters, digits, or dashes (and not "boss").');
  }
  const normalized: Agent = {
    name: agent.name,
    description: (agent.description || 'Autonomous worker').trim(),
    model: (agent.model || DEFAULT_WORKER_MODEL).trim(),
    color: (agent.color || PALETTE[0]).trim(),
    prompt: (agent.prompt || `You are ${agent.name}. Complete assigned tasks carefully.`).trim(),
    role: agent.role === 'validator' ? 'validator' : 'worker',
  };
  const fm = YAML.stringify({
    name: normalized.name,
    description: normalized.description,
    model: normalized.model,
    color: normalized.color,
    role: normalized.role,
  }).trim();

  fs.mkdirSync(AGENTS_DIR, { recursive: true });
  const target = path.join(AGENTS_DIR, `${normalized.name}.md`);
  fs.writeFileSync(target, `---\n${fm}\n---\n${normalized.prompt}\n`, 'utf8');
  ensureAgentStatus(normalized.name);
  publishRoster();
  return normalized;
}

export function deleteAgent(name: string): void {
  if (!validName(name)) {
    throw new Error('Invalid agent name.');
  }
  const target = path.join(AGENTS_DIR, `${name}.md`);
  fs.rmSync(target, { force: true });
  publishRoster();
}

export function bossPrompt(): string {
  try {
    return fs
      .readFileSync(BOSS_STYLE, 'utf8')
      .replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '')
      .trim();
  } catch {
    return 'You are the Lead Coordinator. Break down tasks, delegate to workers, and verify results.';
  }
}

export function publishRoster(): void {
  const settings = loadSettings();
  emit('roster', { agents: listAgents(), bossModel: settings.bossModel });
}

let watchTimer: NodeJS.Timeout | undefined;
export function watchRoster(): fs.FSWatcher | null {
  if (!fs.existsSync(AGENTS_DIR)) return null;
  return fs.watch(AGENTS_DIR, () => {
    clearTimeout(watchTimer);
    watchTimer = setTimeout(publishRoster, 200);
  });
}
