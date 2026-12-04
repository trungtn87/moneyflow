import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import test, { after } from 'node:test';
import { neon } from '@neondatabase/serverless';
import { drizzle } from 'drizzle-orm/node-postgres';
import pg from 'pg';
import { database, workerDatabase } from './database.ts';
import { createApp, digest } from './index.ts';

const { Pool } = pg;
const url=process.env.TEST_DATABASE_URL;
const runtime=process.env.TEST_RUNTIME_DATABASE_URL;
if (!url || !runtime) throw new Error('Set disposable PostgreSQL integration URLs.');
const useNeonHttp = process.env.TEST_DATABASE_TRANSPORT === 'neon-http';
if (useNeonHttp && new URL(runtime).username !== 'moneyflow_qa_runtime') {
  throw new Error('Neon integration requires the restricted role on a disposable QA branch.');
}
const deployedWorker = process.env.TEST_DEPLOYED_WORKER_URL
  ? new URL(process.env.TEST_DEPLOYED_WORKER_URL)
  : undefined;
if (deployedWorker && (!useNeonHttp || deployedWorker.protocol !== 'https:' ||
    !/^moneyflow-api-qa\.[a-z0-9-]+\.workers\.dev$/i.test(deployedWorker.hostname))) {
  throw new Error('Deployed integration requires the MoneyFlow QA Worker and QA database.');
}
const seedDatabase = deployedWorker ? workerDatabase(runtime) : undefined;
const issued: {userId:string,deviceId:string}[] = [];
const owner = useNeonHttp ? undefined : new Pool({connectionString:url});
const localRuntime = useNeonHttp ? undefined : new Pool({connectionString:runtime});
const ownerHttp = useNeonHttp ? neon(url) : undefined;
const runtimeHttp = useNeonHttp ? neon(runtime) : undefined;
const pgDriver = localRuntime ? drizzle(localRuntime) : undefined;
const ownerQuery = async (query:string,params:unknown[] = []) => ownerHttp
  ? {rows:await ownerHttp.query(query,params)}
  : owner!.query(query,params);
const runtimeQuery = async (query:string) => runtimeHttp
  ? runtimeHttp.query(query)
  : localRuntime!.query(query);

const app=createApp({
  ...(pgDriver ? {database:()=>database(async (query)=>(await pgDriver.execute(query)).rows as never[])} : {}),
  log:()=>{},
  identity:()=>({
    requestCode:async()=>true,
    verify:async(email,code)=>code==='123456' ? email : null
  }),
});
const environment={DATABASE_URL:runtime,RATE_KEY:'integration-only'};
const time='2026-08-17T00:00:00.000Z';
const date='2026-08-17';
type Doc=Record<string,unknown>;
function envelope(entity:string,data:Doc,base=0) {
  return {id:randomUUID(),entity,entityId:data.id,base,data};
}
function account(book_id:string,kind:string,name:string) {
  return envelope('account',{id:randomUUID(),book_id,kind,name,color:'#16805D',icon:'wallet',position:0,archived:0,revision:1});
}
function post(book_id:string,operation:string,amount:number,source_id:string,debit:string,credit:string,counterpart_id:string|null=null) {
  return envelope('transaction',{id:randomUUID(),book_id,operation,amount,source_id,counterpart_id,
    category:'',business_date:date,created_at:time,note:'',tags:'[]',fixed:0,reversal_of:null,replaced_by:null,
    revision:1,occurrence:null,input:JSON.stringify({amount,splits:[],fee:0,carryingValue:null}),
    entries:[{account_id:debit,debit:amount,credit:0},{account_id:credit,debit:0,credit:amount}],
  });
}
function edit(original:ReturnType<typeof post>,replacement:ReturnType<typeof post>) {
  const reversal={...original.data,id:randomUUID(),reversal_of:original.data.id,
    entries:(original.data.entries as {account_id:string,debit:number,credit:number}[]).map(e=>({
      account_id:e.account_id,debit:e.credit,credit:e.debit,
    })),
  };
  return envelope('revision',{id:original.data.id,book_id:original.data.book_id,
    reversal,replacement:replacement.data,replacement_id:replacement.data.id},1);
}
async function request(path:string,method='GET',token?:string,payload?:unknown) {
  const options={method,headers:{
    ...(token?{authorization:'Bearer '+token}:{}),
    ...(payload?{'content-type':'application/json'}:{})
  },...(payload?{body:JSON.stringify(payload)}:{})};
  return deployedWorker ? fetch(new URL(path,deployedWorker),options) : app.request(path,options,environment);
}
async function session(email:string) {
  const deviceId=randomUUID();
  if(seedDatabase) {
    const token=randomBytes(32).toString('hex');
    const userId=await seedDatabase.createSession(email,deviceId,'Synthetic QA device',await digest(token));
    issued.push({userId,deviceId});
    return {token,userId,deviceId};
  }
  const response=await request('/v1/auth/session','POST',undefined,{email,otp:'123456',deviceId,deviceName:'Test'});
  assert.equal(response.status,201);
  return await response.json() as {token:string,userId:string,deviceId:string};
}
async function push(token:string,mutations:ReturnType<typeof envelope>[]) {
  const response=await request('/v1/sync/push','POST',token,{mutations});
  assert.equal(response.status,200,await response.clone().text());
  return (await response.json()).results;
}

