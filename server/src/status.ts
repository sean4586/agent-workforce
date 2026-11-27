import { emit } from './events.ts';

export type AgentStatus = 'idle' | 'working' | 'waiting' | 'meeting';

const statuses = new Map<string, AgentStatus>();

export function setStatus(agent: string, status: AgentStatus): void {
  statuses.set(agent, status);
  emit('status', { agent, status });
}

export function getStatus(agent: string): AgentStatus {
  return statuses.get(agent) ?? 'idle';
}

export function allStatuses(): Record<string, AgentStatus> {
  return Object.fromEntries(statuses);
}

export function ensureAgentStatus(agent: string): void {
  if (!statuses.has(agent)) statuses.set(agent, 'idle');
}

export function resetStatusesForTests(): void {
  statuses.clear();
}
