import { listAgents } from './roster.ts';
import { getStatus } from './status.ts';
import { loadSettings } from './config.ts';

interface AgentCounter {
  toolCalls: number;
  packagesInProgress: number;
  activeMs: number;
  lastActiveStart?: number;
}

const counters = new Map<string, AgentCounter>();
const bootTime = Date.now();

function ensure(agent: string): AgentCounter {
  let c = counters.get(agent);
  if (!c) {
    c = { toolCalls: 0, packagesInProgress: 0, activeMs: 0 };
    counters.set(agent, c);
  }
  return c;
}

export function recordToolCall(agent: string): void {
  ensure(agent).toolCalls += 1;
}

export function recordTaskStart(agent: string): void {
  const c = ensure(agent);
  c.packagesInProgress += 1;
  if (c.lastActiveStart === undefined) c.lastActiveStart = Date.now();
}

export function recordTaskEnd(agent: string): void {
  const c = ensure(agent);
  c.packagesInProgress = Math.max(0, c.packagesInProgress - 1);
  if (c.packagesInProgress === 0 && c.lastActiveStart !== undefined) {
    c.activeMs += Date.now() - c.lastActiveStart;
    c.lastActiveStart = undefined;
  }
}

export function getWorkloadSnapshot() {
  const now = Date.now();
  const elapsed = Math.max(1, now - bootTime);
  const settings = loadSettings();
  const names = new Map<string, string>();
  names.set('boss', settings.bossModel);
  for (const a of listAgents()) names.set(a.name, a.model);

  const byAgent = [...names.entries()].map(([agent, model]) => {
    const c = ensure(agent);
    const liveMs = c.lastActiveStart !== undefined ? now - c.lastActiveStart : 0;
    const utilisationPct = Math.min(100, Math.round(((c.activeMs + liveMs) / elapsed) * 1000) / 10);
    return {
      agent,
      model,
      status: getStatus(agent),
      packagesInProgress: c.packagesInProgress,
      utilisationPct,
      tools: { total: c.toolCalls },
    };
  });

  return {
    overall: {
      byAgent,
      totalToolCalls: byAgent.reduce((sum, a) => sum + a.tools.total, 0),
    },
  };
}
