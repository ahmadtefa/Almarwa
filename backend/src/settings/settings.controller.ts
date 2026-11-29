import { Body, Controller, Get, Put } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { OwnerOnly } from '../auth/guard';
import { fail } from '../common/errors';

const DEFAULTS: Record<string, string> = { shopName: 'المحل', receiptFooter: 'شكراً لزيارتكم', maxDiscountPct: '10' };

@Controller('settings')
export class SettingsController {
  constructor(private db: PrismaService) {}
  @Get() async get() {
    const rows = await this.db.setting.findMany({ where: { key: { in: Object.keys(DEFAULTS) } } });
    const out = { ...DEFAULTS };
    for (const r of rows) out[r.key] = r.value;
    return out;
  }
  @OwnerOnly() @Put() async put(@Body() b: Record<string, string>) {
    const pct = b.maxDiscountPct;
    if (pct !== undefined && !(Number.isInteger(Number(pct)) && Number(pct) >= 0 && Number(pct) <= 100))
      fail('نسبة الخصم المسموحة غير صحيحة.', 'اكتب رقم صحيح من 0 إلى 100.');
    for (const k of Object.keys(DEFAULTS))
      if (b[k] !== undefined) await this.db.setting.upsert({ where: { key: k }, create: { key: k, value: String(b[k]) }, update: { value: String(b[k]) } });
    return this.get();
  }
}
