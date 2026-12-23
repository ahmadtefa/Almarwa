import { Body, Controller, Get, Header, Param, Post, Query, Redirect, Req } from '@nestjs/common';
import { randomBytes } from 'node:crypto';
import { PrismaService } from '../prisma.service';
import { OwnerOnly, Public } from '../auth/guard';
import { activityId } from '../common/activity-context';
import { clientAddress } from '../common/net';
import { fail } from '../common/errors';

/**
 * شاشة العرض اللي العميل بيشوفها (TV أو تابلت على الشبكة).
 *
 * الكاشير بيبعت الفاتورة الحالية على /display/live، والشاشة بتقراها كل ثانية.
 * آخر فاتورة بتتحفظ في الذاكرة (مفيش كتابة في الداتابيز لكل صنف)، ومفتاح عشوائي
 * لكل نشاط هو اللي بيحمي القراءة: من غير المفتاح الشاشة مبتعرضش حاجة.
 */
/** 240 reads a minute per caller: four screens polling every second, and no room for a key or code search. */
const reads = new Map<string, { n: number; at: number }>();
function throttleReads(ip: string) {
  const now = Date.now();
  const slot = reads.get(ip);
  if (!slot || now - slot.at > 60_000) { reads.set(ip, { n: 1, at: now }); return; }
  slot.n += 1;
  if (slot.n > 240) {
    if (reads.size > 2000) for (const [k, v] of reads) if (now - v.at > 60_000) reads.delete(k);
    fail('قراءات كتير على شاشة العرض.', 'استنى دقيقة وجرّب تاني.', 429);
  }
}

/** Nothing on the customer screen loads from anywhere else: no inline code, no outside host, no frame, no form. */
const CSP_PAGE = "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
/** The hint page has no script at all, so its own inline style is the only thing it needs. */
const CSP_HINT = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'";

@Controller('display')
export class DisplayController {
  constructor(private db: PrismaService) {}

  /** آخر فاتورة، بمفتاح الشاشة. بتتمسح من نفسها بعد دقيقتين لو الكاشير بطل يبعت. */
  private static live = new Map<string, any>();
  private static readonly staleMs = 120_000;

  /**
   * مفتاح الشاشة للنشاط الحالي: بيتولد مرة واحدة ويفضل ثابت عشان الرابط يتحفظ على التلفزيون.
   *
   * 128 bits, not the 32 it used to be: the page answers anyone on the network who has the key,
   * so the key is the whole lock. A key saved by an older version is replaced on the next push,
   * and the cashier's screen shows the new link.
   */
  private static readonly keyLength = 32; // 16 bytes as hex
  private async keyFor(act: number): Promise<string> {
    const k = `displayKey:${act}`;
    const row = await this.db.setting.findUnique({ where: { key: k } });
    if (row?.value && row.value.length >= DisplayController.keyLength) return row.value;
    const value = randomBytes(16).toString('hex');
    if (row) await this.db.setting.update({ where: { key: k }, data: { value } });
    else await this.db.setting.create({ data: { key: k, value } }).catch(() => {});
    // مفتاح جديد = كود قصير جديد: الكود القديم ميعيشش بعد ما المفتاح يتغيّر
    await this.writeCode(act, DisplayController.newCode());
    return (await this.db.setting.findUnique({ where: { key: k } }))?.value ?? value;
  }

  /**
   * الكود القصير اللي بيتكتب على التلفزيون بدل المفتاح الطويل.
   *
   * 6 حروف من أبجدية من غير الحروف اللي بتتلخبط (0/O و1/l): ~887 مليون احتمال، وقراءات الشاشة
   * محدودة بـ240 في الدقيقة لكل جهاز، فالتخمين مش عملي. وبيتغيّر مع المفتاح، فالكود القديم بيموت
   * بنفس اللحظة اللي المفتاح فيها بيتغيّر.
   */
  private static readonly codeAlphabet = '23456789abcdefghjkmnpqrstuvwxyz';
  private static newCode(): string {
    const bytes = randomBytes(6);
    let out = '';
    for (const b of bytes) out += DisplayController.codeAlphabet[b % DisplayController.codeAlphabet.length];
    return out;
  }

