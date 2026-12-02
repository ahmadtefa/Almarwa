import { Body, Controller, Get, Param, ParseIntPipe, Post, Query, Req } from '@nestjs/common';
import { StockService } from './stock.service';
import { Need } from '../auth/guard';

@Controller('stock')
export class StockController {
  constructor(private s: StockService) {}
  @Need('stock_receive') @Post('receive') receive(@Body() b: any, @Req() r: any) { return this.s.receive(b.itemId, b.qty, r.user.sub, b.costPiasters, b.expiryDate); }
  @Need('reports') @Get('expiring') expiring(@Query('days') days?: string) { return this.s.expiring(days ? Number(days) : 30); }
  @Need('stock_count') @Post('count') count(@Body() b: any, @Req() r: any) { return this.s.count(b.itemId, b.counted, r.user.sub, b.note); }
  @Need('stock_count') @Post('count-many') countMany(@Body() b: any, @Req() r: any) { return this.s.countMany(r.user.sub, b.counts, b.note, r.user.perms.includes('cost')); }
  @Need('stock_writeoff') @Post('write-off') wo(@Body() b: any, @Req() r: any) { return this.s.writeOff(b.itemId, b.qty, b.reason, r.user.sub); }
  @Get('low') low() { return this.s.lowStock(); }
  @Get('history/:id') hist(@Param('id', ParseIntPipe) id: number) { return this.s.history(id); }
}
