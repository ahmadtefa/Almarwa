import { Body, Controller, Get, Param, ParseIntPipe, Post, Query, Req } from '@nestjs/common';
import { SalesService } from './sales.service';
import { ShiftsService } from '../shifts/shifts.service';
import { Need } from '../auth/guard';

@Controller()
export class SalesController {
  constructor(private s: SalesService, private sh: ShiftsService) {}
  @Need('sell') @Post('sales') create(@Body() b: any, @Req() r: any) { return this.s.create(r.user.sub, b); }
  @Need('return') @Post('sales/:number/return') ret(@Param('number', ParseIntPipe) n: number, @Body() b: any, @Req() r: any) { return this.s.returnSale(r.user.sub, r.user.perms.includes('return_unlimited'), n, b ?? {}); }
  @Need('shifts_all') @Get('sales/recent') recent(@Query('limit') l?: string) { return this.s.recent(Number(l) || 30); }
  @Get('sales/mine/last') mine(@Req() r: any) { return this.s.lastOf(r.user.sub); }
  @Get('sales/:number') get(@Param('number', ParseIntPipe) n: number) { return this.s.byNumber(n); }
  @Get('shift') cur(@Req() r: any) { return this.sh.current(r.user.sub); }
  @Need('sell') @Post('shift/open') open(@Body() b: any, @Req() r: any) { return this.sh.open(r.user.sub, b.floatPiasters ?? 0); }
  @Post('shift/close') close(@Body() b: any, @Req() r: any) { return this.sh.close(r.user.sub, b.countedPiasters, !r.user.perms.includes('shifts_all')); }
  @Need('shifts_all') @Get('shifts/open') openShifts() { return this.sh.openShifts(); }
  @Need('shifts_all') @Post('shifts/:id/close') closeOther(@Param('id', ParseIntPipe) id: number, @Body() b: any) { return this.sh.closeById(id, b.countedPiasters, false); }
}