  private async writeCode(act: number, code: string): Promise<void> {
    const k = `displayCode:${act}`;
    const row = await this.db.setting.findUnique({ where: { key: k } });
    if (row) await this.db.setting.update({ where: { key: k }, data: { value: code } });
    else await this.db.setting.create({ data: { key: k, value: code } }).catch(() => {});
  }

  private async codeFor(act: number): Promise<string> {
    const k = `displayCode:${act}`;
    const row = await this.db.setting.findUnique({ where: { key: k } });
    if (row?.value && row.value.length === 6) return row.value;
    const code = DisplayController.newCode();
    await this.writeCode(act, code);
    return code;
  }

  /** من الكاشير: الأصناف والإجمالي اللي على الشاشة دلوقتي (فاتورة فاضية = شاشة ترحيب). */
  @Post('live')
  async push(@Body() b: { items?: any[]; totalPiasters?: number; shopName?: string; lines?: number }) {
    const key = await this.keyFor(activityId());
    DisplayController.live.set(key, {
      shopName: String(b?.shopName ?? '').slice(0, 80),
      items: Array.isArray(b?.items) ? b!.items.slice(0, 100).map((x: any) => ({
        name: String(x?.name ?? '').slice(0, 120),
        qty: String(x?.qty ?? '').slice(0, 20),
        totalPiasters: Math.max(0, Math.round(Number(x?.totalPiasters) || 0)),
      })) : [],
      totalPiasters: Math.max(0, Math.round(Number(b?.totalPiasters) || 0)),
      lines: Math.max(0, Math.round(Number(b?.lines) || 0)),
      at: Date.now(),
    });
    return { key, url: `/display?k=${key}`, short: `/tv/${await this.codeFor(activityId())}` };
  }

  /**
   * من الإعدادات: مفتاح جديد للشاشة الآن، والكود القديم يموت في نفس اللحظة.
   *
   * المفتاح بيتحفظ على التلفزيون، فمحتاجين طريق لتغييره لو حد شافه أو الفلاشة اللي فيه ضاعت. المالك بس،
   * والحاجة اللي على الشاشة دلوقتي بتتمسح مع المفتاح القديم.
   */
  @OwnerOnly() @Post('rotate')
  async rotate() {
    const act = activityId();
    const before = await this.db.setting.findUnique({ where: { key: `displayKey:${act}` } });
    const value = randomBytes(16).toString('hex');
    await this.db.setting.upsert({ where: { key: `displayKey:${act}` }, create: { key: `displayKey:${act}`, value }, update: { value } });
    const code = DisplayController.newCode();
    await this.writeCode(act, code);
    if (before?.value) DisplayController.live.delete(before.value);
    return { key: value, url: `/display?k=${value}`, short: `/tv/${code}` };
  }

  /** الشاشة: بتقرا آخر حاجة بالمفتاح. من غير مفتاح صح، أو لو الكاشير ساكت، بترجع فاضية. */
  @Public() @Get('live')
  read(@Query('k') k?: string, @Req() req?: any) {
    throttleReads(clientAddress(req));
    const d = k ? DisplayController.live.get(k) : null;
    if (!d) return { ok: true, items: [], totalPiasters: 0, lines: 0, idle: true };
    if (Date.now() - d.at > DisplayController.staleMs) return { ok: true, items: [], totalPiasters: 0, lines: 0, idle: true };
    return { ok: true, idle: d.items.length === 0, shopName: d.shopName, items: d.items, totalPiasters: d.totalPiasters, lines: d.lines };
  }

  /** صفحة الشاشة نفسها: بتتفتح في أي متصفح على الشبكة، ومحتاجة مفتاح النشاط في الرابط. */
  @Public() @Get()
  @Header('Content-Type', 'text/html; charset=utf-8')
  @Header('Content-Security-Policy', CSP_PAGE)
  page() {
    return PAGE;
  }

  /** ستايل الشاشة، ملف لوحده عشان الصفحة تبقى من غير كود جواها (وده اللي بيسمح بـCSP صارم). */
  @Public() @Get('app.css')
  @Header('Content-Type', 'text/css; charset=utf-8')
  @Header('Cache-Control', 'public, max-age=600')
  styles() {
    return PAGE_CSS;
  }

