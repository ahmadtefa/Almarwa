import { CallHandler, ExecutionContext, Injectable, NestInterceptor } from '@nestjs/common';
import { map } from 'rxjs';

/** Keys a cashier must never receive: purchase cost, profit and margin (any spelling we use). */
const SECRET = /^(cost|unitCost|.*Cost.*|.*cost.*|profit.*|.*Profit.*|margin.*|.*Margin.*)$/;

export function stripCost(v: any): any {
  if (Array.isArray(v)) return v.map(stripCost);
  if (v && typeof v === 'object' && Object.getPrototypeOf(v) === Object.prototype) {
    const o: any = {};
    for (const k of Object.keys(v)) if (!SECRET.test(k)) o[k] = stripCost(v[k]);
    return o;
  }
  return v;
}

/** Server-side rule: cashiers see sell prices and quantities, never cost, profit or margin. Applies to every response, so no screen, export or detail view can leak it. */
@Injectable()
export class HideCostInterceptor implements NestInterceptor {
  intercept(ctx: ExecutionContext, next: CallHandler) {
    const role = ctx.switchToHttp().getRequest()?.user?.role;
    return next.handle().pipe(map(body => (role === 'CASHIER' ? stripCost(body) : body)));
  }
}
