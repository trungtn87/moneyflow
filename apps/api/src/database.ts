import { neon } from '@neondatabase/serverless';
import { sql, type SQL } from 'drizzle-orm';
import { drizzle } from 'drizzle-orm/neon-http';
import type { Mutation } from './contracts.ts';

export type Session = {user_id:string,id:string};
export type Event = {cursor:string,mutation:Mutation};
export type PushResult = {
  id:string,status:'accepted'|'conflict'|'invalid',cursor?:string,current?:unknown,revision?:number
};
export type Device = {id:string,name:string,last_seen_at:string,revoked_at:string|null,expires_at:string};
export interface Database {
  ready(): Promise<boolean>;
  rate(key:string,max:number,width:number): Promise<boolean>;
  createSession(subject:string, deviceId:string,deviceName:string,digest:string): Promise<string>;
  authenticate(digest:string): Promise<Session|null>;
  devices(userId:string): Promise<Device[]>;
  revoke(userId:string,id:string): Promise<void>;
  push(userId:string,deviceId:string,mutations:Mutation[]): Promise<PushResult[]>;
  pull(userId:string,deviceId:string,cursor:string,limit:number): Promise<Event[]>;
}

export type Execute = <T extends Record<string, unknown>>(query: SQL) => Promise<T[]>;

export function database(execute: Execute): Database {
  async function value<T>(query: SQL): Promise<T> {
    return (await execute<{value:T}>(query))[0].value;
  }
  return {
    ready: () => value<boolean>(sql`select
      to_regprocedure('moneyflow.authenticate(text)') is not null and
      to_regprocedure('moneyflow.sync_push_impl(uuid,uuid,jsonb,uuid)') is not null
      as value`),
    rate: (key,max,width) => value<boolean>(sql`select moneyflow.check_rate(${key},${max},${width}) as value`),
    createSession: (subject,deviceId,name,digest) =>
      value<string>(sql`select moneyflow.create_session(${subject},${deviceId}::uuid,${name},${digest}) as value`),
    authenticate: async digest =>
      (await execute<Session>(sql`select * from moneyflow.authenticate(${digest})`))[0] ?? null,
    devices: userId => value<Device[]>(sql`select moneyflow.list_devices(${userId}::uuid) as value`),
    revoke: async (userId,id) => { await execute(sql`select moneyflow.revoke_device(${userId}::uuid,${id}::uuid)`); },
    async push(userId,deviceId,mutations) {
      const results = await value<PushResult[]>(sql`select moneyflow.sync_push(
        ${userId}::uuid,${deviceId}::uuid,${JSON.stringify(mutations)}::jsonb) as value`);
      const rejected = results.at(-1);
      const mutation = mutations[results.length - 1];
      if (rejected?.status === 'conflict' && rejected.revision === 2 && mutation?.entity === 'revision') {
        rejected.current = await value<unknown>(sql`select moneyflow.effective_transaction(
          ${userId}::uuid,${deviceId}::uuid,${mutation.entityId}::uuid) as value`);
      }
      return results;
    },
    pull: (userId,deviceId,cursor,limit) => value<Event[]>(sql`select moneyflow.sync_pull(
      ${userId}::uuid,${deviceId}::uuid,${cursor}::bigint,${limit}::integer) as value`),
  };
}

export function workerDatabase(url: string): Database {
  const driver = drizzle(neon(url));
  return database(async query => (await driver.execute(query)).rows as never[]);
}
