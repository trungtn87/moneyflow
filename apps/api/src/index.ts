import { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { secureHeaders } from 'hono/secure-headers';
import { z } from 'zod';
import { cursor, emailRequest, pushRequest, uuid, verifyRequest } from './contracts.ts';
import { monitorSummary } from './monitor-summary.ts';
import { type Database, type Session, workerDatabase } from './database.ts';

type Bindings = {
  DATABASE_URL: string;
  NEON_AUTH_URL?: string;
  AUTH_ORIGIN?: string;
  RATE_KEY?: string;
  TNT_MONITOR_TOKEN?: string;
  TNT_MONITOR_ENVIRONMENT?: string;
  TNT_MONITOR_COMMIT?: string;
};
type Variables = {db:Database,session:Session,requestId:string};
type AppEnv = {Bindings:Bindings, Variables:Variables};

export interface Identity {
  requestCode(email:string): Promise<boolean>;
  verify(email:string,otp:string): Promise<string|null>;
}

const encoder = new TextEncoder();
const hex = (bytes: ArrayBuffer|Uint8Array) =>
  Array.from(new Uint8Array(bytes), value => value.toString(16).padStart(2,'0')).join('');
export const digest = async (token:string) => hex(await crypto.subtle.digest('SHA-256',encoder.encode(token)));

async function fingerprint(secret: string,key: string): Promise<string> {
  const signer = await crypto.subtle.importKey('raw',encoder.encode(secret),{name:'HMAC',hash:'SHA-256'},false,['sign']);
  return hex(await crypto.subtle.sign('HMAC',signer,encoder.encode(key)));
}

class IdentityProviderError extends Error {
  readonly reason: 'configuration' | 'network' | 'status';
  readonly status?: number;

  constructor(reason: IdentityProviderError['reason'], status?: number) {
    super('Identity provider unavailable');
    this.reason = reason;
    this.status = status;
  }
}

function neonIdentity(env: Bindings): Identity {
  async function send(path:string,data:object) {
    if (!env.NEON_AUTH_URL || !env.AUTH_ORIGIN) throw new IdentityProviderError('configuration');
    const deadline = new AbortController();
    const timeout = setTimeout(() => deadline.abort(), 10_000);
    try {
      return await fetch(env.NEON_AUTH_URL.replace(/\/$/,'') + path, {
        method:'POST', headers:{'content-type':'application/json',origin:env.AUTH_ORIGIN,
          'user-agent':'MoneyFlow/1.0'},
        redirect:'manual', signal:deadline.signal, body:JSON.stringify(data),
      });
    } catch {
      throw new IdentityProviderError('network');
    } finally {
      clearTimeout(timeout);
    }
  }
  return {
    async requestCode(email) {
      const response = await send('/email-otp/send-verification-otp',{email,type:'sign-in'});
      if ((response.status >= 300 && response.status < 400) || response.status === 403 || response.status === 404 || response.status >= 500) throw new IdentityProviderError('status',response.status);
      await response.body?.cancel();
      return response.ok;
    },
    async verify(email,otp) {
      const response = await send('/sign-in/email-otp',{email,otp});
      if ((response.status >= 300 && response.status < 400) || response.status === 403 || response.status === 404 || response.status >= 500) throw new IdentityProviderError('status',response.status);
      if (!response.ok) { await response.body?.cancel(); return null; }
      const result = z.object({user:z.object({id:z.string().min(1).max(256),email:z.email(),emailVerified:z.literal(true)})})
        .safeParse(await response.json());
      return result.success && result.data.user.email.toLowerCase() === email ? result.data.user.id : null;
    },
  };
}

async function parseBody<T>(request: Request, schema: z.ZodType<T>) {
  try {
    if (!request.headers.get('content-type')?.toLowerCase().startsWith('application/json')) return null;
    const result = schema.safeParse(await request.json());
    return result.success ? result.data : null;
  } catch {
    return null;
  }
}

export function createApp(options: {
  database?:(env:Bindings)=>Database,
  identity?:(env:Bindings)=>Identity,
  log?:(record:Record<string,unknown>)=>void,
} = {}) {
  const app = new Hono<AppEnv>();
  const log = options.log ?? ((record) => console.log(JSON.stringify(record)));
  const db = options.database ?? ((env) => workerDatabase(env.DATABASE_URL));
  const identity = options.identity ?? neonIdentity;
  const observe = monitorSummary();

  app.use('*', secureHeaders({strictTransportSecurity:'max-age=31536000; includeSubDomains'}));
  app.use('*', async (c,next) => {
    const started = Date.now();
    const requestId = crypto.randomUUID();
    c.set('requestId',requestId);
    c.header('X-Request-Id',requestId);
    c.header('Cache-Control','no-store');
    await next();
    log({requestId,method:c.req.method,route:c.req.routePath,status:c.res.status,elapsedMs:Date.now()-started});
  });
  app.onError((error,c) => {
    if (error instanceof IdentityProviderError) {
      log({requestId:c.get('requestId'),event:'identity_provider_unavailable',reason:error.reason,status:error.status});
      return c.json({error:'identity_provider_unavailable',requestId:c.get('requestId')},503);
    }
    const cause = error.cause;
    const code = cause && typeof cause === 'object' && 'code' in cause &&
      typeof cause.code === 'string' && /^[0-9A-Z]{5}$/.test(cause.code) ? cause.code : undefined;
    log({requestId:c.get('requestId'),event:'request_failed',databaseCode:code});
    return c.json({error:'service_unavailable',requestId:c.get('requestId')},503);
  });
  app.notFound(c => c.json({error:'not_found'},404));
  app.get('/health',c => c.json({status:'ok'}));
  app.get('/ready',async c => {
    return await db(c.env).ready() ? c.json({status:'ready',syncProtocol:2}) : c.json({status:'unavailable'},503);
  });

  app.get('/monitor/summary', async c => {
    const result = await observe(c.env, c.req.header('authorization'), () => db(c.env).ready());
    if (result.code === 429) c.header('Retry-After', '60');
    return c.json(result.body, result.code);
  });

  app.use('/v1/*', bodyLimit({maxSize:512_000,onError:c=>c.json({error:'body_too_large'},413)}));
  app.use('/v1/*', async (c,next) => { c.set('db',db(c.env)); await next(); });

  app.post('/v1/auth/code',async c => {
    const value = await parseBody(c.req.raw,emailRequest);
    if (!value) return c.json({error:'invalid_request'},400);
    const secret = c.env.RATE_KEY;
    if (!secret) return c.json({error:'auth_unavailable'},503);
    const database = c.get('db');
    const ip = await fingerprint(secret,c.req.header('CF-Connecting-IP') ?? 'unknown');
    const email = await fingerprint(secret,value.email);
    if (!(await database.rate('auth:ip:'+ip,12,600)) || !(await database.rate('code:'+email,4,600))) {
      return c.json({error:'rate_limited'},429,{'Retry-After':'600'});
    }
    if (!(await identity(c.env).requestCode(value.email))) return c.json({error:'code_unavailable'},503);
    return c.json({status:'accepted'},202);
  });

  app.post('/v1/auth/session',async c => {
    const value = await parseBody(c.req.raw,verifyRequest);
    if (!value) return c.json({error:'invalid_request'},400);
    const secret = c.env.RATE_KEY;
    if (!secret) return c.json({error:'auth_unavailable'},503);
    const database = c.get('db');
    const ip = await fingerprint(secret,c.req.header('CF-Connecting-IP') ?? 'unknown');
    const email = await fingerprint(secret,value.email);
    if (!(await database.rate('verify:ip:'+ip,24,600)) || !(await database.rate('verify:'+email,8,600))) {
      return c.json({error:'rate_limited'},429,{'Retry-After':'600'});
    }
    const subject = await identity(c.env).verify(value.email,value.otp);
    if (!subject) return c.json({error:'invalid_code'},401);
    const token = hex(crypto.getRandomValues(new Uint8Array(32)));
    const userId = await database.createSession(subject,value.deviceId,value.deviceName,await digest(token));
    return c.json({token,userId,deviceId:value.deviceId,expiresIn:2592000},201);
  });

  const authorized = new Hono<AppEnv>();
  authorized.use('*',async (c,next) => {
    const token = c.req.header('Authorization')?.match(/^Bearer ([a-f0-9]{64})$/)?.[1];
    if (!token) return c.json({error:'unauthorized'},401);
    const database = c.get('db');
    const session = await database.authenticate(await digest(token));
    if (!session) return c.json({error:'unauthorized'},401);
    if (!(await database.rate('device:'+session.user_id+':'+session.id,120,60))) {
      return c.json({error:'rate_limited'},429,{'Retry-After':'60'});
    }
    c.set('session',session);
    await next();
  });
  authorized.get('/devices',async c => c.json({
    devices:await c.get('db').devices(c.get('session').user_id),
  }));
  authorized.delete('/devices/:id',async c => {
    const device = uuid.safeParse(c.req.param('id'));
    if (!device.success) return c.json({error:'invalid_request'},400);
    await c.get('db').revoke(c.get('session').user_id,device.data);
    return c.body(null,204);
  });
  authorized.post('/sync/push',async c => {
    const input = await parseBody(c.req.raw,pushRequest);
    if (!input) return c.json({error:'invalid_request'},400);
    const session = c.get('session');
    const results = await c.get('db').push(session.user_id,session.id,input.mutations);
    return c.json({results});
  });
  authorized.get('/sync/pull',async c => {
    const after = cursor.safeParse(c.req.query('cursor') ?? '0');
    const page = z.coerce.number().int().min(1).max(100).safeParse(c.req.query('limit') ?? 100);
    if (!after.success || !page.success) return c.json({error:'invalid_request'},400);
    const session = c.get('session');
    const events = await c.get('db').pull(session.user_id,session.id,after.data,page.data+1);
    const hasMore = events.length > page.data;
    const selected = events.slice(0,page.data);
    return c.json({events:selected,cursor:selected.at(-1)?.cursor ?? after.data,hasMore});
  });
  app.route('/v1',authorized);
  return app;
}

export default createApp();
