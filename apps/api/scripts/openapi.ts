import { writeFile } from 'node:fs/promises';
import { z } from 'zod';
import { emailRequest, mutation, pushRequest, verifyRequest } from '../src/contracts.ts';

const json = (schema:object) => ({'application/json':{schema}});
const ref = (name:string) => ({$ref:'#/components/schemas/'+name});
const schema = (value:z.ZodType) => {
  const {$schema: _,...result}=z.toJSONSchema(value,{io:'input'});
  return result;
};
const body = (name:string) => ({required:true,content:json(ref(name))});
const response = (description:string,type?:string) => ({description,...(type?{content:json(ref(type))}:{})});
const protectedEndpoint = [{deviceToken:[]}];
const common = {'400':response('Invalid request','Error'),'401':response('Missing or expired session','Error'),
  '429':response('Rate limited','Error'),'503':response('Service temporarily unavailable','Error')};
const document = {
  openapi:'3.1.0',info:{title:'MoneyFlow',version:'1.0.0'},
  servers:[{url:'https://moneyflow-api.trungtn87.workers.dev'}],
  paths:{
    '/health':{get:{summary:'Worker liveness',responses:{'200':response('OK','Status')}}},
    '/ready':{get:{summary:'Database readiness',responses:{'200':response('Ready for sync protocol 2','Readiness'),'503':response('Unavailable','Error')}}},
    '/v1/auth/code':{post:{summary:'Request email sign-in code',requestBody:body('EmailRequest'),
      responses:{'202':response('Accepted','Status'),...common}}},
    '/v1/auth/session':{post:{summary:'Verify code and issue a revocable device token',requestBody:body('VerifyRequest'),
      responses:{'201':response('Device session','Session'),...common}}},
    '/v1/devices':{get:{summary:'List devices for the signed-in user',security:protectedEndpoint,
      responses:{'200':response('Devices','Devices'),...common}}},
    '/v1/devices/{id}':{delete:{summary:'Revoke the named device belonging to the signed-in user',security:protectedEndpoint,
      parameters:[{in:'path',name:'id',required:true,schema:{type:'string',format:'uuid'}}],
      responses:{'204':response('Revocation processed'),...common}}},
    '/v1/sync/push':{post:{summary:'Apply a batch until the first conflict or invalid mutation',security:protectedEndpoint,
      requestBody:body('PushRequest'),responses:{'200':response('Per-mutation acknowledgements','PushResponse'),
        '413':response('Request too large','Error'),...common}}},
    '/v1/sync/pull':{get:{summary:'Read the authenticated user change stream after a cursor',security:protectedEndpoint,
      parameters:[
        {in:'query',name:'cursor',schema:{type:'string',pattern:'^(0|[1-9][0-9]{0,18})$',default:'0'}},
        {in:'query',name:'limit',schema:{type:'integer',minimum:1,maximum:100,default:100}},
      ],responses:{'200':response('Ordered change page','PullResponse'),...common}}},
  },
  components:{
    securitySchemes:{deviceToken:{type:'http',scheme:'bearer'}},
    schemas:{
      EmailRequest:schema(emailRequest),VerifyRequest:schema(verifyRequest),
      Mutation:schema(mutation),
      PushRequest:{...schema(pushRequest), properties:{
        mutations:{type:'array',minItems:1,maxItems:100,items:ref('Mutation')},
      }},
      Readiness:{type:'object',required:['status','syncProtocol'],properties:{
        status:{type:'string',const:'ready'},syncProtocol:{type:'integer',const:2},
      }},
      Status:{type:'object',required:['status'],properties:{status:{type:'string'}}},
      Error:{type:'object',required:['error'],properties:{error:{type:'string'},requestId:{type:'string'}}},
      Session:{type:'object',required:['token','userId','deviceId','expiresIn'],properties:{
        token:{type:'string',pattern:'^[a-f0-9]{64}$'},userId:{type:'string',format:'uuid'},
        deviceId:{type:'string',format:'uuid'},expiresIn:{type:'integer',const:2592000},
      }},
      Devices:{type:'object',required:['devices'],properties:{devices:{type:'array',items:{
        type:'object',required:['id','name','expires_at','last_seen_at','revoked_at'],properties:{
          id:{type:'string',format:'uuid'},name:{type:'string'},expires_at:{type:'string',format:'date-time'},
          last_seen_at:{type:'string',format:'date-time'},revoked_at:{type:['string','null'],format:'date-time'},
        },
      }}}},
      PushResponse:{type:'object',required:['results'],properties:{results:{type:'array',items:{
        type:'object',required:['id','status'],properties:{
          id:{type:'string',format:'uuid'},status:{enum:['accepted','conflict','invalid']},
          cursor:{type:'string'},current:{},revision:{type:'integer'},
        },
      }}}},
      PullResponse:{type:'object',required:['events','cursor','hasMore'],properties:{
        cursor:{type:'string'},hasMore:{type:'boolean'},events:{type:'array',items:{
          type:'object',required:['cursor','mutation'],properties:{cursor:{type:'string'},mutation:ref('Mutation')},
        }},
      }},
    },
  },
};
await writeFile(new URL('../../../packages/contracts/openapi.json',import.meta.url),JSON.stringify(document,null,2)+'\n');
