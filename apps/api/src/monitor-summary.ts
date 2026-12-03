const interval = 30_000;
const timeout = 2500;

interface Bindings {
  TNT_MONITOR_TOKEN?: string;
  TNT_MONITOR_ENVIRONMENT?: string;
  TNT_MONITOR_COMMIT?: string;
}

async function authorized(secret: string, header?: string) {
  if (!header || header.length > 120 || !/^Bearer [a-f0-9]{64}$/.test(header)) return false;
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey('raw', encoder.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign','verify']);
  const expected = await crypto.subtle.sign('HMAC', key, encoder.encode(secret));
  return crypto.subtle.verify('HMAC', key, expected, encoder.encode(header.slice(7)));
}

export function monitorSummary() {
  let sample: { ready: boolean; sampledAt: string; at: number } | undefined;
  let pending: Promise<boolean> | undefined;
  let requests = { started: 0, count: 0 };
  // Invalid requests never reach the database. A shared per-isolate sample limits valid requests
  // to one catalog probe per interval; no identity or ledger query is issued.
  return async (env: Bindings, header: string | undefined, ready: () => Promise<boolean>) => {
    const secret = env.TNT_MONITOR_TOKEN;
    if (env.TNT_MONITOR_ENVIRONMENT !== 'production' || !secret || !/^[a-f0-9]{64}$/.test(secret)) {
      return { code: 404 as const, body: { error: 'not_found' } };
    }
    if (!await authorized(secret, header)) return { code: 401 as const, body: { error: 'unauthorized' } };
    if (Date.now() - requests.started >= 60_000) requests = { started: Date.now(), count: 0 };
    if (++requests.count > 10) return { code: 429 as const, body: { error: 'rate_limited' } };
    if (!sample || Date.now() - sample.at >= interval) {
      if (!pending) {
        const check = Promise.resolve().then(ready).catch(() => false);
        pending = check;
        void check.finally(() => { pending = undefined; });
      }
      let timer: ReturnType<typeof setTimeout> | undefined;
      const ok = await Promise.race([pending, new Promise<boolean>(resolve => { timer = setTimeout(() => resolve(false), timeout); })]);
      clearTimeout(timer);
      const at = Date.now();
      sample = { ready: ok, sampledAt: new Date(at).toISOString(), at };
    }
    const { ready: ok, sampledAt } = sample;
    const status = ok ? 'HEALTHY' as const : 'DEGRADED' as const;
    const commit = env.TNT_MONITOR_COMMIT;
    return { code: 200 as const, body: {
      schemaVersion: 1, projectId: 'moneyflow', environment: 'production', sampledAt, status,
      version: null, commitSha: commit && /^[a-f0-9]{40}$/i.test(commit) ? commit : null, uptimeSeconds: null,
      resources: {}, services: { syncApi: { status } }, database: { status }, storage: null,
      metrics: { syncProtocol: { value: ok ? 2 : null, unit: 'version', sampledAt,
        source: 'MoneyFlow Worker readiness', quality: ok ? 'VALID' : 'UNKNOWN' } },
      backup: null, alerts: [],
    } };
  };
}
