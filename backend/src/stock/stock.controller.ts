import { Body, Controller, Get, Param, ParseIntPipe, Post, Query, Req } from '@nestjs/common';
import { StockService } from './stock.service';
import { Need } from '../auth/guard';
import { PrismaService } from '../prisma.service';
import { KayanService } from '../kayan/kayan.service';

@Controller('stock')
export class StockController {
  constructor(private s: StockService, private db: PrismaService, private kayan: KayanService) {}
  @Need('stock_receive') @Post('receive') receive(@Body() b: any, @Req() r: any) { return this.s.receive(b.itemId, b.qty, r.user.sub, b.costPiasters, b.expiryDate); }
  @Need('reports') @Get('expiring') expiring(@Query('days') days?: string) { return this.s.expiring(days ? Number(days) : 30); }
  /// A count at the till is also the office's business while paired: it is sent
  /// as a count document a manager posts there (1068 v5, 2.4). Standalone, this
  /// is the local count it always was.
  @Need('stock_count') @Post('count') async count(@Body() b: any, @Req() r: any) {
    const before = await this.db.item.findFirst({ where: { id: Number(b.itemId) }, select: { stock: true } });
    const out = await this.s.count(b.itemId, b.counted, r.user.sub, b.note);
    await this.kayan.enqueueCount([{ itemId: Number(b.itemId), counted: Number(b.counted), before: before?.stock ?? 0 }], b.note);
    return out;
  }
  @Need('stock_count') @Post('count-many') async countMany(@Body() b: any, @Req() r: any) {
    const ids = (Array.isArray(b?.counts) ? b.counts : []).map((c: any) => Number(c?.itemId)).filter((n: number) => Number.isInteger(n));
    const before = new Map<number, number>((await this.db.item.findMany({ where: { id: { in: ids } }, select: { id: true, stock: true } })).map((i: any) => [i.id, i.stock]));
    const out = await this.s.countMany(r.user.sub, b.counts, b.note, r.user.perms.includes('cost'));
    await this.kayan.enqueueCount(
      (Array.isArray(b?.counts) ? b.counts : []).map((c: any) => ({ itemId: Number(c?.itemId), counted: Number(c?.counted), before: before.get(Number(c?.itemId)) ?? 0 })),
      b.note,
    );
    return out;
  }
  @Need('stock_writeoff') @Post('write-off') wo(@Body() b: any, @Req() r: any) { return this.s.writeOff(b.itemId, b.qty, b.reason, r.user.sub); }
  @Get('low') low() { return this.s.lowStock(); }
  @Get('history/:id') hist(@Param('id', ParseIntPipe) id: number) { return this.s.history(id); }
}
