import { createHash } from 'node:crypto';
import { readdir, readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
const require = createRequire(new URL('../apps/api/package.json', import.meta.url));
const { Client } = require('pg');
const url = process.env.MIGRATION_DATABASE_URL;
if (!url) throw new Error('MIGRATION_DATABASE_URL is required');
const client = new Client({connectionString: url});
const folder = new URL('../packages/database/migrations/', import.meta.url);
await client.connect();
try {
  await client.query('BEGIN');
  await client.query("SELECT pg_advisory_xact_lock(hashtext('moneyflow-migrations-v1'))");
  await client.query(`CREATE TABLE IF NOT EXISTS public.moneyflow_migrations(
    name text PRIMARY KEY, sha256 text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`);
  const current = await client.query('SELECT name,sha256 FROM public.moneyflow_migrations');
  const applied = new Map(current.rows.map(({name,sha256}) => [name,sha256]));
  for (const name of (await readdir(folder)).filter(name => /^\d+_.+\.sql$/.test(name)).sort()) {
    const contents = await readFile(new URL(name,folder),'utf8');
    const checksum = createHash('sha256').update(contents).digest('hex');
    if (applied.has(name)) {
      if (applied.get(name)!==checksum) throw new Error(`Applied migration changed: ${name}`);
      continue;
    }
    await client.query(contents);
    await client.query('INSERT INTO public.moneyflow_migrations(name,sha256) VALUES($1,$2)',[name,checksum]);
    console.log(name);
  }
  await client.query('COMMIT');
} catch (error) {
  await client.query('ROLLBACK');
  throw error;
} finally {
  await client.end();
}