test('REST, PostgreSQL accounting, two devices, retry, conflict, revocation, tenancy',async()=>{
    assert.equal((await request('/ready')).status,200);
    const suffix=randomUUID();
    const a=await session('a-'+suffix+'@example.test');
    const b=await session('a-'+suffix+'@example.test');
    const stranger=await session('b-'+suffix+'@example.test');
    assert.equal(a.userId,b.userId);
    assert.notEqual(a.userId,stranger.userId);
    const book=envelope('book',{id:randomUUID(),name:'Test',created_at:time});
    const bookId=book.data.id as string;
    const fixture=JSON.parse(await readFile(new URL('../../../packages/contracts/fixtures/vietnam-ledger.json',import.meta.url),'utf8'));
    const bank=account(bookId,'bank','Bank'), cash=account(bookId,'cash','Cash'),
      equity=account(bookId,'equity','Opening'), income=account(bookId,'income','Salary'),
      expense=account(bookId,'expense','Expense'), payable=account(bookId,'payable','Loan'),
      receivable=account(bookId,'receivable','Receivable');
    const id=(record:ReturnType<typeof envelope>)=>record.data.id as string;
    const ownAccounts={bank,cash,payable,receivable} as Record<string,ReturnType<typeof account>>;
    const opening=[
      post(bookId,'opening',fixture.opening.cash,id(cash),id(cash),id(equity)),
      post(bookId,'opening',fixture.opening.bank,id(bank),id(bank),id(equity)),
    ];
    const transactions=fixture.operations.map(([operation,amount,source,target]:[string,number,string,string|null])=>{
      const funding=id(ownAccounts[source]);
      const counter=target?id(ownAccounts[target]):null;
      const [debit,credit]=({
        income:[funding,id(income)],expense:[id(expense),funding],transfer:[counter,funding],
        borrow:[funding,counter],repay:[counter,funding],borrowingInterest:[id(expense),funding],
        lend:[counter,funding],collect:[funding,counter],lendingInterest:[funding,id(income)],
      } as Record<string,[string|null,string|null]>)[operation];
      return post(bookId,operation,amount,funding,debit!,credit!,counter);
    }) as ReturnType<typeof post>[];
    const batch=[book,bank,cash,equity,income,expense,payable,receivable,...opening,...transactions];
    const accepted=await push(a.token,batch);
    assert.equal(accepted.length,batch.length,JSON.stringify(accepted));
    assert.ok(accepted.every((row:Doc)=>row.status==='accepted'));
    const replay=await push(a.token,batch);
    assert.deepEqual(accepted,replay);
    const other=await push(stranger.token,[account(bookId,'cash','Wrong user')]);
    assert.equal(other[0].status,'invalid');
    assert.deepEqual((await (await request('/v1/sync/pull','GET',stranger.token)).json()).events,[]);
    const first=await (await request('/v1/sync/pull?limit=3','GET',b.token)).json();
    assert.equal(first.events.length,3);
    assert.equal(first.hasMore,true);
    const rest=await (await request('/v1/sync/pull?cursor='+first.cursor,'GET',b.token)).json();
    assert.equal(rest.events.length,batch.length-3);
    assert.equal(rest.hasMore,false);
    const amounts=await ownerQuery(`SELECT a.kind,sum(e.debit-e.credit)::text AS amount
      FROM moneyflow.ledger_entries e JOIN moneyflow.accounts a
        ON (a.id,a.user_id)=(e.account_id,e.user_id)
      WHERE e.user_id=$1 GROUP BY a.kind`,[a.userId]);
    const sum=Object.fromEntries(amounts.rows.map(({kind,amount})=>[kind,Number(amount)]));
    const checking={money:sum.cash+sum.bank,receivable:sum.receivable,payable:-sum.payable,
      netWorth:sum.cash+sum.bank+sum.receivable+sum.payable,income:-sum.income,expense:sum.expense};
    assert.deepEqual(checking,fixture.expected);
    const original=transactions[1];
    const firstEdit=edit(original,post(bookId,'expense',600000,id(cash),id(expense),id(cash)));
    const secondEdit=edit(original,post(bookId,'expense',230000,id(cash),id(expense),id(cash)));
    const [editA,editB]=await Promise.all([push(a.token,[firstEdit]),push(b.token,[secondEdit])]);
    assert.deepEqual([editA[0].status,editB[0].status].sort(),['accepted','conflict']);
    const conflict = editA[0].status==='conflict' ? editA[0] : editB[0];
    const winner = editA[0].status==='accepted' ? firstEdit : secondEdit;
    assert.deepEqual(conflict.current,winner.data.replacement);
    assert.equal((await ownerQuery("SELECT count(*)::int AS n FROM moneyflow.transactions WHERE user_id=$1 AND reversal_of=$2",
      [a.userId,original.data.id])).rows[0].n,1);
    const newBook=envelope('book',{id:randomUUID(),name:'Other book',created_at:time});
    const otherCash=account(id(newBook),'cash','Other cash');
    assert.ok((await push(a.token,[newBook,otherCash])).every((row:Doc)=>row.status==='accepted'));
    const invalid=post(bookId,'expense',1,id(cash),id(otherCash),id(cash));
    assert.equal((await push(a.token,[invalid]))[0].status,'invalid');
    const crossBook=post(bookId,'transfer',1,id(cash),id(otherCash),id(cash),id(otherCash));
    assert.equal((await push(a.token,[crossBook]))[0].status,'accepted');
    const unauthorizedDevice=await request('/v1/devices/'+b.deviceId,'DELETE',stranger.token);
    assert.equal(unauthorizedDevice.status,204);
    assert.equal((await request('/v1/devices','GET',b.token)).status,200);
    await request('/v1/devices/'+b.deviceId,'DELETE',a.token);
    assert.equal((await request('/v1/devices','GET',b.token)).status,401);
    await assert.rejects(runtimeQuery('SELECT * FROM moneyflow.ledger_entries'),/permission denied/);
    const countEntries = 'SELECT count(*)::int AS n FROM moneyflow.ledger_entries WHERE user_id=$1';
    const before=await ownerQuery(countEntries,[a.userId]);
    const invalidPosting=`INSERT INTO moneyflow.transactions(user_id,id,book_id,business_date,created_at,revision,data)
      VALUES($1,$2,$3,$4,$5,1,'{}')`;
    const invalidValues=[a.userId,randomUUID(),bookId,date,time];
    if (ownerHttp) {
      await assert.rejects(ownerHttp.transaction([ownerHttp.query(invalidPosting,invalidValues)]),/unbalanced/);
    } else {
      const invalidLedger=await owner!.connect();
      try {
        await invalidLedger.query('BEGIN');
        await invalidLedger.query(invalidPosting,invalidValues);
        await assert.rejects(invalidLedger.query('COMMIT'),/unbalanced/);
      } finally {
        invalidLedger.release();
      }
    }
    assert.deepEqual((await ownerQuery(countEntries,[a.userId])).rows,before.rows);
});

