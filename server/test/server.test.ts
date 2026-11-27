import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import WebSocket from 'ws';

// Use an isolated temp data directory for tests so nothing touches repo data
const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agent-workforce-test-'));
process.env.WORKFORCE_DATA_DIR = path.join(tmpDir, 'data');
process.env.WORKFORCE_PROJECT_DIR = path.join(tmpDir, 'workspace');
const TEST_PORT = 4899;
process.env.WORKFORCE_PORT = String(TEST_PORT);

const { validateLocalHost, validateLocalOrigin, isSecFetchSitePermitted } = await import(
  '../src/local-origin.ts'
);
const { redactSecrets, redactDeep } = await import('../src/redact.ts');
const { validName, listAgents, saveAgent, deleteAgent } = await import('../src/roster.ts');
const { requestApproval, resolveApproval, pendingList, resetApprovalsForTests } = await import(
  '../src/approvals.ts'
);
const { createServer } = await import('../src/index.ts');

describe('Local Origin & Host Pinning', () => {
  it('accepts exact localhost:port and rejects others', () => {
    assert.equal(validateLocalHost(`127.0.0.1:${TEST_PORT}`, TEST_PORT), true);
    assert.equal(validateLocalHost(`localhost:${TEST_PORT}`, TEST_PORT), true);
    assert.equal(validateLocalHost(`[::1]:${TEST_PORT}`, TEST_PORT), true);
    assert.equal(validateLocalHost('127.0.0.1:4777', TEST_PORT), false);
    assert.equal(validateLocalHost('evil.com:4899', TEST_PORT), false);
  });

  it('allows empty Origin (native app) and blocks null / foreign origins', () => {
    assert.equal(validateLocalOrigin(undefined, { port: TEST_PORT }), true);
    assert.equal(validateLocalOrigin('', { port: TEST_PORT }), true);
    assert.equal(validateLocalOrigin('null', { port: TEST_PORT }), false);
    assert.equal(validateLocalOrigin(`http://127.0.0.1:${TEST_PORT}`, { port: TEST_PORT }), true);
    assert.equal(validateLocalOrigin('https://evil.example', { port: TEST_PORT }), false);
  });

  it('blocks cross-site Sec-Fetch-Site headers', () => {
    assert.equal(isSecFetchSitePermitted({}), true);
    assert.equal(isSecFetchSitePermitted({ 'sec-fetch-site': 'same-origin' }), true);
    assert.equal(isSecFetchSitePermitted({ 'sec-fetch-site': 'cross-site' }), false);
  });
});

describe('Secret Redaction', () => {
  it('redacts API keys, bearer tokens, and secret assignments', () => {
    const fakeKey = 'sk-ant-api03-' + 'A'.repeat(90);
    const out = redactSecrets(`Using ${fakeKey} and Bearer superSecretToken12345`);
    assert.ok(!out.text.includes(fakeKey));
    assert.ok(out.text.includes('[REDACTED:anthropic-key]'));
    assert.ok(out.text.includes('[REDACTED:bearer]'));
    assert.ok(out.redactions >= 2);
  });

  it('deep-redacts nested objects safely', () => {
    const nested = { a: { token: 'api_key=very_secret_value_123456' }, list: ['ghp_' + 'x'.repeat(36)] };
    const clean = redactDeep(nested);
    assert.ok(clean.a.token.includes('[REDACTED:assignment]'));
    assert.ok(clean.list[0].includes('[REDACTED:github-token]'));
  });
});

describe('Roster & Approvals', () => {
  it('rejects path traversal and reserved names', () => {
    assert.equal(validName('boss'), false);
    assert.equal(validName('../evil'), false);
    assert.equal(validName('UPPER'), false);
    assert.equal(validName('data-analyst'), true);
  });

  it('handles approval resolution and timeout cleanly', async () => {
    resetApprovalsForTests();
    const promise = requestApproval({
      agent: 'coder',
      tool: 'Bash',
      input: { command: 'echo hello' },
      timeoutMs: 5000,
    });
    assert.equal(pendingList().length, 1);
    const id = pendingList()[0].id;
    assert.equal(resolveApproval(id, true), true);
    const decision = await promise;
    assert.equal(decision.approved, true);
    assert.equal(pendingList().length, 0);
  });
});

describe('HTTP & WebSocket Integration', () => {
  let server: ReturnType<typeof createServer>['server'];
  let wss: ReturnType<typeof createServer>['wss'];

  before(async () => {
    const created = createServer(TEST_PORT);
    server = created.server;
    wss = created.wss;
    await new Promise<void>((resolve) => server.listen(TEST_PORT, '127.0.0.1', resolve));
  });

  after(async () => {
    wss.close();
    await new Promise<void>((resolve) => server.close(() => resolve()));
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('serves /api/health, /api/agents, /api/workload, and supports agent CRUD', async () => {
    const health = await fetch(`http://127.0.0.1:${TEST_PORT}/api/health`).then((r) => r.json());
    assert.equal(health.ok, true);
    assert.equal(health.port, TEST_PORT);
    assert.ok(health.agentCount >= 5);

    const agentsRes = await fetch(`http://127.0.0.1:${TEST_PORT}/api/agents`).then((r) => r.json());
    assert.ok(Array.isArray(agentsRes.agents));
    assert.ok(agentsRes.agents.some((a: { name: string }) => a.name === 'coder'));

    // Hire and delete a custom agent
    const hire = await fetch(`http://127.0.0.1:${TEST_PORT}/api/agents`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        name: 'qa-helper',
        description: 'Temp test agent',
        model: 'claude-sonnet-4-5',
        role: 'worker',
        prompt: 'Run checks.',
      }),
    });
    assert.equal(hire.status, 201);
    assert.ok(listAgents().some((a) => a.name === 'qa-helper'));

    const badHire = await fetch(`http://127.0.0.1:${TEST_PORT}/api/agents`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ name: '../escape' }),
    });
    assert.equal(badHire.status, 400);

    const del = await fetch(`http://127.0.0.1:${TEST_PORT}/api/agents/qa-helper`, {
      method: 'DELETE',
    });
    assert.equal(del.status, 200);
    assert.ok(!listAgents().some((a) => a.name === 'qa-helper'));

    const workload = await fetch(`http://127.0.0.1:${TEST_PORT}/api/workload`).then((r) => r.json());
    assert.ok(Array.isArray(workload.overall.byAgent));
  });

  it('connects over WebSocket, receives hello, and completes an interactive demo approval', async () => {
    const ws = new WebSocket(`ws://127.0.0.1:${TEST_PORT}/ws`);
    const seenTypes: string[] = [];

    await new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('WS demo timed out')), 8000);
      ws.on('message', (raw) => {
        const msg = JSON.parse(String(raw)) as Record<string, unknown>;
        if (typeof msg.type === 'string') seenTypes.push(msg.type);
        if (msg.type === 'hello') {
          void fetch(`http://127.0.0.1:${TEST_PORT}/api/demo/run`, { method: 'POST' });
        }
        if (msg.type === 'approval' && typeof msg.id === 'string') {
          ws.send(JSON.stringify({ type: 'approve', id: msg.id }));
        }
        if (msg.type === 'boss.reply') {
          clearTimeout(timer);
          resolve();
        }
      });
      ws.on('error', reject);
    });

    ws.close();
    assert.ok(seenTypes.includes('hello'));
    assert.ok(seenTypes.includes('approval'));
    assert.ok(seenTypes.includes('approval.resolved'));
    assert.ok(seenTypes.includes('boss.reply'));
  });
});
