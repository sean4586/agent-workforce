/**
 * Defence-in-depth secret masking for server logs, WebSocket events, and approval payloads.
 */

export interface Redacted {
  text: string;
  redactions: number;
}

const RULES: { kind: string; re: RegExp }[] = [
  { kind: 'private-key', re: /-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)/g },
  { kind: 'anthropic-key', re: /\bsk-ant-api03-[A-Za-z0-9_-]{80,}\b/g },
  { kind: 'openai-key', re: /\bsk-[A-Za-z0-9]{48,}\b/g },
  { kind: 'xai-key', re: /\bxai-[A-Za-z0-9]{40,}\b/g },
  { kind: 'github-token', re: /\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}\b/g },
  { kind: 'aws-key', re: /\b(AKIA|ABIA|ACCA|ASIA)[A-Z0-9]{16}\b/g },
  { kind: 'google-key', re: /\bAIza[0-9A-Za-z-_]{35}\b/g },
  { kind: 'slack-token', re: /\bxox[baprs]-[A-Za-z0-9_-]{10,}\b/g },
  { kind: 'jwt', re: /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/g },
  { kind: 'bearer', re: /Bearer\s+[A-Za-z0-9\-._~+/]+=*/g },
  {
    kind: 'assignment',
    re: /\b((?:api[_-]?key|secret|token|password|client[_-]?secret|access[_-]?key|private[_-]?key)\\?["']?\s*[:=]\s*\\?["']?)[A-Za-z0-9/+_.=-]{12,}/gi,
  },
];

export function redactSecrets(input: string): Redacted {
  let text = input;
  let redactions = 0;
  for (const { kind, re } of RULES) {
    re.lastIndex = 0;
    text = text.replace(re, (_m, keep?: string) => {
      redactions++;
      const prefix = kind === 'assignment' && typeof keep === 'string' ? keep : '';
      return `${prefix}[REDACTED:${kind}]`;
    });
  }
  return { text, redactions };
}

export function redactBeforeTruncate(raw: string, maxChars = 64_000, lookahead = 4_096): string {
  if (Buffer.byteLength(raw, 'utf8') <= maxChars) {
    return redactSecrets(raw).text;
  }

  const slice = raw.slice(0, maxChars + lookahead);
  const redacted = redactSecrets(slice).text;

  if (redacted.length <= maxChars && raw.length <= slice.length) {
    return redacted;
  }

  let cut = Math.min(maxChars, redacted.length);
  const lastOpen = redacted.lastIndexOf('[REDACTED:', maxChars);
  if (lastOpen !== -1) {
    const close = redacted.indexOf(']', lastOpen);
    if (close !== -1 && close >= maxChars) {
      const candidateTag = redacted.slice(lastOpen, close + 1);
      if (/^\[REDACTED:[a-zA-Z0-9_-]+\]$/.test(candidateTag)) {
        cut = close + 1;
      }
    }
  }

  return `${redacted.slice(0, cut)}... [TRUNCATED]`;
}

function redactDeepInternal(val: unknown, seen: WeakMap<object, unknown>): unknown {
  if (val === null || val === undefined) return val;
  if (typeof val === 'string') return redactSecrets(val).text;
  if (typeof val !== 'object') return val;

  if (seen.has(val)) return seen.get(val);

  if (val instanceof Date) return new Date(val.getTime());
  if (val instanceof RegExp) return new RegExp(val.source, val.flags);

  if (Array.isArray(val)) {
    const copy: unknown[] = [];
    seen.set(val, copy);
    for (const item of val) {
      copy.push(redactDeepInternal(item, seen));
    }
    return copy;
  }

  const proto = Object.getPrototypeOf(val);
  const copy: Record<string, unknown> = proto === null ? Object.create(null) : {};
  seen.set(val, copy);
  for (const [k, v] of Object.entries(val)) {
    copy[k] = redactDeepInternal(v, seen);
  }
  return copy;
}

export function redactDeep<T>(val: T): T {
  return redactDeepInternal(val, new WeakMap()) as T;
}