after(async () => {
  if (seedDatabase) {
    await Promise.allSettled(issued.map(({userId,deviceId})=>seedDatabase.revoke(userId,deviceId)));
  }
  await localRuntime?.end();
  await owner?.end();
});

test('opening batch rolls back on stale metadata, retries once, and pulls as one event', async () => {
  const email = `debt-${randomUUID()}@example.test`;
  const a = await session(email);
  const b = await session(email);
  const book = envelope('book', {id:randomUUID(),name:'Nghĩa vụ',created_at:time});
  const bookId = book.entityId as string;
  const debt = account(bookId,'payable','Vay');
  const debtId = debt.entityId as string;
  const equity = account(bookId,'equity','Vốn đầu kỳ');
  const equityId = equity.entityId as string;
  const cash = account(bookId,'cash','Tiền mặt');
  const cashId = cash.entityId as string;
  const opening = post(bookId,'opening',180000,debtId,equityId,debtId);
  const paid = post(bookId,'repay',200000,cashId,debtId,cashId,debtId);
  assert.ok((await push(a.token,[book,debt,equity,cash,opening,paid]))
    .every((row: Doc) => row.status==='accepted'));

  const revision = (amount: number) => edit(opening,post(bookId,'opening',amount,debtId,equityId,debtId));
  const metadata = envelope('account', {...debt.data,revision:2},1);
  const invalid = envelope('debt_batch',{id:debtId,mutations:[revision(1800000),{...metadata,base:9}]});
  assert.equal((await push(a.token,[invalid]))[0].status,'conflict');
  const effective = await ownerQuery('SELECT revision FROM moneyflow.transactions WHERE user_id=$1 AND id=$2',
    [a.userId, opening.entityId]);
  assert.equal(effective.rows[0].revision,1);
  const rejected = envelope('debt_batch',{id:debtId,mutations:[revision(190000),metadata]});
  assert.equal((await push(a.token,[rejected]))[0].status,'invalid');

  const first = envelope('debt_batch',{id:debtId,mutations:[revision(1800000),metadata]});
  const competing = envelope('debt_batch',{id:debtId,mutations:[revision(2000000),metadata]});
  const accepted = (await push(a.token,[first]))[0];
  assert.equal(accepted.status,'accepted');
  assert.equal((await push(b.token,[competing]))[0].status,'conflict');
  assert.deepEqual((await push(a.token,[first]))[0], accepted);
  const pulled = await (await request('/v1/sync/pull?cursor=6&limit=1','GET',b.token)).json();
  assert.equal(pulled.cursor,'7');
  assert.deepEqual(pulled.events,[{cursor:'7',mutation:first}]);
  const summary = await ownerQuery(`SELECT a.kind, sum(e.debit-e.credit)::text AS balance
    FROM moneyflow.ledger_entries e JOIN moneyflow.accounts a
      ON (a.user_id,a.id)=(e.user_id,e.account_id)
    WHERE e.user_id=$1 GROUP BY a.kind ORDER BY a.kind`, [a.userId]);
  assert.deepEqual(summary.rows,[
    {kind:'cash',balance:'-200000'},
    {kind:'equity',balance:'1800000'},
    {kind:'payable',balance:'-1600000'},
  ]);
});

