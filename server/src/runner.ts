import fs from 'node:fs';
import { query, createSdkMcpServer, tool } from '@anthropic-ai/claude-agent-sdk';
import { z } from 'zod';
import {
  DEFAULT_WORKSPACE,
  detectClaudeCli,
  isProviderConfigured,
  loadSettings,
} from './config.ts';
import { emit } from './events.ts';
import { setStatus } from './status.ts';
import { bossPrompt, getAgent, listAgents } from './roster.ts';
import { denyPendingFor, makeCanUseTool, requestApproval } from './approvals.ts';
import { recordTaskEnd, recordTaskStart, recordToolCall } from './workload.ts';
import { redactBeforeTruncate } from './redact.ts';

interface ActiveRun {
  id: string;
  agent: string;
  controller: AbortController;
}

const activeRuns = new Map<string, ActiveRun>();
let runSeq = 0;

function nextId(prefix: string): string {
  return `${prefix}${++runSeq}`;
}

function summarizeTool(name: string, input: Record<string, unknown>): string {
  if (name === 'Bash' && typeof input.command === 'string') {
    return `Bash: ${input.command.slice(0, 120)}`;
  }
  const fp = (input.file_path ?? input.path) as string | undefined;
  if (fp) return `${name}: ${fp}`;
  return `Using ${name}`;
}

function resolveProjectDir(): string {
  const dir = loadSettings().projectDir;
  if (fs.existsSync(dir)) return dir;
  fs.mkdirSync(DEFAULT_WORKSPACE, { recursive: true });
  return DEFAULT_WORKSPACE;
}

/** Run a single worker agent task using Claude Agent SDK in a clean, isolated environment. */
export async function runWorkerTask(
  agentName: string,
  brief: string,
  opts: { jobId?: string } = {},
): Promise<{ ok: boolean; text: string; costUsd?: number }> {
  const agent = getAgent(agentName);
  if (!agent) {
    return { ok: false, text: `Agent "${agentName}" not found in roster.` };
  }

  const provider = isProviderConfigured();
  if (!provider.configured) {
    const msg =
      'No AI provider configured yet. Open the Setup Guide tab to add ANTHROPIC_API_KEY in server/.env or log into the Claude CLI, or run the Interactive Demo.';
    emit('activity', { agent: agentName, line: msg });
    return { ok: false, text: msg };
  }

  const taskId = nextId('t');
  const controller = new AbortController();
  activeRuns.set(taskId, { id: taskId, agent: agentName, controller });

  setStatus(agentName, 'working');
  recordTaskStart(agentName);
  emit('task.start', { taskId, agent: agentName, brief, ...(opts.jobId ? { jobId: opts.jobId } : {}) });
  emit('activity', { agent: agentName, line: `Started: ${brief.slice(0, 140)}` });

  let finalText = '';
  let costUsd: number | undefined;
  let ok = true;

  try {
    const claudePath = detectClaudeCli();
    const stream = query({
      prompt: brief,
      options: {
        model: agent.model,
        cwd: resolveProjectDir(),
        abortController: controller,
        maxTurns: 40,
        permissionMode: 'default',
        settingSources: [], // Isolated: never load host user's personal CLAUDE.md or MCP servers
        systemPrompt: {
          type: 'preset',
          preset: 'claude_code',
          append: `\n\n${agent.prompt}`,
        },
        ...(claudePath ? { pathToClaudeCodeExecutable: claudePath } : {}),
        canUseTool: makeCanUseTool(agentName, { taskId, jobId: opts.jobId }),
      },
    });

    for await (const msg of stream) {
      if (controller.signal.aborted) break;
      const m = msg as Record<string, unknown>;

      if (m.type === 'assistant' && m.message && typeof m.message === 'object') {
        const content = (m.message as { content?: unknown[] }).content;
        if (Array.isArray(content)) {
          for (const block of content) {
            if (!block || typeof block !== 'object') continue;
            const b = block as Record<string, unknown>;
            if (b.type === 'text' && typeof b.text === 'string' && b.text.trim()) {
              const safe = redactBeforeTruncate(b.text.trim(), 2000);
              finalText = safe;
              emit('say', { agent: agentName, taskId, text: safe });
            } else if (b.type === 'tool_use' && typeof b.name === 'string') {
              recordToolCall(agentName);
              const input = (b.input && typeof b.input === 'object' ? b.input : {}) as Record<string, unknown>;
              emit('activity', { agent: agentName, taskId, line: summarizeTool(b.name, input) });
            }
          }
        }
      } else if (m.type === 'result') {
        if (typeof m.total_cost_usd === 'number') costUsd = m.total_cost_usd;
        if (typeof m.result === 'string' && m.result.trim()) {
          finalText = redactBeforeTruncate(m.result.trim(), 16_000);
        }
        if (m.is_error) ok = false;
      }
    }
  } catch (err) {
    ok = false;
    finalText = controller.signal.aborted
      ? 'Stopped by user.'
      : `Error: ${err instanceof Error ? err.message : String(err)}`;
    emit('activity', { agent: agentName, taskId, line: finalText });
  } finally {
    activeRuns.delete(taskId);
    recordTaskEnd(agentName);
    setStatus(agentName, 'idle');
    emit('task.done', { taskId, agent: agentName, ok, summary: finalText, costUsd });
  }

  return { ok, text: finalText || (ok ? 'Done.' : 'Task failed.'), costUsd };
}

