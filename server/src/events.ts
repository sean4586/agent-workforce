import fs from 'node:fs';
import path from 'node:path';
import type { WebSocket } from 'ws';
import { DATA_DIR } from './config.ts';
import { redactDeep } from './redact.ts';

export type WorkforceEvent = { type: string; ts: number; [k: string]: unknown };

const clients = new Set<WebSocket>();
const backlog: WorkforceEvent[] = [];
const MAX_BACKLOG = 300;

function logPath(): string {
  return path.join(DATA_DIR, 'events.jsonl');
}

export function addClient(ws: WebSocket): void {
  clients.add(ws);
  ws.on('close', () => clients.delete(ws));
  for (const e of backlog) {
    if (ws.readyState === ws.OPEN) ws.send(JSON.stringify(e));
  }
}

export function emit(type: string, data: Record<string, unknown> = {}): WorkforceEvent {
  const safeData = redactDeep(data) as Record<string, unknown>;
  const event: WorkforceEvent = { type, ts: Date.now(), ...safeData };
  backlog.push(event);
  if (backlog.length > MAX_BACKLOG) backlog.shift();
  const msg = JSON.stringify(event);
  for (const c of clients) {
    if (c.readyState === c.OPEN) c.send(msg);
  }
  fs.mkdirSync(DATA_DIR, { recursive: true });
  fs.appendFile(logPath(), msg + '\n', () => {});
  return event;
}

export function getBacklog(): WorkforceEvent[] {
  return [...backlog];
}

export function resetBacklogForTests(): void {
  backlog.length = 0;
}