test('catalog tombstones sync to another device and reject resurrection or posting', async () => {
  const email='catalog-'+randomUUID()+'@example.test';
  const a=await session(email), b=await session(email);
  const book=envelope('book',{id:randomUUID(),name:'Catalog',created_at:time});
  const bid=book.data.id as string;
  const unused=account(bid,'cash','Unused');
  const cash=account(bid,'cash','Cash');
  const income=account(bid,'income','Salary');
  const cid=cash.data.id as string, iid=income.data.id as string, uid=unused.data.id as string;
  const posting=post(bid,'income',100,cid,cid,iid);
  assert.ok((await push(a.token,[book,unused,cash,income,posting])).every((r:Doc)=>r.status==='accepted'));
  const deletion=envelope('account',{...unused.data,archived:1,icon:'__deleted__',revision:2},1);
  assert.equal((await push(a.token,[deletion]))[0].status,'accepted');
  assert.equal((await push(a.token,[deletion]))[0].status,'accepted');
  const pulled=await (await request('/v1/sync/pull','GET',b.token)).json();
  assert.ok(JSON.stringify(pulled.events).includes('__deleted__'));
  assert.equal((await push(b.token,[envelope('account',{...unused.data,revision:3},2)]))[0].status,'invalid');
  assert.equal((await push(b.token,[post(bid,'income',1,uid,uid,iid)]))[0].status,'invalid');
  assert.equal((await push(a.token,[envelope('account',{...cash.data,archived:1,icon:'__deleted__',revision:2},1)]))[0].status,'invalid');
  assert.equal((await push(a.token,[account(bid,'income','salary')]))[0].status,'invalid');
  assert.equal((await push(a.token,[account(bid,'expense','Salary')]))[0].status,'accepted');
});

