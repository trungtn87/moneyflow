import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import test from 'node:test';

const require = createRequire(new URL('../apps/api/package.json', import.meta.url));
const { Client } = require('pg');

test('upgrading a populated v3 PostgreSQL ledger to v7 preserves history and balances', async () => {
  assert.ok(process.env.TEST_DATABASE_URL, 'A disposable PostgreSQL database is required');
  const client = new Client({ connectionString: process.env.TEST_DATABASE_URL });
  const migration = async (name) => client.query(await readFile(
    new URL(`../packages/database/migrations/${name}`, import.meta.url), 'utf8',
  ));
  await client.connect();
  try {
    await client.query('BEGIN');
    for (const name of ['001_ledger.sql', '002_sync.sql', '003_session.sql']) {
      await migration(name);
    }
    const device = randomUUID();
    const book = randomUUID();
    const cash = randomUUID();
    const income = randomUUID();
    const transaction = randomUUID();
    const { rows: [session] } = await client.query(`SELECT moneyflow.create_session(
      'migration-test@example.test', $1, 'Synthetic device', repeat('a', 64)
    ) AS id`, [device]);
    const user = session.id;
    const data = { id: transaction, operation: 'income', amount: 500000 };
    await client.query(`INSERT INTO moneyflow.books VALUES
      ($1, $2, 'Sổ kiểm thử', '2026-11-01T00:00:00Z')`, [user, book]);
    await client.query(`INSERT INTO moneyflow.accounts VALUES
      ($1, $2, $3, 'Tiền mặt', 'cash', 1, '{}'),
      ($1, $4, $3, 'Lương', 'income', 1, '{}')`, [user, cash, book, income]);
    await client.query(`INSERT INTO moneyflow.transactions
      (user_id, id, book_id, business_date, created_at, revision, data)
      VALUES ($1, $2, $3, '2026-11-01', '2026-11-01T00:00:00Z', 1, $4)`,
    [user, transaction, book, data]);
    await client.query(`INSERT INTO moneyflow.ledger_entries VALUES
      ($1, $2, 0, $3, 500000, 0),
      ($1, $2, 1, $4, 0, 500000)`, [user, transaction, cash, income]);
    await client.query('SET CONSTRAINTS ALL IMMEDIATE');

    const balances = async () => (await client.query(`SELECT a.kind,
      sum(e.debit-e.credit)::text AS amount, count(*)::int AS entries
      FROM moneyflow.ledger_entries e JOIN moneyflow.accounts a
        ON (a.user_id,a.id)=(e.user_id,e.account_id)
      WHERE e.user_id=$1 GROUP BY a.kind ORDER BY a.kind`, [user])).rows;
    const previous = await balances();
    assert.deepEqual(previous, [
      { kind: 'cash', amount: '500000', entries: 1 },
      { kind: 'income', amount: '-500000', entries: 1 },
    ]);

    await migration('004_effective_revision.sql');
    await migration('005_debt_batches.sql');
    await migration('006_account_tombstones.sql');
    await migration('007_expense_source_revision.sql');
    assert.deepEqual(await balances(), previous);
    const { rows: [effective] } = await client.query(
      'SELECT moneyflow.effective_transaction($1, $2, $3) AS data',
      [user, device, transaction],
    );
    assert.deepEqual(effective.data, data);
  } finally {
    await client.query('ROLLBACK');
    await client.end();
  }
});
