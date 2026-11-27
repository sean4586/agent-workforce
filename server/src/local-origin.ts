/** Exact loopback host:port matcher (case-insensitive). */
export const EXACT_LOCAL_HOST = (port: number = 4877): RegExp =>
  new RegExp('^(127\\.0\\.0\\.1|localhost|\\[::1\\]):' + port + '$', 'i');

/** True when Host header is an exact loopback host:port for the given port. */
export function validateLocalHost(host?: string, port: number = 4877): boolean {
  return EXACT_LOCAL_HOST(port).test(host ?? '');
}

/**
 * Validate Origin for local bindings.
 * Missing/empty Origin is allowed (native SwiftUI app, CLI, local scripts).
 * Origin 'null' is rejected. Loopback on the configured port is always allowed.
 */
export function validateLocalOrigin(
  origin?: string,
  opts?: { port?: number },
): boolean {
  if (origin === undefined || origin === '') return true;
  if (origin === 'null') return false;

  let url: URL;
  try {
    url = new URL(origin);
  } catch {
    return false;
  }

  if (url.protocol !== 'http:' && url.protocol !== 'https:') return false;

  const port = opts?.port ?? 4877;
  return EXACT_LOCAL_HOST(port).test(url.host);
}

/**
 * Sec-Fetch-Site gate: reject cross-site browser requests; allow missing / same-origin / none / same-site.
 */
export function isSecFetchSitePermitted(
  headers: Record<string, string | string[] | undefined>,
): boolean {
  const raw = headers['sec-fetch-site'] ?? headers['Sec-Fetch-Site'];
  const value = Array.isArray(raw) ? raw[0] : raw;
  const site = typeof value === 'string' ? value.toLowerCase() : undefined;
  return site !== 'cross-site';
}
