import { Controller, Get, Query } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { OwnerOnly } from '../auth/guard';

@Controller('reports')
export class ReportsController {
  constructor(private db: PrismaService) {}
  @OwnerOnly() @Get('daily') async daily(@Query('date') date?: string) {
    const d = date ?? new Date().toISOString().slice(0, 10);
    const from = new Date(`${d}T00:00:00.000Z`), to = new Date(from.getTime() + 86400000);
    const s = await this.db.sale.aggregate({ where: { at: { gte: from, lt: to }, status: 'POSTED' },
      _sum: { totalPiasters: true, cashPiasters: true, cardPiasters: true }, _count: true });
    const p = await this.db.$queryRaw<{ profit: bigint | null }[]>`
      SELECT SUM((l."unitPricePiasters" - l."unitCostPiasters") * l.qty - l."lineDiscountPiasters") AS profit
      FROM "SaleLine" l JOIN "Sale" s ON s.id = l."saleId" WHERE s.at >= ${from} AND s.at < ${to} AND s.status = 'POSTED'`;
    return { date: d, count: s._count, totalPiasters: s._sum.totalPiasters ?? 0, cashPiasters: s._sum.cashPiasters ?? 0,
      cardPiasters: s._sum.cardPiasters ?? 0, profitEstimatePiasters: Number(p[0]?.profit ?? 0) };
  }
  @OwnerOnly() @Get('stock-value') async stockValue() {
    const r = await this.db.$queryRaw<{ v: bigint | null }[]>`SELECT SUM(stock * "costPiasters") AS v FROM "Item" WHERE active`;
    return { stockValueAtCostPiasters: Number(r[0]?.v ?? 0) };
  }
}
