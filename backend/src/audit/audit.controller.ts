import { Controller, Get, Query } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { Need } from '../auth/guard';

/** «سجل العمليات»: read-only, owner only. Rows are written by the services that own each action. */
@Need('owner')
@Controller('audit')
export class AuditController {
  constructor(private db: PrismaService) {}

  @Get() async list(@Query('userId') userId?: string, @Query('from') from?: string, @Query('to') to?: string, @Query('action') action?: string) {
    const day = (s: string) => /^\d{4}-\d{2}-\d{2}$/.test(s);
    return this.db.auditLog.findMany({
      where: {
        ...(userId ? { userId: Number(userId) } : {}),
        ...(action ? { action } : {}),
        ...(from && day(from) || to && day(to) ? { at: { ...(from && day(from) ? { gte: new Date(`${from}T00:00:00`) } : {}), ...(to && day(to) ? { lt: new Date(`${to}T23:59:59.999`) } : {}) } } : {}),
      },
      orderBy: { id: 'desc' }, take: 500,
    });
  }
}
