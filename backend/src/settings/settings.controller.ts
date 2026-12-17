import { Body, Controller, Delete, Get, Put } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { OwnerOnly, Public } from '../auth/guard';
import { fail } from '../common/errors';
import { SCALE_DEFAULTS, checkScaleSettings } from '../common/scale';
import { PRICE_DEFAULTS } from '../common/pricing';

// «مسجل في القيمة المضافة» (vatRegistered) decides whether tax is computed at all; the rate lives
// in vatPct so turning registration off and on again does not lose it. The cashier's discount
// ceiling is a mode plus one number: no limit (the default), a percentage, or a money amount.
const DEFAULTS: Record<string, string> = { shopName: 'المحل', receiptFooter: 'شكراً لزيارتكم', maxDiscountMode: 'NONE', maxDiscountPct: '10', maxDiscountAmountPiasters: '0', shopAddress: '', shopPhone: '', cashierReturnMaxPiasters: '50000', returnWindowHours: '24', cashierSeesDrawer: '1', drawerAutoOpen: '0', minMarginPct: '10', drawerPrinter: '', vatRegistered: '0', vatPct: '0', backupExternalDir: '', labelCodeLen: '6', ...SCALE_DEFAULTS, ...PRICE_DEFAULTS };

/** The discount ceiling every caller reads the same way: an explicit mode wins; a shop that saved a
 *  percentage before the mode existed keeps its percentage; a shop that never set anything has no limit. */
export function discountModeOf(stored: Map<string, string>): string {
  const mode = stored.get('maxDiscountMode');
  if (mode === 'PCT' || mode === 'AMOUNT' || mode === 'NONE') return mode;
  return stored.has('maxDiscountPct') ? 'PCT' : 'NONE';
}

@Controller('settings')
export class SettingsController {
  constructor(private db: PrismaService) {}
  @Get() async get() {
    const rows = await this.db.setting.findMany({ where: { key: { in: Object.keys(DEFAULTS) } } });
    const out = { ...DEFAULTS };
    for (const r of rows) out[r.key] = r.value;
    out.maxDiscountMode = discountModeOf(new Map(rows.map((r) => [r.key, r.value])));
    return out;
  }
  @OwnerOnly() @Put() async put(@Body() b: Record<string, string>) {
    const pct = b.maxDiscountPct;
    if (pct !== undefined && !(Number.isInteger(Number(pct)) && Number(pct) >= 0 && Number(pct) <= 100))
      fail('نسبة الخصم المسموحة غير صحيحة.', 'اكتب رقم صحيح من 0 إلى 100.');
    for (const [k, lo, hi, what] of [['cashierReturnMaxPiasters', 0, 100_000_000, 'حد مرتجع الكاشير'], ['returnWindowHours', 1, 8760, 'مهلة المرتجع بالساعات']] as const)
      if (b[k] !== undefined && !(Number.isInteger(Number(b[k])) && Number(b[k]) >= lo && Number(b[k]) <= hi))
        fail(`${what} غير صحيح.`, `اكتب رقم صحيح من ${lo} إلى ${hi}.`);
    if (b.cashierSeesDrawer !== undefined && !['0', '1'].includes(String(b.cashierSeesDrawer))) fail('اختيار «الكاشير يشوف الدرج» غير صحيح.', 'اقفل الخيار أو افتحه من شاشة الإعدادات.');
    if (b.drawerAutoOpen !== undefined && !['0', '1'].includes(String(b.drawerAutoOpen))) fail('اختيار «افتح الدرج بعد البيع النقدي» غير صحيح.', 'افتح الخيار أو اقفله من الإعدادات.');
    if (b.drawerPrinter !== undefined && String(b.drawerPrinter).length > 120) fail('اسم الطابعة طويل.', 'اكتب اسم الطابعة زي ما هو ظاهر في ويندوز.');
    if (b.minMarginPct !== undefined && !(Number.isInteger(Number(b.minMarginPct)) && Number(b.minMarginPct) >= 0 && Number(b.minMarginPct) <= 90)) fail('أقل هامش ربح غير صحيح.', 'اكتب رقم صحيح من 0 إلى 90 (0 = من غير تنبيه).');
    if (b.backupExternalDir !== undefined && String(b.backupExternalDir).length > 400) fail('مسار الفولدر الخارجي طويل.', 'اختار الفولدر من زر «اختار الفولدر» بدل ما تكتب المسار بإيدك.');
    if (b.vatPct !== undefined && !(Number.isInteger(Number(b.vatPct)) && Number(b.vatPct) >= 0 && Number(b.vatPct) <= 99)) fail('نسبة الضريبة غير صحيحة.', 'اكتب رقم صحيح من 0 إلى 99 (0 = مش مسجّل في الضريبة).');
    if (b.vatRegistered !== undefined && !['0', '1'].includes(String(b.vatRegistered))) fail('اختيار «مسجل في القيمة المضافة» غير صحيح.', 'اختار «مسجل» أو «مش مسجل» من شاشة الإعدادات.');
    if (b.labelCodeLen !== undefined && !['6', '8', '13'].includes(String(b.labelCodeLen)))
      fail('طول باركود الملصق غير صحيح.', 'اختار 6 أو 8 أو 13 رقم.');
    if (b.maxDiscountMode !== undefined && !['NONE', 'PCT', 'AMOUNT'].includes(String(b.maxDiscountMode))) fail('اختيار «أقصى خصم للكاشير» غير صحيح.', 'اختار «بدون حد» أو «نسبة» أو «مبلغ» من شاشة الإعدادات.');
    // نسب الأسعار: من 0 لـ 500% (نسبة ربح أو نسبة شهر في التقسيط)، والشهور من 1 لـ 60
    for (const [k, what] of [['marginSalePct', 'نسبة ربح البيع'], ['marginWholesalePct', 'نسبة ربح الجملة'], ['marginInstMonthlyPct', 'نسبة التقسيط لكل شهر']] as const)
      if (b[k] !== undefined && !(Number.isInteger(Number(b[k])) && Number(b[k]) >= 0 && Number(b[k]) <= 500))
        fail(`${what} غير صحيحة.`, 'اكتب رقم صحيح من 0 إلى 500 (0 = نفس سعر الشراء).');
    if (b.instDefaultMonths !== undefined && !(Number.isInteger(Number(b.instDefaultMonths)) && Number(b.instDefaultMonths) >= 1 && Number(b.instDefaultMonths) <= 60))
      fail('عدد شهور التقسيط الافتراضي غير صحيح.', 'اكتب رقم صحيح من 1 إلى 60.');
    if (b.maxDiscountAmountPiasters !== undefined && !(Number.isInteger(Number(b.maxDiscountAmountPiasters)) && Number(b.maxDiscountAmountPiasters) >= 0 && Number(b.maxDiscountAmountPiasters) <= 100_000_000)) fail('أقصى خصم بالمبلغ غير صحيح.', 'اكتب رقم صحيح من 0 إلى 1,000,000 جنيه.');
    checkScaleSettings(b, await this.get());
    for (const k of Object.keys(DEFAULTS))
      if (b[k] !== undefined) await this.db.setting.upsert({ where: { key: k }, create: { key: k, value: String(b[k]) }, update: { value: String(b[k]) } });
    return this.get();
  }

