import assert from 'node:assert/strict';
import test from 'node:test';
import { createApp } from './index.ts';
import type { Database } from './database.ts';

const app = createApp({
  database: () => ({
    ready: async () => true,
    authenticate: async () => null,
  }) as unknown as Database,
  log: () => {},
});
const env = { DATABASE_URL:'unused' };

test('health probes and protected routes return explicit status', async () => {
  assert.deepEqual(await (await app.request('/health',{},env)).json(),{status:'ok'});
  const ready = await app.request('/ready',{},env);
  assert.equal(ready.status,200);
  assert.deepEqual(await ready.json(),{status:'ready',syncProtocol:2});
  assert.equal((await app.request('/v1/sync/pull',{},env)).status,401);
});

test('auth request validation rejects invalid email and arbitrary fields', async () => {
  for (const body of [{email:'wrong'},{email:'synthetic@example.test',tenant:'unexpected'}]) {
    const response=await app.request('/v1/auth/code',{method:'POST',
      headers:{'content-type':'application/json'},body:JSON.stringify(body)},env);
    assert.equal(response.status,400);
  }
});

test('monitor summary requires the independent token and only returns catalog readiness', async () => {
  const token = 'ca'.repeat(32);
  const configured = { ...env, TNT_MONITOR_TOKEN:token, TNT_MONITOR_ENVIRONMENT:'production', TNT_MONITOR_COMMIT:'ab'.repeat(20) };
  let checks = 0;
  const monitored = createApp({
    database: () => ({ready:async () => { checks++; return true; }}) as Database,
    log: () => {},
  });
  assert.equal((await monitored.request('/monitor/summary',{},env)).status,404);
  assert.equal((await monitored.request('/monitor/summary',{},configured)).status,401);
  assert.equal((await monitored.request('/monitor/summary',{headers:{authorization:'Bearer ' + 'cd'.repeat(32)}},configured)).status,401);
  assert.equal(checks,0);
  const responses = await Promise.all(Array.from({length:3}, () => monitored.request('/monitor/summary',{headers:{authorization:'Bearer ' + token}},configured)));
  for (const res of responses) {
    assert.equal(res.status,200);
    assert.equal(res.headers.get('cache-control'),'no-store');
    const body = await res.json() as Record<string, unknown>;
    assert.deepEqual(Object.keys(body).sort(), ['alerts','backup','commitSha','database','environment','metrics','projectId','resources','sampledAt','schemaVersion','services','status','storage','uptimeSeconds','version'].sort());
    assert.equal(body.schemaVersion,1);
    assert.equal(body.projectId,'moneyflow');
    assert.equal(body.status,'HEALTHY');
    assert.deepEqual(body.database,{status:'HEALTHY'});
    assert.equal(body.commitSha,'ab'.repeat(20));
    assert.equal(JSON.stringify(body).includes(token),false);
  }
  assert.equal(checks,1);
});

test('monitor summary represents database errors without leaking driver details', async () => {
  const token = 'ec'.repeat(32);
  const monitored = createApp({
    database: () => ({ready:async () => { throw new Error('synthetic private detail'); }}) as unknown as Database,
    log: () => {},
  });
  const configured = { ...env, TNT_MONITOR_TOKEN:token, TNT_MONITOR_ENVIRONMENT:'production' };
  const response = await monitored.request('/monitor/summary',{headers:{authorization:'Bearer ' + token}},configured);
  const body = await response.json() as { status:string; metrics:{ syncProtocol:{ value:null; quality:string } } };
  assert.equal(response.status,200);
  assert.equal(body.status,'DEGRADED');
  assert.equal(body.metrics.syncProtocol.value,null);
  assert.equal(body.metrics.syncProtocol.quality,'UNKNOWN');
  assert.equal(JSON.stringify(body).includes('synthetic private detail'),false);
});
