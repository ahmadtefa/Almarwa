import { Injectable, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { PrismaClient } from '@prisma/client';
import { NoActivityError, activityIdOrNull } from './common/activity-context';

/** Models that hold shop data: every query on them must name an activity. */
const SCOPED = new Set([
  'category', 'item', 'itemImage', 'stockMove', 'shift', 'sale', 'loyaltyEvent', 'loyaltyReset', 'drawerMove', 'itemPriceLog',
  'saleLine', 'saleReturn', 'saleReturnLine', 'stockAlert', 'stockBatch', 'purchase', 'purchaseLine',
  'purchaseReturn', 'purchaseReturnLine', 'expenseCategory', 'expense', 'itemUnit', 'party', 'partyEntry', 'auditLog',
  // الخزنة والبنك والتحويلات: من غير السطر ده شاشة الخزنة بتوريه حسابات كل الأنشطة
  'moneyAccount', 'accountMove', 'accountTransfer',
  // التقسيط والجرد واسم/لوجو القسم: نفس الحكاية، الكاشير في نشاط كان بيشوف خطط وجرد نشاط تاني
  'installmentPlan', 'installment', 'stocktake', 'stocktakeLine', 'activityBrand', 'itemPriceTier',
]);

const READS = new Set(['findMany', 'findFirst', 'findFirstOrThrow', 'findUnique', 'findUniqueOrThrow', 'count', 'aggregate', 'groupBy']);
const WRITES_ONE = new Set(['update', 'delete', 'upsert', 'updateMany', 'deleteMany']);

/** Puts the request's activity on one query. A query with no activity throws instead of guessing activity 1. */
function scopeArgs(operation: string, args: any): any {
  const id = activityIdOrNull();
  if (!id) throw new NoActivityError();
  const a = args ?? {};
  if (operation === 'create') return { ...a, data: { ...a.data, activityId: id } };
  if (operation === 'createMany' || operation === 'createManyAndReturn') {
    const rows = Array.isArray(a.data) ? a.data : [a.data];
    return { ...a, data: rows.map((r: any) => ({ ...r, activityId: id })) };
  }
  if (operation === 'upsert') return { ...a, where: { ...a.where, activityId: id }, create: { ...a.create, activityId: id } };
  if (READS.has(operation) || WRITES_ONE.has(operation)) return { ...a, where: { ...(a.where ?? {}), activityId: id } };
  return a;
}

/** A table of one model, with every call scoped to the activity of the request being handled. */
function scopedDelegate(delegate: any, model: string): any {
  return new Proxy(delegate, {
    get(target, prop) {
      const value = Reflect.get(target, prop, target);
      if (typeof value !== 'function' || typeof prop !== 'string') return value;
      if (!READS.has(prop) && !WRITES_ONE.has(prop) && !['create', 'createMany', 'createManyAndReturn', 'upsert', 'fields'].includes(prop)) return value.bind(target);
      if (prop === 'fields') return value;
      return (args?: any) => value.call(target, scopeArgs(prop, args));
    },
  });
}

function scopedClient(client: any): any {
  return new Proxy(client, {
    get(target, prop) {
      const value = Reflect.get(target, prop, target);
      if (typeof prop === 'string' && SCOPED.has(prop)) return scopedDelegate(value, prop);
      if (prop === '$transaction') {
        return (arg: any, opts?: any) => {
          if (typeof arg !== 'function') return target.$transaction(arg, opts);
          return target.$transaction((tx: any) => arg(scopedClient(tx)), opts);
        };
      }
      return typeof value === 'function' ? value.bind(target) : value;
    },
  });
}

@Injectable()
export class PrismaService extends PrismaClient implements OnModuleInit, OnModuleDestroy {
  constructor() {
    super();
    // Every shop query goes through the activity of the current request. There is no fallback activity:
    // a query without one is refused, so two activities can never see or write each other's rows.
    return scopedClient(this);
  }

  async onModuleInit() { await this.$connect(); }

  /**
   * Closes the pool when the app stops. Without this every start of the server -
   * and every spec file, since they run one after another in a single process -
   * leaves its connections open until PostgreSQL refuses the next one with
   * "too many clients already".
   */
  async onModuleDestroy() { await this.$disconnect(); }
}
