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
  assert.equal((await app.request('/ready',{},env)).status,200);
  assert.equal((await app.request('/v1/sync/pull',{},env)).status,401);
});

test('auth request validation rejects invalid email and arbitrary fields', async () => {
  for (const body of [{email:'wrong'},{email:'synthetic@example.test',tenant:'unexpected'}]) {
    const response=await app.request('/v1/auth/code',{method:'POST',
      headers:{'content-type':'application/json'},body:JSON.stringify(body)},env);
    assert.equal(response.status,400);
  }
});
