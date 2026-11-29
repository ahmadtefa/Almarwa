import { Body, Controller, Get, Param, ParseIntPipe, Post, Req } from '@nestjs/common';
import { SalesService } from './sales.service';
import { ShiftsService } from '../shifts/shifts.service';

@Controller()
export class SalesController {
  constructor(private s: SalesService, private sh: ShiftsService) {}
  @Post('sales') create(@Body() b: any, @Req() r: any) { return this.s.create(r.user.sub, b); }
  @Post('sales/:number/return') ret(@Param('number', ParseIntPipe) n: number, @Req() r: any) { return this.s.returnSale(r.user.sub, n); }
  @Get('sales/:number') get(@Param('number', ParseIntPipe) n: number) { return this.s.byNumber(n); }
  @Get('shift') cur(@Req() r: any) { return this.sh.current(r.user.sub); }
  @Post('shift/open') open(@Body() b: any, @Req() r: any) { return this.sh.open(r.user.sub, b.floatPiasters ?? 0); }
  @Post('shift/close') close(@Body() b: any, @Req() r: any) { return this.sh.close(r.user.sub, b.countedPiasters); }
}
