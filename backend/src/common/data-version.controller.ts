import { Controller, Get } from '@nestjs/common';
import { PrismaService } from '../prisma.service';

/**
 * A cheap stamp of the shop's data. The till asks for it every few seconds and reloads the screens it
 * shows when the stamp changes, so a price or a balance the office changed appears on the till without
 * the cashier doing anything. It carries no shop data: a few counts, sums and timestamps.
 */
@Controller()
export class DataVersionController {
  constructor(private db: PrismaService) {}

  @Get('data-version')
  async version() {
    const [items, moves, kayan] = await Promise.all([
      this.db.item.aggregate({ _count: { _all: true }, _sum: { pricePiasters: true, stock: true }, _max: { id: true } }),
      this.db.stockMove.aggregate({ _count: { _all: true }, _max: { id: true, at: true } }),
      this.db.setting.findUnique({ where: { key: 'kayanLastRefresh' } }),
    ]);
    return { v: [
      items._count._all,
      items._sum.pricePiasters ?? 0,
      items._sum.stock ?? 0,
      items._max.id ?? 0,
      moves._count._all,
      moves._max.id ?? 0,
      moves._max.at?.getTime() ?? 0,
      kayan?.value ?? '',
    ].join('-') };
  }
}