/** Create per-session MCP delegation tools so the Boss can orchestrate workers. */
function makeWorkforceTools(jobId: string) {
  return createSdkMcpServer({
    name: 'workforce',
    version: '1.0.0',
    tools: [
      tool(
        'list_agents',
        'List all available specialist agents and their descriptions.',
        {},
        async () => {
          const agents = listAgents().map((a) => ({
            name: a.name,
            role: a.role,
            model: a.model,
            description: a.description,
          }));
          return { content: [{ type: 'text', text: JSON.stringify(agents, null, 2) }] };
        },
      ),
      tool(
        'assign_task',
        'Assign a focused task brief to a specialist worker and wait for their result.',
        {
          agent: z.string().describe('Name of the worker agent (e.g. coder, researcher, reviewer)'),
          brief: z.string().describe('Clear, actionable task instructions'),
        },
        async ({ agent, brief }) => {
          const result = await runWorkerTask(agent, brief, { jobId });
          return {
            content: [
              {
                type: 'text',
                text: `[${agent}] ${result.ok ? 'COMPLETED' : 'FAILED'}:\n${result.text}`,
              },
            ],
          };
        },
      ),
      tool(
        'assign_parallel_tasks',
        'Assign multiple independent tasks to specialist workers in parallel and collect all results.',
        {
          tasks: z
            .array(
              z.object({
                agent: z.string(),
                brief: z.string(),
              }),
            )
            .min(1)
            .max(6),
        },
        async ({ tasks }) => {
          const results = await Promise.all(
            tasks.map(async (t) => {
              const r = await runWorkerTask(t.agent, t.brief, { jobId });
              return `[${t.agent}] ${r.ok ? 'COMPLETED' : 'FAILED'}:\n${r.text}`;
            }),
          );
          return { content: [{ type: 'text', text: results.join('\n\n---\n\n') }] };
        },
      ),
    ],
  });
}

/** Run a Lead Coordinator ("boss") command. */
export async function runBossCommand(commandText: string): Promise<void> {
  const jobId = nextId('job_');
  const settings = loadSettings();

  emit('boss.command', { jobId, text: commandText });

  const provider = isProviderConfigured();
  if (!provider.configured) {
    const msg =
      'No AI provider configured yet. Open the Setup Guide tab to add ANTHROPIC_API_KEY in server/.env (or run `claude login`), or click "Run Interactive Demo" to test the UI without an API key.';
    emit('activity', { agent: 'boss', jobId, line: msg });
    emit('boss.reply', { jobId, ok: false, text: msg, model: settings.bossModel });
    return;
  }

  const controller = new AbortController();
  activeRuns.set(jobId, { id: jobId, agent: 'boss', controller });

  setStatus('boss', 'working');
  recordTaskStart('boss');
  emit('activity', { agent: 'boss', jobId, line: `Planning: ${commandText.slice(0, 140)}` });

  let finalText = '';
  let costUsd: number | undefined;
  let ok = true;

  try {
    const claudePath = detectClaudeCli();
    const rosterSummary = listAgents()
      .map((a) => `- ${a.name} (${a.role}, ${a.model}): ${a.description}`)
      .join('\n');

    const stream = query({
      prompt: commandText,
      options: {
        model: settings.bossModel,
        cwd: resolveProjectDir(),
        abortController: controller,
        maxTurns: 40,
        permissionMode: 'default',
        settingSources: [], // Clean isolation
        mcpServers: { workforce: makeWorkforceTools(jobId) },
        systemPrompt: {
          type: 'preset',
          preset: 'claude_code',
          append: `\n\n${bossPrompt()}\n\nAvailable specialist workers:\n${rosterSummary}`,
        },
        ...(claudePath ? { pathToClaudeCodeExecutable: claudePath } : {}),
        canUseTool: makeCanUseTool('boss', { jobId }),
      },
    });

    for await (const msg of stream) {
      if (controller.signal.aborted) break;
      const m = msg as Record<string, unknown>;

      if (m.type === 'assistant' && m.message && typeof m.message === 'object') {
        const content = (m.message as { content?: unknown[] }).content;
        if (Array.isArray(content)) {
          for (const block of content) {
            if (!block || typeof block !== 'object') continue;
            const b = block as Record<string, unknown>;
            if (b.type === 'text' && typeof b.text === 'string' && b.text.trim()) {
              const safe = redactBeforeTruncate(b.text.trim(), 2000);
              finalText = safe;
              emit('say', { agent: 'boss', jobId, text: safe });
            } else if (b.type === 'tool_use' && typeof b.name === 'string') {
              recordToolCall('boss');
              const input = (b.input && typeof b.input === 'object' ? b.input : {}) as Record<string, unknown>;
              emit('activity', { agent: 'boss', jobId, line: summarizeTool(b.name, input) });
            }
          }
        }
      } else if (m.type === 'result') {
        if (typeof m.total_cost_usd === 'number') costUsd = m.total_cost_usd;
        if (typeof m.result === 'string' && m.result.trim()) {
          finalText = redactBeforeTruncate(m.result.trim(), 16_000);
        }
        if (m.is_error) ok = false;
      }
    }
  } catch (err) {
    ok = false;
    finalText = controller.signal.aborted
      ? 'Stopped by user.'
      : `Error: ${err instanceof Error ? err.message : String(err)}`;
    emit('activity', { agent: 'boss', jobId, line: finalText });
  } finally {
    activeRuns.delete(jobId);
    recordTaskEnd('boss');
    setStatus('boss', 'idle');
    emit('boss.reply', {
      jobId,
      ok,
      text: finalText || (ok ? 'Completed.' : 'Failed.'),
      model: settings.bossModel,
      costUsd,
    });
  }
}

