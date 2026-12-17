import { Body, Controller, Get, Param, ParseIntPipe, Post, Query, Req } from '@nestjs/common';
import { PurchasesService } from './purchases.service';
import { Need } from '../auth/guard';
import { fail } from '../common/errors';

const d10 = (v?: string) => (v ? Number(String(v).replace(/^0+(?=\d)/, '')) : undefined); // search accepts 0000000042 and 42
function dayRange(from?: string, to?: string) {
  const ok = (v?: string) => !v || /^\d{4}-\d{2}-\d{2}$/.test(v);
  if (!ok(from) || !ok(to)) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم (سنة-شهر-يوم).');
  return { from: from ? new Date(`${from}T00:00:00`) : undefined, to: to ? new Date(new Date(`${to}T00:00:00`).getTime() + 86400000) : undefined };
}

@Controller('purchases')
export class PurchasesController {
  constructor(private s: PurchasesService) {}

  /** قبل الحفظ: ملخص «كام صنف سعره هيتغير» بعد الاستلام. */
  @Need('purchase') @Post('price-preview') pricePreview(@Body() b: any) { return this.s.pricePreview(b); }
  @Need('purchase') @Post() create(@Body() b: any, @Req() r: any) { return this.s.create(r.user.sub, b); }
  @Need('purchase') @Post(':number/return') ret(@Param('number', ParseIntPipe) n: number, @Body() b: any, @Req() r: any) { return this.s.returnPurchase(r.user.sub, n, b ?? {}); }
  @Need('void_inv') @Post(':number/void') void(@Param('number', ParseIntPipe) n: number, @Body() b: any, @Req() r: any) { return this.s.void(r.user.sub, n, b?.reason); }
  @Need('purchase') @Get() list(@Query('from') from?: string, @Query('to') to?: string, @Query('number') number?: string, @Query('itemId') itemId?: string, @Query('supplierId') supplierId?: string, @Query('limit') limit?: string) {
    const { from: f, to: t } = dayRange(from, to);
    return this.s.list({ from: f, to: t, number: d10(number), itemId: itemId ? Number(itemId) : undefined, supplierId: supplierId ? Number(supplierId) : undefined, limit: limit ? Number(limit) : undefined });
  }
  @Need('purchase') @Get(':number') get(@Param('number', ParseIntPipe) n: number) { return this.s.byNumber(n); }
}
