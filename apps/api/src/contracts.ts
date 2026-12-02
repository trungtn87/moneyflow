import { z } from 'zod';

export const uuid = z.string().uuid();
const safeText = (max: number) => z.string().max(max);
const name = z.string().trim().min(1).max(120);
const revision = z.number().int().positive().max(2147483646);
const day = z.iso.date();
const instant = z.iso.datetime({ precision: null }).or(z.iso.datetime({ offset: true }));
const money = z.number().int().min(0).max(100_000_000_000_000);
const flag = z.union([z.literal(0),z.literal(1)]);
const kind = z.enum(['cash','bank','wallet','savings','investment','custom','card','receivable',
  'payable','asset','income','expense','equity']);
const operation = z.enum(['expense','income','transfer','borrow','repay','borrowingInterest',
  'lend','collect','lendingInterest','refund','adjustment','payCard','buyAsset','sellAsset','revalue','opening']);
const book = z.strictObject({id:uuid,name,created_at:instant});
const account = z.strictObject({
  id:uuid,book_id:uuid,name,kind,color:z.string().regex(/^#[a-fA-F0-9]{6}$/),
  icon:safeText(64),position:z.number().int().nonnegative().max(1_000_000),archived:flag,revision,
});
const posting = z.strictObject({account_id:uuid,debit:money,credit:money})
  .refine(line => (line.debit > 0) !== (line.credit > 0));
const postingDocument = z.strictObject({
  id:uuid,book_id:uuid,operation,business_date:day,created_at:instant,
  note:safeText(2000),amount:money.min(1),source_id:uuid,counterpart_id:uuid.nullable(),
  category:safeText(120),tags:safeText(2000),fixed:flag,reversal_of:uuid.nullable(),
  replaced_by:z.null(),revision:z.literal(1),occurrence:uuid.nullable(),input:safeText(10_000),
  entries:z.array(posting).min(2).max(100),
}).refine(document => {
  const sum = document.entries.reduce((total,line) => total + BigInt(line.debit) - BigInt(line.credit), 0n);
  try {
    const input = z.strictObject({
      amount:z.number().int().min(-100_000_000_000_000).max(100_000_000_000_000),
      splits:z.array(z.object({name,amount:money.min(1)})).max(90),fee:money,
      carryingValue:money.nullable(),assetUnits:money.min(1).optional(),
      debtDue:day.optional(),
      businessTime:z.string().regex(/^(?:[01][0-9]|2[0-3]):[0-5][0-9]$/).optional(),
      cardPlan:z.strictObject({periods:z.number().int().min(2).max(600),firstDue:day,
        annualBasisPoints:z.number().int().min(0).max(100000)}).optional(),
    }).safeParse(JSON.parse(document.input));
    return sum === 0n && input.success &&
      z.array(safeText(120)).max(40).safeParse(JSON.parse(document.tags)).success &&
      (input.data.assetUnits === undefined || ['buyAsset','sellAsset'].includes(document.operation)) &&
      (!input.data.cardPlan || (document.operation === 'expense' &&
        input.data.cardPlan.firstDue >= document.business_date));
  } catch {
    return false;
  }
});
const itemTypes = {
  account_details: z.object({
    name, due:z.union([day,z.literal('')]),note:safeText(2000),limit:money,
    statement_day:z.number().int().min(1).max(31),minimum:money,statement_balance:money,
    interest_bp:z.number().int().min(0).max(100000),installments:z.number().int().min(0).max(600),
    method:safeText(70),asset_type:safeText(70),quantity:safeText(80),
    loan: z.strictObject({
      mode:z.enum(['flexible','interestOnly','installment']),
      start:day,first_due:day,maturity:day,
      months:z.union([z.literal(1),z.literal(3),z.literal(12)]),
      anchor:z.number().int().min(1).max(31),
      basis:z.enum(['periodic','act365','act360']),
      flat:z.boolean(),bp:z.number().int().min(0).max(100000),
      period_interest:money.nullable(),
      custom_dates:z.array(day).max(600),
      rates:z.array(z.strictObject({effective:day,bp:z.number().int().min(0).max(100000)})).max(100),
    }).optional(),
    replaces_debt:uuid.optional(),
    closed_date:day.optional(),
    interest_notices:z.array(z.number().int().min(0).max(90)).max(3).optional(),
    maturity_notices:z.array(z.number().int().min(0).max(90)).max(3).optional(),
    actual_interest:z.record(day,money).optional(),
    locked_periods:z.record(day,z.strictObject({principal:money,interest:money})).optional(),
    past_periods:z.array(z.strictObject({due:day,principal:money,interest:money})).max(600).optional(),
  }),
  budget: z.object({name,target:money.min(1),monthly:z.boolean(),start:day,end:day,category:safeText(120)}),
  saving: z.object({name,target:money.min(1),due:z.union([day,z.literal('')]),source:uuid.nullable(),saved:money}),
  recurring: z.object({
    name,amount:money.min(1),start:day,enabled:z.boolean(),automatic:z.boolean(),
    automatic_from:day,frequency:z.enum(['day','week','month','quarter','year']),operation,
    category:safeText(120),source:uuid.nullable(),counterpart:uuid.nullable(),notice_days:z.number().int().min(0).max(90),
  }),
};
const item = z.strictObject({
  id:uuid,book_id:uuid,type:z.enum(['account_details','budget','saving','recurring']),
  data:safeText(100000),revision,
}).refine(value => {
  try {
    if (value.type !== 'account_details' && value.data.length > 10000) return false;
    return itemTypes[value.type].safeParse(JSON.parse(value.data)).success;
  } catch {
    return false;
  }
});
const edit = z.strictObject({
  id:uuid,book_id:uuid,replacement_id:uuid.nullable(),reversal:postingDocument,replacement:postingDocument.nullable(),
});
const envelope = {id:uuid,entityId:uuid,base:z.number().int().nonnegative().max(2147483646)};
const individualMutation = z.discriminatedUnion('entity',[
  z.strictObject({...envelope,entity:z.literal('book'),data:book}),
  z.strictObject({...envelope,entity:z.literal('account'),data:account}),
  z.strictObject({...envelope,entity:z.literal('transaction'),data:postingDocument}),
  z.strictObject({...envelope,entity:z.literal('item'),data:item}),
  z.strictObject({...envelope,entity:z.literal('revision'),data:edit}),
]);
const debtBatch = z.strictObject({
  ...envelope,base:z.literal(0),entity:z.literal('debt_batch'),
  data:z.strictObject({id:uuid,mutations:z.array(individualMutation).min(1).max(30)}),
});
export const mutation = z.union([individualMutation,debtBatch]);
export type Mutation = z.infer<typeof mutation>;
export const pushRequest = z.strictObject({mutations:z.array(mutation).min(1).max(100)});
export const cursor = z.string().regex(/^(0|[1-9][0-9]{0,18})$/).refine(value => BigInt(value) <= 9223372036854775807n);
export const emailRequest = z.strictObject({email:z.email().max(254).transform(value => value.toLowerCase())});
export const verifyRequest = emailRequest.extend({
  otp:z.string().regex(/^\d{6}$/),deviceId:uuid,deviceName:name,
});