  /** سكريبت الشاشة، ملف لوحده، والصفحة بتجيبه من نفس السيرفر. */
  @Public() @Get('app.js')
  @Header('Content-Type', 'application/javascript; charset=utf-8')
  @Header('Cache-Control', 'public, max-age=600')
  script() {
    return PAGE_JS;
  }
}

/**
 * العنوان القصير اللي يتكتب على التلفزيون: /tv/<كود>.
 *
 * الكود 6 حروف بدل المفتاح الطويل، وبيتغيّر مع المفتاح. `/tv` لوحده مابيعرضش الشاشة: أي جهاز على
 * نفس الشبكة كان هيقدر يفتح فاتورة المحل من غير أي سر، وده بالظبط اللي المفتاح موجود عشانه.
 */
@Controller('tv')
export class TvController {
  constructor(private db: PrismaService) {}

  @Public() @Get(':code')
  @Redirect()
  async go(@Param('code') code: string, @Req() req: any) {
    throttleReads(clientAddress(req));
    const wanted = String(code ?? '').trim().toLowerCase();
    if (!/^[2-9a-z]{6}$/.test(wanted)) fail('اللينك مش كامل.', 'خد اللينك من شاشة العرض في الإعدادات.', 404);
    const row = await this.db.setting.findFirst({ where: { key: { startsWith: 'displayCode:' }, value: wanted } });
    const act = row ? Number(row.key.split(':')[1]) : 0;
    const key = act ? await this.db.setting.findUnique({ where: { key: `displayKey:${act}` } }) : null;
    if (!key?.value) fail('الشاشة مش متظبطة على النشاط ده.', 'شغّل شاشة العرض من الكاشير أول، وبعدها افتح اللينك.', 404);
    return { url: `/display?k=${key!.value}`, statusCode: 302 };
  }

  @Public() @Get()
  @Header('Content-Type', 'text/html; charset=utf-8')
  @Header('Content-Security-Policy', CSP_HINT)
  page() {
    return TV_HINT;
  }
}

/** لو حد كتب /tv لوحده: بنقول له يجيب اللينك منين، ومابنعرضش الفاتورة من غير كود. */
const TV_HINT = `<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>شاشة العرض</title>
<style>
  body { margin:0; background:#0b1220; color:#f4f7fb; font-family:"Segoe UI",Tahoma,Arial,sans-serif;
         height:100vh; display:flex; align-items:center; justify-content:center; text-align:center; }
  div { max-width:640px; padding:28px; }
  h1 { color:#8fd3ff; font-size:34px; margin:0 0 12px; }
  p { color:#9fb3d1; font-size:22px; line-height:1.7; margin:8px 0; }
  code { color:#4ade80; }
</style></head>
<body><div>
  <h1>شاشة العرض محتاجة اللينك الكامل</h1>
  <p>افتح اللينك اللي بيطلع في البرنامج من زرار «شاشة العرض» في الكاشير، وهو شكله <code>/tv/</code> وبعده ٦ حروف.</p>
  <p>اللينك القصير من غير الحروف مابيعرضش فاتورة المحل، عشان محدش على الشبكة يشوف البيع من غير إذن.</p>
</div></body></html>`;

/** صفحة واحدة، بلا مكتبات: إطار أسود، أسماء كبيرة، وإجمالي أكبر. بتسأل السيرفر كل ثانية. */
/** The screen is one page, one stylesheet and one script, each served by this backend so the page needs no
 *  inline code: that is what lets the response carry a Content-Security-Policy that forbids everything else. */