test('expense funding revision restores original source and syncs replacement', async () => {
  const email='source-'+randomUUID()+'@example.test';
  const a=await session(email);
  const b=await session(email);
  const id=(record:ReturnType<typeof envelope>)=>record.data.id as string;
  const book=envelope('book',{id:randomUUID(),name:'Source test',created_at:time});
  const otherBook=envelope('book',{id:randomUUID(),name:'Other book',created_at:time});
  const bid=id(book);
  const cash=account(bid,'cash','Cash'), bank=account(bid,'bank','Bank'),
    expense=account(bid,'expense','Expense'), income=account(bid,'income','Income');
  const otherCash=account(id(otherBook),'cash','Other cash');
  const original=post(bid,'expense',95000,id(cash),id(expense),id(cash));
  const earned=post(bid,'income',100000,id(cash),id(cash),id(income));
  assert.ok((await push(a.token,[book,otherBook,cash,bank,expense,income,otherCash,original,earned]))
    .every((row:Doc)=>row.status==='accepted'));
  const invalid=edit(original,post(bid,'expense',95000,id(otherCash),id(expense),id(otherCash)));
  assert.equal((await push(a.token,[invalid]))[0].status,'invalid');
  const invalidIncome=edit(earned,post(bid,'income',100000,id(bank),id(bank),id(income)));
  assert.equal((await push(a.token,[invalidIncome]))[0].status,'invalid');
  const replacement=post(bid,'expense',95000,id(bank),id(expense),id(bank));
  const revision=edit(original,replacement);
  assert.equal((await push(a.token,[revision]))[0].status,'accepted');
  const rows=await ownerQuery(`SELECT a.kind,sum(e.debit-e.credit)::text AS amount
    FROM moneyflow.ledger_entries e JOIN moneyflow.accounts a
    ON (a.user_id,a.id)=(e.user_id,e.account_id)
    WHERE e.user_id=$1 GROUP BY a.kind`,[a.userId]);
  assert.deepEqual(Object.fromEntries(rows.rows.map(({kind,amount})=>[kind,Number(amount)])),
    {cash:100000,bank:-95000,expense:95000,income:-100000});
  const pulled=await (await request('/v1/sync/pull','GET',b.token)).json();
  assert.ok(pulled.events.some((event:Doc)=>JSON.stringify(event).includes(id(replacement))));
});
