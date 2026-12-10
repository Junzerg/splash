import { ServerConnection, type ServerInfo } from './server-connection-model';

export type { ServerInfo } from './server-connection-model';
declare global { var __SPLASH_SERVER__: ServerInfo | undefined; }
export const serverMode = !!globalThis.__SPLASH_SERVER__;
export const serverBasePath = globalThis.__SPLASH_SERVER__?.basePath ?? globalThis.__SPLASH_SERVER__?.base_path ?? '';
export const inHostShell = (() => {
  if (typeof window === 'undefined' || window.parent === window) return false;
  try {
    return window.parent.location.origin === window.location.origin;
  } catch {
    return false;
  }
})();
export const connection = $state({ status: 'connecting' as 'connecting' | 'online' | 'offline' | 'auth' | 'syncing', name: globalThis.__SPLASH_SERVER__?.name ?? '', error: '', recovered: 0, checking: false });
const unavailable = $derived(serverMode && connection.status !== 'online');
/** True in the web version while commands can't reach the server: connecting,
 * restoring the workspace, signed out or connection lost. Never in the desktop app. */
export const serverUnavailable = () => unavailable;
let soon: ReturnType<typeof setTimeout> | undefined;
let retryDelay = 0;
let connectionMonitor: ServerConnection | undefined;
const COOKIE_RENEW_INTERVAL = 60 * 60 * 1000;
const COOKIE_RETRY_INTERVAL = 60 * 1000;
const cookieRenewalKey = `splash.cookieRenewal:${serverBasePath}`;
let nextCookieRenewal = 0;
let renewingCookie: Promise<void> | undefined;
let signingOut = false;

async function withCookieLock<T>(operation: () => Promise<T>): Promise<T> {
  // Serialize renewal and sign-out in same-origin tabs where Web Locks is available.
  return navigator.locks?.request(cookieRenewalKey, operation) ?? operation();
}

function cookieRenewalDue() {
  let next = nextCookieRenewal;
  try { next = Math.max(next, Number(localStorage.getItem(cookieRenewalKey)) || 0); } catch {}
  const now = Date.now();
  return now >= next || next - now > COOKIE_RENEW_INTERVAL;
}

function scheduleCookieRenewal(delay: number) {
  nextCookieRenewal = Date.now() + delay;
  try { localStorage.setItem(cookieRenewalKey, String(nextCookieRenewal)); } catch {}
}

function renewCookieIfDue() {
  if (signingOut || renewingCookie || !cookieRenewalDue()) return;
  renewingCookie = withCookieLock(async () => {
    if (signingOut || connection.status !== 'online' || !cookieRenewalDue()) return;
    scheduleCookieRenewal(COOKIE_RETRY_INTERVAL);
    const response = await fetch(`${serverBasePath}/__server/renew`, {
      method: 'POST', cache: 'no-store', priority: 'low', signal: AbortSignal.timeout(4500),
    });
    if (response.status === 204) scheduleCookieRenewal(COOKIE_RENEW_INTERVAL);
  }).catch(() => {}).finally(() => { renewingCookie = undefined; });
}

function markOffline() {
  if (!connectionMonitor?.offline()) return;
  // A request just failed: a restarted server refused the old token, or
  // nothing answered. Look now rather than at the next interval.
  checkSoon();
}

function markAuth() {
  connectionMonitor?.auth();
}

export function publishHostState(payload: { busyCount: number; attentionCount: number; hash: string; title: string }) {
  if (!serverMode || !inHostShell) return;
  try {
    window.parent.postMessage({
      type: 'splash:host-state',
      name: connection.name,
      status: connection.status,
      basePath: serverBasePath,
      ...payload,
    }, location.origin);
  } catch {}
}

export function installServerConnection(resync: () => Promise<void>) {
  if (!serverMode) return;
  connectionMonitor = new ServerConnection(connection, async () => {
    const response = await fetch(`${serverBasePath}/__server/state`, { cache: 'no-store', signal: AbortSignal.timeout(4500) });
    if (response.status === 401) return undefined;
    if (!response.ok) throw new Error('Server unavailable');
    return response.json();
  }, resync, (info) => Object.assign(globalThis.__SPLASH_SERVER__!, info));
  window.addEventListener('splash:offline', markOffline);
  window.addEventListener('splash:auth-required', markAuth);
  window.addEventListener('online', () => { connectionMonitor?.reconnect(); void checkConnection(); });
  window.addEventListener('offline', markOffline);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) { connectionMonitor?.reconnect(); void checkConnection(); } });
  if (inHostShell) {
    window.addEventListener('keydown', (event: KeyboardEvent) => {
      if (!event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return;
      const match = event.code.match(/^Digit([1-9])$/);
      if (!match) return;
      event.preventDefault();
      event.stopPropagation();
      try {
        window.parent.postMessage({ type: 'splash:switch-host', index: Number(match[1]) - 1 }, location.origin);
      } catch {}
    }, true);
  }
  window.setInterval(checkConnection, 5000);
  void checkConnection();
}

/** One connection check shortly; requests failing together share it. */
function checkSoon(delay = 100) {
  if (soon !== undefined) return;
  soon = setTimeout(() => { soon = undefined; void checkConnection(); }, delay);
}

export async function checkConnection() {
  if (!serverMode || !connectionMonitor) return;
  if (await connectionMonitor.check()) {
    retryDelay = Math.min(retryDelay ? retryDelay * 2 : 250, 2000);
    checkSoon(retryDelay);
  } else if (connection.status === 'online') {
    retryDelay = 0;
    renewCookieIfDue();
  }
}

export async function signOut() {
  if (signingOut) return;
  signingOut = true;
  let response: Response;
  try {
    await renewingCookie;
    response = await withCookieLock(() => fetch(`${serverBasePath}/logout`, { method: 'POST' }));
  } catch (error) {
    signingOut = false;
    markOffline();
    const lost = new Error('Could not reach the Splash server', { cause: error });
    lost.name = 'ServerUnreachableError';
    throw lost;
  }
  // A session can disappear in another tab or after rotating the token.
  // The login page explains what to do better than a stale app shell can.
  if (response.status === 401) {
    location.reload();
    return;
  }
  if (!response.ok) {
    signingOut = false;
    throw new Error(`Could not sign out (${response.status})`);
  }
  location.reload();
}