const PAGE_CSS = `
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body { margin:0; background:#0b1220; color:#f4f7fb; font-family: "Segoe UI", Tahoma, Arial, sans-serif; height:100vh; display:flex; flex-direction:column; }
  header { padding:18px 28px; font-size:28px; font-weight:700; color:#8fd3ff; border-bottom:1px solid #1d2b45; display:flex; justify-content:space-between; align-items:center; }
  header .clock { font-size:22px; color:#7c8aa5; font-weight:400; }
  main { flex:1; display:flex; flex-direction:column; padding:18px 28px; gap:10px; overflow:hidden; }
  .row { display:grid; grid-template-columns: 1fr 120px 170px; gap:14px; align-items:center; padding:12px 16px; border-radius:12px; background:#111c30; font-size:30px; }
  .row:nth-child(even) { background:#152238; }
  .row .qty { text-align:center; color:#9fb3d1; font-size:26px; }
  .row .amt { text-align:left; font-variant-numeric: tabular-nums; font-weight:700; }
  .empty { flex:1; display:flex; flex-direction:column; align-items:center; justify-content:center; gap:16px; color:#7c8aa5; }
  .empty .big { font-size:52px; color:#8fd3ff; font-weight:700; }
  footer { padding:20px 28px 28px; border-top:1px solid #1d2b45; display:flex; justify-content:space-between; align-items:flex-end; }
  footer .label { font-size:26px; color:#9fb3d1; }
  footer .totalwrap { text-align: left; }
  footer .total { font-size:76px; font-weight:800; color:#4ade80; font-variant-numeric: tabular-nums; line-height:1; }
  .pill { font-size:20px; color:#0b1220; background:#8fd3ff; padding:6px 14px; border-radius:999px; font-weight:700; }
  /* A phone held up to the customer: the amount column would be pushed off the screen
     by the fixed 120px + 170px, so the row becomes two columns with the price on its own
     line beside the name. The TV keeps the wide row above. */
  @media (max-width: 600px) {
    header { padding:12px 16px; font-size:22px; }
    header .clock { font-size:16px; }
    main { padding:12px 12px; gap:8px; }
    .row { grid-template-columns: 1fr auto; grid-template-areas: "name amount" "qty amount"; gap:4px 10px; padding:10px 12px; font-size:22px; }
    .row > div:nth-child(1) { grid-area: name; }
    .row > div:nth-child(2) { grid-area: qty; text-align:start; font-size:18px; }
    .row > div:nth-child(3) { grid-area: amount; align-self:center; }
    footer { padding:14px 16px 18px; }
    footer .label { font-size:18px; }
    footer .total { font-size:52px; }
  }
`;

const PAGE_JS = `
  var key = new URLSearchParams(location.search).get('k') || '';
  function money(p) { return (p / 100).toFixed(2); }
  function tick() {
    document.getElementById('clock').textContent = new Date().toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' });
  }
  function draw(d) {
    document.getElementById('shop').textContent = d.shopName || 'المحل';
    var list = document.getElementById('list');
    document.getElementById('total').textContent = money(d.totalPiasters || 0);
    document.getElementById('lines').textContent = (d.lines || 0) + ' صنف';
    if (!d.items || !d.items.length) {
      list.innerHTML = '<div class="empty"><div class="big">أهلاً بيك</div><div>الفاتورة هتظهر هنا لحظة بلحظة</div></div>';
      return;
    }
    var html = '';
    for (var i = 0; i < d.items.length; i++) {
      var it = d.items[i];
      html += '<div class="row"><div>' + escapeHtml(it.name) + '</div><div class="qty">' + escapeHtml(it.qty) + '</div><div class="amt">' + money(it.totalPiasters) + '</div></div>';
    }
    list.innerHTML = html;
  }
  function escapeHtml(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function poll() {
    fetch('/display/live?k=' + encodeURIComponent(key)).then(function (r) { return r.json(); }).then(draw).catch(function () {
      draw({ items: [], totalPiasters: 0, lines: 0, shopName: 'السيرفر مش واصل' });
    });
  }
  tick(); setInterval(tick, 10000); poll(); setInterval(poll, 1000);
`;

const PAGE = `<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>شاشة العرض</title>
<link rel="stylesheet" href="/display/app.css"></head>
<body>
<header><span id="shop">المحل</span><span class="clock" id="clock"></span></header>
<main id="list"><div class="empty"><div class="big">أهلاً بيك</div><div>الفاتورة هتظهر هنا لحظة بلحظة</div></div></main>
<footer><div class="label" id="lines">0 صنف</div><div class="totalwrap"><div class="label">الإجمالي</div><div class="total" id="total">0.00</div></div></footer>
<script src="/display/app.js" defer></script>
</body></html>`;
