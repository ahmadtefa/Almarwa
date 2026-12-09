import { fail } from '../common/errors';
import { Body, Controller, Get, Param, ParseIntPipe, Post, Query, Req } from '@nestjs/common';
import { SalesService } from './sales.service';
import { ShiftsService } from '../shifts/shifts.service';
import { DrawerService } from '../shifts/drawer.service';
import { Need } from '../auth/guard';

@Controller()
export class SalesController {
  constructor(private s: SalesService, private sh: ShiftsService, private dr: DrawerService) {}
  @Need('sell') @Post('sales') create(@Body() b: any, @Req() r: any) { return this.s.create(r.user.sub, b); }
  @Need('return') @Post('sales/:number/return') ret(@Param('number', ParseIntPipe) n: number, @Body() b: any, @Req() r: any) { return this.s.returnSale(r.user.sub, r.user.perms.includes('return_unlimited'), n, b ?? {}); }
  @Need('shifts_all') @Get('sales/recent') recent(@Query('limit') l?: string) { return this.s.recent(Number(l) || 30); }
  @Need('void_inv') @Post('sales/:number/void') void(@Param('number', ParseIntPipe) n: number, @Body() b: any, @Req() r: any) { return this.s.void(r.user.sub, n, b?.reason); }
  @Need('reports') @Get('sales') list(@Query('from') from?: string, @Query('to') to?: string, @Query('number') number?: string, @Query('itemId') itemId?: string, @Query('customer') customer?: string, @Query('amount') amount?: string, @Query('limit') limit?: string) {
    const ok = (v?: string) => !v || /^\d{4}-\d{2}-\d{2}$/.test(v);
    if (!ok(from) || !ok(to)) fail('التاريخ غير صحيح.', 'اختار التاريخ من التقويم (سنة-شهر-يوم).');
    return this.s.list({ from: from ? new Date(`${from}T00:00:00`) : undefined, to: to ? new Date(new Date(`${to}T00:00:00`).getTime() + 86400000) : undefined,
      number: number ? Number(String(number).replace(/^0+(?=\d)/, '')) : undefined, itemId: itemId ? Number(itemId) : undefined,
      customer: customer?.trim() || undefined, amountPiasters: amount ? Math.round(Number(amount) * 100) : undefined, limit: limit ? Number(limit) : undefined });
  }
  @Get('sales/mine/last') mine(@Req() r: any) { return this.s.lastOf(r.user.sub); }
  // before the number route: the returns screen asks for a day of receipts, not one receipt
  @Need('return') @Get('sales/for-return') forReturn(@Query('date') date?: string, @Query('number') number?: string) { return this.s.forReturn(date, number ? Number(number) : undefined); }
  @Get('sales/:number') get(@Param('number', ParseIntPipe) n: number) { return this.s.byNumber(n); }
  @Get('shift') cur(@Req() r: any) { return this.sh.current(r.user.sub); }
  /** The cashier's own open shift: totals and what the drawer should hold (unless the owner turned this off in Settings). */
  @Get('shift/summary') async summary(@Req() r: any) {
    const s = await this.sh.current(r.user.sub);
    if (!s) return null;
    if (!r.user.perms.includes('shifts_all') && !(await this.sh.cashierSeesDrawer()))
      fail('صاحب المحل قافل عرض مبلغ الدرج للكاشير.', 'اعدّ الدرج واقفل الوردية. صاحب المحل يقدر يفتح الخيار من الإعدادات.', 403);
    return this.sh.summary(s.id);
  }
  @Need('sell') @Post('shift/open') open(@Body() b: any, @Req() r: any) { return this.sh.open(r.user.sub, b.floatPiasters ?? 0); }
  @Post('shift/close') close(@Body() b: any, @Req() r: any) { return this.sh.close(r.user.sub, b.countedPiasters, !r.user.perms.includes('shifts_all')); }
  /** إيداع / سحب من الدرج (مدير أو صاحب المحل) على وردية الشخص المفتوحة. */
  @Need('shifts_all') @Post('shift/drawer') drawerMove(@Body() b: any, @Req() r: any) { return this.sh.move(r.user.sub, b.kind, b.amountPiasters, b.reason); }
  @Need('shifts_all') @Get('shift/drawer') async drawerMoves(@Req() r: any) { const s = await this.sh.current(r.user.sub); return s ? this.sh.moves(s.id) : []; }
  /** فتح الدرج: يدوي لمن عنده shifts_all، أو تلقائي بعد بيع نقدي لو صاحب المحل فعّله. */
  @Need('sell') @Post('drawer/open') async drawerOpen(@Body() b: any, @Req() r: any) {
    const auto = b?.auto === true;
    if (!auto && !r.user.perms.includes('shifts_all')) fail('فتح الدرج لصاحب المحل أو المدير.', 'اطلب منه يفتحه، أو فعّل «افتح الدرج بعد البيع النقدي» من الإعدادات.', 403);
    return this.dr.open(auto);
  }
  @Need('shifts_all') @Get('shifts/open') openShifts() { return this.sh.openShifts(); }
  @Need('shifts_all') @Post('shifts/:id/close') closeOther(@Param('id', ParseIntPipe) id: number, @Body() b: any) { return this.sh.closeById(id, b.countedPiasters, false); }
}
