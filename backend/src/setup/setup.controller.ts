import { Body, Controller, Get, Post, Put } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { AllowMustChange, OwnerOnly } from '../auth/guard';
import { fail } from '../common/errors';

/**
 * The first hour of a new shop: the wizard on the app side asks these three questions,
 * and the shop is only "set up" once it has a real password, its own name, and at least
 * one item - an empty program is what makes a new owner think the program is weak.
 */
@Controller('setup')
export class SetupController {
  constructor(private db: PrismaService) {}

  private async flag(key: string) {
    return (await this.db.setting.findUnique({ where: { key } }))?.value === '1';
  }

  /**
   * How many items the shop has, asked the way the wizard asks it.
   *
   * The wizard runs before the app has chosen an activity, and /setup is an open
   * route, so the request carries none: a scoped `item.count` threw "no open
   * activity" and the first shop could never finish its setup. The question is
   * about the installation, not one branch, so it is counted as a whole - the
   * one place that reads shop rows without an activity, and only to count them.
   */
  private async itemsCount(): Promise<number> {
    const rows = await this.db.$queryRaw<Array<{ count: number }>>`SELECT count(*)::int AS count FROM "Item" WHERE "active" = true`;
    return Number(rows[0]?.count ?? 0);
  }

  /** The owner's own reading of the wizard's three steps. Not public: whether a shop still has the
   *  shipped password is not something an unauthenticated caller should be able to learn. */
  @OwnerOnly() @AllowMustChange() @Get('status') async status() {
    const [done, items, owner] = await Promise.all([
      this.flag('setupDone'),
      this.itemsCount(),
      this.db.user.findFirst({ where: { role: 'OWNER' }, orderBy: { id: 'asc' }, select: { mustChangePassword: true, fullName: true } }),
    ]);
    const shop = (await this.db.setting.findUnique({ where: { key: 'shopName' } }))?.value ?? null;
    return { setupDone: done, itemsCount: items, ownerMustChangePassword: owner?.mustChangePassword ?? false, shopName: shop };
  }

  /** Shop name, address and phone: written as the same settings keys the receipts already read. */
  @OwnerOnly() @Put('shop') async shop(@Body() b: Record<string, string>) {
    const name = String(b?.shopName ?? '').trim();
    if (name.length < 2) fail('اسم المحل قصير.', 'اكتب اسم المحل زي ما تحب يطلع على الفاتورة (حرفين على الأقل).');
    const vals: Record<string, string> = { shopName: name.slice(0, 60), shopAddress: String(b?.shopAddress ?? '').trim().slice(0, 120), shopPhone: String(b?.shopPhone ?? '').trim().slice(0, 30) };
    for (const [key, value] of Object.entries(vals))
      await this.db.setting.upsert({ where: { key }, create: { key, value }, update: { value } });
    return { ok: true, ...vals };
  }

  /** Closing the wizard: refused while the shop still has no items, with what to do instead. */
  @OwnerOnly() @Post('finish') async finish() {
    const items = await this.itemsCount();
    if (items === 0)
      fail('لسه مفيش أصناف في البرنامج.', 'استورد ملف الأصناف أو أضف أول صنف، وبعدين اقفل الإعداد.');
    const owner = await this.db.user.findFirst({ where: { role: 'OWNER' }, orderBy: { id: 'asc' }, select: { mustChangePassword: true } });
    if (owner?.mustChangePassword)
      fail('كلمة مرور صاحب المحل لسه الافتراضية.', 'اكتب كلمة مرور جديدة لصاحب المحل قبل ما تقفل الإعداد.');
    await this.db.setting.upsert({ where: { key: 'setupDone' }, create: { key: 'setupDone', value: '1' }, update: { value: '1' } });
    return { ok: true, itemsCount: items };
  }
}
