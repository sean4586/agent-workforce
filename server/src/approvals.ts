import fs from 'node:fs';
import path from 'node:path';
import type { CanUseTool } from '@anthropic-ai/claude-agent-sdk';
import { DATA_DIR } from './config.ts';
import { emit } from './events.ts';
import { setStatus } from './status.ts';
import { redactDeep, redactSecrets } from './redact.ts';

const READ_ONLY_TOOLS = new Set([
  'Read',
  'Glob',
  'Grep',
  'TodoWrite',
  'NotebookRead',
]);

const WORKFORCE_TOOL_PREFIX = 'mcp__workforce__';
const APPROVAL_TIMEOUT_MS = 120_000;

export interface PendingApproval {
  id: string;
  agent: string;
  tool: string;
  input: Record<string, unknown>;
  title: string;
  taskId?: string;
  jobId?: string;
  resolve: (approved: boolean, reason?: string) => void;
  timer: NodeJS.Timeout;
}

const pending = new Map<string, PendingApproval>();
let seq = 0;

function auditLogPath(): string {
  return path.join(DATA_DIR, 'approval-audit.jsonl');
}

function logAudit(
  agent: string,
  tool: string,
  input: unknown,
  outcome: 'auto-read-only' | 'auto-workforce' | 'approved' | 'denied' | 'timeout',
): void {
  try {
    fs.mkdirSync(DATA_DIR, { recursive: true });
    const sanitized = redactSecrets(JSON.stringify(redactDeep(input))).text.slice(0, 2000);
    const entry = { ts: Date.now(), agent, tool, input: sanitized, outcome };
    fs.appendFileSync(auditLogPath(), JSON.stringify(entry) + '\n', 'utf8');
  } catch {
    // Non-fatal audit write failure
  }
}

export function pendingList(): Array<{
  id: string;
  agent: string;
  tool: string;
  input: Record<string, unknown>;
  title: string;
}> {
  return [...pending.values()].map(({ id, agent, tool, input, title }) => ({
    id,
    agent,
    tool,
    input,
    title,
  }));
}

export function requestApproval(opts: {
  agent: string;
  tool: string;
  input: Record<string, unknown>;
  title?: string;
  taskId?: string;
  jobId?: string;
  signal?: AbortSignal;
  timeoutMs?: number;
}): Promise<{ approved: boolean; reason?: string }> {
  const { agent, tool, taskId, jobId, signal } = opts;
  const safeInput = redactDeep(opts.input);
  const title = opts.title || `${agent} wants to use ${tool}`;

  if (signal?.aborted) {
    return Promise.resolve({ approved: false, reason: 'Aborted before approval.' });
  }

  return new Promise((resolve) => {
    const id = `ap${++seq}`;
    const timeoutMs = opts.timeoutMs ?? APPROVAL_TIMEOUT_MS;

    const finish = (approved: boolean, reason?: string, outcome?: 'approved' | 'denied' | 'timeout') => {
      const entry = pending.get(id);
      if (!entry) return;
      clearTimeout(entry.timer);
      pending.delete(id);
      if (signal) signal.removeEventListener('abort', onAbort);
      logAudit(agent, tool, safeInput, outcome ?? (approved ? 'approved' : 'denied'));
      emit('approval.resolved', { id, agent, tool, approved, reason });
      setStatus(agent, approved ? 'working' : 'idle');
      resolve({ approved, reason });
    };

    const onAbort = () => finish(false, 'Stopped by user.', 'denied');
    if (signal) signal.addEventListener('abort', onAbort, { once: true });

    const timer = setTimeout(() => {
      finish(false, `Timed out after ${Math.round(timeoutMs / 1000)}s.`, 'timeout');
    }, timeoutMs);

    pending.set(id, {
      id,
      agent,
      tool,
      input: safeInput,
      title,
      taskId,
      jobId,
      resolve: (approved, reason) => finish(approved, reason),
      timer,
    });

    setStatus(agent, 'waiting');
    emit('approval', {
      id,
      agent,
      tool,
      input: safeInput,
      title,
      ...(taskId ? { taskId } : {}),
      ...(jobId ? { jobId } : {}),
    });
  });
}

export function resolveApproval(id: string, approved: boolean, reason?: string): boolean {
  const entry = pending.get(id);
  if (!entry) return false;
  entry.resolve(approved, reason);
  return true;
}

export function denyPendingFor(filter: { agent?: string; taskId?: string; jobId?: string }): number {
  let count = 0;
  for (const entry of [...pending.values()]) {
    const matchesAgent = !filter.agent || filter.agent === 'boss' || entry.agent === filter.agent;
    const matchesTask = !filter.taskId || entry.taskId === filter.taskId;
    const matchesJob = !filter.jobId || entry.jobId === filter.jobId;
    if (matchesAgent && matchesTask && matchesJob) {
      entry.resolve(false, 'Stopped by user.');
      count++;
    }
  }
  return count;
}

export function makeCanUseTool(
  agent: string,
  ctx: { taskId?: string; jobId?: string } = {},
): CanUseTool {
  return async (tool, input, opts) => {
    if (READ_ONLY_TOOLS.has(tool)) {
      logAudit(agent, tool, input, 'auto-read-only');
      return { behavior: 'allow', updatedInput: input };
    }
    if (tool.startsWith(WORKFORCE_TOOL_PREFIX)) {
      logAudit(agent, tool, input, 'auto-workforce');
      return { behavior: 'allow', updatedInput: input };
    }

    const inputRecord = (input && typeof input === 'object' ? input : {}) as Record<string, unknown>;
    const decision = await requestApproval({
      agent,
      tool,
      input: inputRecord,
      taskId: ctx.taskId,
      jobId: ctx.jobId,
      signal: opts.signal,
    });

    if (decision.approved) {
      return { behavior: 'allow', updatedInput: input };
    }
    return {
      behavior: 'deny',
      message: decision.reason || 'Denied by user.',
    };
  };
}

export function resetApprovalsForTests(): void {
  for (const entry of pending.values()) clearTimeout(entry.timer);
  pending.clear();
  seq = 0;
}
