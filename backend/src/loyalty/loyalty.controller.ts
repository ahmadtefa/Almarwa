import { Body, Controller, Get, Param, ParseIntPipe, Post, Put, Query, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { Need, NeedAny } from '../auth/guard';
import { LoyaltyService } from './loyalty.service';

/** The loyalty trigger: a number accumulates, tiers are set once, and crossing one raises a notification. No discount is applied at the till. */
@Controller('loyalty')
export class LoyaltyController {
  constructor(private s: LoyaltyService, private db: PrismaService) {}

  @NeedAny('sell', 'reports') @Get('tiers') tiers() { return this.s.tiers(); }

  @Need('settings') @Put('tiers') save(@Body() b: any) { return this.s.saveTiers(b?.tiers); }

  @NeedAny('sell', 'reports') @Get('phones') phones() { return this.s.phones(); }

  @NeedAny('sell', 'reports') @Get('phone/:phone') summary(@Param('phone') phone: string) { return this.s.summary(phone); }

  @Need('reports') @Post('reset') reset(@Body() b: any, @Req() r: any) { return this.s.reset(b?.phone, r.user.sub, b?.note); }

  /** Open tier crossings for التنبيهات, with the customer's name when we know it. */
  @NeedAny('sell', 'reports') @Get('events') async events(@Query('all') all?: string) {
    const rows = await this.db.loyaltyEvent.findMany({ where: all === '1' ? {} : { seenAt: null }, orderBy: { at: 'desc' }, take: 200 });
    const out = [];
    for (const e of rows) {
      const party = await this.db.party.findFirst({ where: { phone: e.phone, kind: 'CUSTOMER' }, select: { name: true } });
      out.push({ id: e.id, phone: e.phone, name: party?.name ?? null, tierName: e.tierName, totalPiasters: e.totalPiasters, at: e.at, seenAt: e.seenAt });
    }
    return out;
  }

  @NeedAny('sell', 'reports') @Post('events/:id/seen') async seen(@Param('id', ParseIntPipe) id: number) {
    await this.db.loyaltyEvent.updateMany({ where: { id, seenAt: null }, data: { seenAt: new Date() } });
    return { ok: true };
  }
}