/** Stop either one agent or (when agent === 'boss') the entire workforce. */
export function stopAgent(agent: string): number {
  let stopped = 0;
  for (const run of [...activeRuns.values()]) {
    if (agent === 'boss' || run.agent === agent) {
      run.controller.abort();
      activeRuns.delete(run.id);
      stopped++;
    }
  }
  denyPendingFor({ agent });
  if (agent === 'boss') {
    setStatus('boss', 'idle');
    for (const a of listAgents()) setStatus(a.name, 'idle');
  } else {
    setStatus(agent, 'idle');
  }
  emit('activity', { agent, line: agent === 'boss' ? 'Stopped all running tasks.' : `Stopped ${agent}.` });
  return stopped;
}

const sleep = (ms: number, signal?: AbortSignal) =>
  new Promise<void>((resolve, reject) => {
    if (signal?.aborted) return reject(new Error('aborted'));
    const t = setTimeout(resolve, ms);
    signal?.addEventListener(
      'abort',
      () => {
        clearTimeout(t);
        reject(new Error('aborted'));
      },
      { once: true },
    );
  });

/**
 * Interactive local demo simulation — lets anyone test the live UI, On-Duty strip,
 * Approve/Deny cards, Auto-Approver, and Stop button without spending API tokens.
 */
export async function runDemoSimulation(): Promise<void> {
  const jobId = nextId('demo_');
  const controller = new AbortController();
  activeRuns.set(jobId, { id: jobId, agent: 'boss', controller });

  const workers = listAgents();
  const researcher = workers.find((a) => a.name === 'researcher')?.name ?? workers[0]?.name ?? 'researcher';
  const coder = workers.find((a) => a.name === 'coder')?.name ?? workers[1]?.name ?? 'coder';

  emit('boss.command', { jobId, text: 'Demo: Inspect workspace and run a quick check' });
  setStatus('boss', 'working');
  recordTaskStart('boss');
  emit('activity', { agent: 'boss', jobId, line: `Delegating demo checks to ${researcher} and ${coder}…` });

  try {
    await sleep(600, controller.signal);

    // Researcher runs read-only steps
    setStatus(researcher, 'working');
    recordTaskStart(researcher);
    recordToolCall(researcher);
    emit('activity', { agent: researcher, jobId, line: 'Scanning workspace layout (read-only)…' });

    // Coder starts and asks for a real approval so user can test Approve / Deny / Auto-Approve
    setStatus(coder, 'working');
    recordTaskStart(coder);
    recordToolCall(coder);
    emit('activity', { agent: coder, jobId, line: 'Preparing verification command…' });

    await sleep(700, controller.signal);

    const decision = await requestApproval({
      agent: coder,
      tool: 'Bash',
      input: { command: 'ls -la && echo "Agent Workforce demo check passed"' },
      title: `${coder} wants to run a demo shell check`,
      jobId,
      signal: controller.signal,
      timeoutMs: 60_000,
    });

    if (decision.approved) {
      recordToolCall(coder);
      emit('activity', { agent: coder, jobId, line: 'Approved! Demo check passed cleanly.' });
    } else {
      emit('activity', { agent: coder, jobId, line: `Skipped command (${decision.reason ?? 'denied'}).` });
    }

    await sleep(600, controller.signal);
    emit('activity', { agent: researcher, jobId, line: 'Finished read-only workspace summary.' });
    setStatus(researcher, 'idle');
    recordTaskEnd(researcher);

    setStatus(coder, 'idle');
    recordTaskEnd(coder);

    const summary = decision.approved
      ? '**Interactive Demo Complete** — Command was approved and both demo workers finished cleanly.'
      : '**Interactive Demo Complete** — Command was denied safely; no shell action was executed.';
    emit('boss.reply', { jobId, ok: true, text: summary, model: 'demo-simulator', costUsd: 0 });
  } catch {
    setStatus(researcher, 'idle');
    setStatus(coder, 'idle');
    recordTaskEnd(researcher);
    recordTaskEnd(coder);
    emit('boss.reply', { jobId, ok: false, text: 'Demo stopped by user.', model: 'demo-simulator' });
  } finally {
    activeRuns.delete(jobId);
    recordTaskEnd('boss');
    setStatus('boss', 'idle');
  }
}
