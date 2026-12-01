import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { drizzle } from 'drizzle-orm/node-postgres';
import pg from 'pg';
import { database } from './database.ts';
import { createApp } from './index.ts';

const { Pool } = pg;
const url=process.env.TEST_DATABASE_URL;
const runtime=process.env.TEST_RUNTIME_DATABASE_URL;
if (!url || !runtime) throw new Error('Set disposable PostgreSQL integration URLs.');
const owner = new Pool({connectionString:url});
const runtimePool = new Pool({connectionString:runtime});
const driver=drizzle(runtimePool);
const db=database(async query=>(await driver.execute(query)).rows as never[]);
const app=createApp({database:()=>db,log:()=>{},
  identity:()=>({
    requestCode:async()=>true,
    verify:async(email,code)=>code==='123456' ? email : null
  }),
});
const environment={DATABASE_URL:'unused',RATE_KEY:'integration-only'};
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
  return app.request(path,{method,headers:{
    ...(token?{authorization:'Bearer '+token}:{}),
    ...(payload?{'content-type':'application/json'}:{})
  },...(payload?{body:JSON.stringify(payload)}:{})},environment);
}
async function session(email:string) {
  const deviceId=randomUUID();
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
  try {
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
    const amounts=await owner.query(`SELECT a.kind,sum(e.debit-e.credit)::text AS amount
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
    assert.equal((await owner.query("SELECT count(*)::int AS n FROM moneyflow.transactions WHERE user_id=$1 AND reversal_of=$2",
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
    await assert.rejects(runtimePool.query('SELECT * FROM moneyflow.ledger_entries'),/permission denied/);
    const before=await owner.query('SELECT count(*)::int AS n FROM moneyflow.ledger_entries WHERE user_id=$1',[a.userId]);
    const invalidLedger=await owner.connect();
    try {
      await invalidLedger.query('BEGIN');
      await invalidLedger.query(`INSERT INTO moneyflow.transactions(user_id,id,book_id,business_date,created_at,revision,data)
        VALUES($1,$2,$3,$4,$5,1,'{}')`,[a.userId,randomUUID(),bookId,date,time]);
      await assert.rejects(invalidLedger.query('COMMIT'),/unbalanced/);
    } finally {
      invalidLedger.release();
    }
    assert.deepEqual((await owner.query('SELECT count(*)::int AS n FROM moneyflow.ledger_entries WHERE user_id=$1',
      [a.userId])).rows,before.rows);
  } finally {
    await runtimePool.end();
    await owner.end();
  }
});
