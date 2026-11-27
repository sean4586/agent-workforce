import http from 'node:http';
import express from 'express';
import { WebSocketServer, type WebSocket } from 'ws';
import {
  DEFAULT_BOSS_MODEL,
  DEFAULT_WORKER_MODEL,
  PORT,
  detectClaudeCli,
  ensureBootstrap,
  isProviderConfigured,
  loadSettings,
  saveSettings,
} from './config.ts';
import {
  isSecFetchSitePermitted,
  validateLocalHost,
  validateLocalOrigin,
} from './local-origin.ts';
import { addClient } from './events.ts';
import { allStatuses } from './status.ts';
import { deleteAgent, listAgents, saveAgent, validName, watchRoster } from './roster.ts';
import { pendingList, resolveApproval } from './approvals.ts';
import { getWorkloadSnapshot } from './workload.ts';
import { runBossCommand, runDemoSimulation, runWorkerTask, stopAgent } from './runner.ts';

const VERSION = '1.0.0';
const startedAt = Date.now();

export function createServer(port: number = PORT) {
  ensureBootstrap();
  listAgents();

  const app = express();
  app.use(express.json({ limit: '512kb' }));

  // Localhost Host/Origin/Sec-Fetch-Site security gate
  app.use((req, res, next) => {
    if (!validateLocalHost(req.headers.host, port)) {
      res.status(403).json({ error: 'Forbidden host header' });
      return;
    }
    if (!validateLocalOrigin(req.headers.origin, { port })) {
      res.status(403).json({ error: 'Forbidden origin' });
      return;
    }
    if (!isSecFetchSitePermitted(req.headers)) {
      res.status(403).json({ error: 'Cross-site requests are blocked' });
      return;
    }
    next();
  });

  app.get('/api/health', (_req, res) => {
    const settings = loadSettings();
    const provider = isProviderConfigured();
    res.json({
      ok: true,
      version: VERSION,
      port,
      projectDir: settings.projectDir,
      bossModel: settings.bossModel,
      providerConfigured: provider.configured,
      providerMode: provider.mode,
      claudeCliDetected: detectClaudeCli() !== null,
      agentCount: listAgents().length,
      uptimeSec: Math.floor((Date.now() - startedAt) / 1000),
    });
  });

  app.get('/api/agents', (_req, res) => {
    const settings = loadSettings();
    const statuses = allStatuses();
    const agents = listAgents().map((a) => ({
      ...a,
      status: statuses[a.name] ?? 'idle',
    }));
    res.json({ agents, bossModel: settings.bossModel });
  });

  app.post('/api/agents', (req, res) => {
    try {
      const body = req.body as Record<string, unknown>;
      const name = typeof body.name === 'string' ? body.name.trim().toLowerCase() : '';
      if (!validName(name)) {
        res.status(400).json({ error: 'Agent name must be 2–41 lowercase letters, digits, or dashes.' });
        return;
      }
      const saved = saveAgent({
        name,
        description: typeof body.description === 'string' ? body.description : 'Autonomous worker',
        model: typeof body.model === 'string' && body.model.trim() ? body.model.trim() : DEFAULT_WORKER_MODEL,
        color: typeof body.color === 'string' && body.color.trim() ? body.color.trim() : '#4cc9f0',
        prompt: typeof body.prompt === 'string' ? body.prompt : '',
        role: body.role === 'validator' ? 'validator' : 'worker',
      });
      res.status(201).json({ ok: true, agent: saved });
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : 'Failed to save agent' });
    }
  });

  app.delete('/api/agents/:name', (req, res) => {
    try {
      const name = req.params.name;
      if (!validName(name)) {
        res.status(400).json({ error: 'Invalid agent name' });
        return;
      }
      deleteAgent(name);
      res.json({ ok: true });
    } catch (err) {
      res.status(400).json({ error: err instanceof Error ? err.message : 'Failed to delete agent' });
    }
  });

  app.get('/api/workload', (_req, res) => {
    res.json(getWorkloadSnapshot());
  });

  app.get('/api/settings', (_req, res) => {
    res.json(loadSettings());
  });

  app.post('/api/settings', (req, res) => {
    const body = req.body as Record<string, unknown>;
    const updated = saveSettings({
      projectDir: typeof body.projectDir === 'string' ? body.projectDir : undefined,
      bossModel: typeof body.bossModel === 'string' ? body.bossModel : DEFAULT_BOSS_MODEL,
    });
    res.json({ ok: true, settings: updated });
  });

  app.post('/api/demo/run', (_req, res) => {
    void runDemoSimulation();
    res.json({ ok: true });
  });

  const server = http.createServer(app);
  const wss = new WebSocketServer({ noServer: true, maxPayload: 2 * 1024 * 1024 });

  server.on('upgrade', (req, socket, head) => {
    if (req.url !== '/ws') {
      socket.destroy();
      return;
    }
    if (
      !validateLocalHost(req.headers.host, port) ||
      !validateLocalOrigin(req.headers.origin, { port }) ||
      !isSecFetchSitePermitted(req.headers)
    ) {
      socket.write('HTTP/1.1 403 Forbidden\r\n\r\n');
      socket.destroy();
      return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => {
      wss.emit('connection', ws, req);
    });
  });

  wss.on('connection', (ws: WebSocket) => {
    // 1. Replay backlog first
    addClient(ws);

    // 2. Send authoritative hello snapshot after backlog
    const settings = loadSettings();
    ws.send(
      JSON.stringify({
        type: 'hello',
        ts: Date.now(),
        statuses: allStatuses(),
        pending: pendingList(),
        bossModel: settings.bossModel,
      }),
    );

    ws.on('message', (raw) => {
      try {
        const msg = JSON.parse(String(raw)) as Record<string, unknown>;
        switch (msg.type) {
          case 'command':
            if (typeof msg.text === 'string' && msg.text.trim()) {
              void runBossCommand(msg.text.trim());
            }
            break;
          case 'assign':
            if (
              typeof msg.agent === 'string' &&
              typeof msg.brief === 'string' &&
              msg.brief.trim()
            ) {
              void runWorkerTask(msg.agent.trim(), msg.brief.trim());
            }
            break;
          case 'approve':
            if (typeof msg.id === 'string') {
              resolveApproval(msg.id, true);
            }
            break;
          case 'deny':
            if (typeof msg.id === 'string') {
              resolveApproval(msg.id, false, 'Denied by user.');
            }
            break;
          case 'stop':
            if (typeof msg.agent === 'string' && msg.agent.trim()) {
              stopAgent(msg.agent.trim());
            } else {
              stopAgent('boss');
            }
            break;
          default:
            break;
        }
      } catch {
        // Ignore malformed client frames
      }
    });
  });

  return { app, server, wss };
}

// Start when executed directly
const isMain = process.argv[1] && import.meta.url.endsWith(process.argv[1].replace(/\\/g, '/'));
if (isMain) {
  const { server } = createServer(PORT);
  watchRoster();
  server.listen(PORT, '127.0.0.1', () => {
    const provider = isProviderConfigured();
    console.log(`[Agent Workforce] Server listening on http://127.0.0.1:${PORT}`);
    console.log(`[Agent Workforce] Provider status: ${provider.configured ? provider.mode : 'not configured (demo mode ready)'}`);
  });
}