  /** Shop name + logo for the login screen (printed on every receipt anyway, so not secret). */
  @Public() @Get('brand') async brand() {
    const rows = await this.db.setting.findMany({ where: { key: { in: ['shopName', 'shopLogo'] } } });
    const m = new Map(rows.map(r => [r.key, r.value]));
    return { shopName: m.get('shopName') ?? DEFAULTS.shopName, logo: m.get('shopLogo') ?? null };
  }

  /** Shop logo: a PNG made by the app (max 384 px wide), kept in the data so backups carry it. */
  @Get('logo') async logo() {
    const r = await this.db.setting.findUnique({ where: { key: 'shopLogo' } });
    return { data: r?.value ?? null };
  }
  @OwnerOnly() @Put('logo') async setLogo(@Body() b: { data?: string }) {
    const data = String(b?.data ?? '');
    if (!/^[A-Za-z0-9+/=]+$/.test(data) || data.length > 900_000) fail('ملف اللوجو غير صالح أو كبير.', 'اختار صورة PNG أو JPG أصغر من 2 ميجا.');
    const head = Buffer.from(data.slice(0, 16), 'base64');
    const png = head.subarray(0, 4).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47])), jpg = head[0] === 0xff && head[1] === 0xd8;
    if (!png && !jpg) fail('الملف ده مش صورة PNG أو JPG.', 'اختار صورة بصيغة PNG أو JPG.');
    await this.db.setting.upsert({ where: { key: 'shopLogo' }, create: { key: 'shopLogo', value: data }, update: { value: data } });
    return { ok: true };
  }
  @OwnerOnly() @Delete('logo') async clearLogo() { await this.db.setting.deleteMany({ where: { key: 'shopLogo' } }); return { ok: true }; }
}
