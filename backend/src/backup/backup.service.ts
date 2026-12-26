import { HttpException, Injectable, OnModuleInit } from '@nestjs/common';
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, unlinkSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { gunzipSync, gzipSync } from 'node:zlib';
import { randomBytes } from 'node:crypto';
import * as bcrypt from 'bcryptjs';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';
import { activityId as act, runInActivity } from '../common/activity-context';

// Order matters for restore (parents first): a row is inserted after the rows its foreign keys point at.
// ActivityBrand comes before Sale (the invoice remembers the brand it was printed with), Stocktake before
// StocktakeLine, InstallmentPlan after Sale and Party, Installment after its plan, MoneyAccount before AccountMove.
const TABLES = ['User', 'Setting', 'Category', 'Party', 'Item', 'ItemImage', 'ItemUnit', 'ActivityBrand', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockMove', 'ExpenseCategory', 'Expense', 'StockAlert', 'StockBatch', 'PartyEntry', 'Counter', 'DrawerMove', 'ItemPriceLog', 'LoyaltyEvent', 'LoyaltyReset', 'KayanItem', 'CompanyItem', 'CompanyCustomer', 'KayanCount', 'KayanSale', 'KayanReturn', 'MoneyAccount', 'AccountTransfer', 'AccountMove', 'Stocktake', 'StocktakeLine', 'InstallmentPlan', 'Installment', 'KayanOp', 'AuditLog'] as const;
const DELEGATE: Record<string, string> = { User: 'user', Setting: 'setting', Category: 'category', Party: 'party', PartyEntry: 'partyEntry', Item: 'item', ItemImage: 'itemImage', ItemUnit: 'itemUnit', ActivityBrand: 'activityBrand', Shift: 'shift', Sale: 'sale', SaleLine: 'saleLine', SaleReturn: 'saleReturn', SaleReturnLine: 'saleReturnLine', Purchase: 'purchase', PurchaseLine: 'purchaseLine', PurchaseReturn: 'purchaseReturn', PurchaseReturnLine: 'purchaseReturnLine', StockMove: 'stockMove', ExpenseCategory: 'expenseCategory', Expense: 'expense', StockAlert: 'stockAlert', StockBatch: 'stockBatch', Counter: 'counter', DrawerMove: 'drawerMove', ItemPriceLog: 'itemPriceLog', LoyaltyEvent: 'loyaltyEvent', LoyaltyReset: 'loyaltyReset', KayanItem: 'kayanItem', CompanyItem: 'companyItem', CompanyCustomer: 'companyCustomer', KayanCount: 'kayanCount', KayanSale: 'kayanSale', KayanReturn: 'kayanReturn', MoneyAccount: 'moneyAccount', AccountTransfer: 'accountTransfer', AccountMove: 'accountMove', Stocktake: 'stocktake', StocktakeLine: 'stocktakeLine', InstallmentPlan: 'installmentPlan', Installment: 'installment', KayanOp: 'kayanOp', AuditLog: 'auditLog' };
const SHARED = ['User', 'Setting'];
/**
 * Tables the activity proxy in PrismaService does not scope (its list holds only the older models), so every read
 * here names the activity itself. Without that a shop running three activities (سوبر ماركت / شنط / ملابس) would put
 * another activity's accounts, stocktakes or instalments in this activity's file, and a restore would copy them in.
 * - The KAYAN link tables hold what is still waiting to be sent to the company (sales, returns, counts) and the copies
 *   of its items and customers: a restore that left them out would silently drop invoices that were never sent.
 * - The money accounts and their moves came later, and the instalment, stocktake, brand and office-log documents too.
 */
const PLAIN = ['KayanItem', 'CompanyItem', 'CompanyCustomer', 'KayanCount', 'KayanSale', 'KayanReturn', 'MoneyAccount', 'AccountTransfer', 'AccountMove', 'Stocktake', 'StocktakeLine', 'InstallmentPlan', 'Installment', 'ActivityBrand', 'KayanOp'];
/** Tables a file written before 26/12/2026 does not carry (the backup left them out). Such a file still restores:
 *  the tables it does carry are replaced from it, and the ones it never knew about keep what this machine already
 *  has instead of being emptied behind the owner's back. */
const MAY_BE_MISSING = ['ItemImage', 'ItemUnit', 'Party', 'PartyEntry', 'SaleReturn', 'SaleReturnLine', 'ExpenseCategory', 'Expense', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockAlert', 'StockBatch', 'DrawerMove', 'ItemPriceLog', 'LoyaltyEvent', 'LoyaltyReset', 'KayanItem', 'CompanyItem', 'CompanyCustomer', 'KayanCount', 'KayanSale', 'KayanReturn', 'MoneyAccount', 'AccountTransfer', 'AccountMove', 'AuditLog', 'ActivityBrand', 'Stocktake', 'StocktakeLine', 'InstallmentPlan', 'Installment', 'KayanOp'];
/** Tables with no serial `id` column: their sequence is not reset after a restore. */
const NO_ID = ['ItemImage', 'KayanItem', 'CompanyItem', 'CompanyCustomer', 'KayanSale', 'KayanReturn'];
const COUNTERS = ['sale', 'return', 'purchase', 'purchase_return'];
const counterNames = (a: number) => COUNTERS.map(n => `${n}:${a}`);
/** A backup file belongs to one activity: almarwa-a<id>-... (files from before activities are activity 1's). */
const fileActivity = (f: string) => Number(/^almarwa-a(\d+)-/.exec(f)?.[1] ?? 1);
const DATE_FIELDS = ['at', 'openedAt', 'closedAt', 'returnedAt', 'badgeSetAt', 'updatedAt', 'createdAt', 'voidedAt', 'priceChangedAt', 'seenAt', 'lastTryAt', 'resolvedAt', 'dueDate', 'postedAt', 'firstDueAt', 'dueAt', 'paidAt'];
/** Settings that belong to THIS PC (activation / trial start): a restored copy must never replace them. */
// machineUuid too: the machine id is derived from it, so replacing it would unbind an activation made on this PC.
// kept on this PC and never replaced by a restore: the activation, the trial's start, the machine's own id, and the
// mark that says this PC has already signed its licence row. A copy from another PC must not carry that mark here,
// or a machine still holding an older licence row could never have it signed.
const KEEP_LOCAL = ['licenseState', 'trialStart', 'machineUuid', 'licenseStateSigned'];
/**
 * Settings that are a secret, not shop data: the KAYAN device password the office issued at
 * pairing. A backup travels on a USB stick, so it carries no password in clear. A restore never
 * overwrites settings, so the machine that made the copy keeps its own link working; a copy
 * restored on another machine asks the office for a new pairing code instead of carrying the old
 * password with it.
 */
const SECRET_SETTINGS = ['kayanPass', 'kayanUser'];
/**
 * What a user row must NOT carry into a file that leaves the shop: the password hash, the PIN hash and the two
 * card fingerprints. A four-digit PIN or a six-letter card code is a few thousand guesses, so the hash is as good
 * as the code itself once it is off the machine; a password keeps only its bcrypt cost. The file is meant to ride
 * on a flash drive, so it carries the shop and the people, never a credential.
 */
const USER_SECRETS = ['passwordHash', 'pinHash', 'badgeHash', 'kayanBadgeHash'];
const KEEP = 7; // last 7 automatic (daily) and, separately, last 7 manual / before-restore copies

@Injectable()
export class BackupService implements OnModuleInit {
  constructor(private db: PrismaService) {}
  lastError: string | null = null;
  /** آخر نتيجة للنسخ على الفولدر الخارجي (فلاشة): رسالة عربية لو فشلت، أو وقت آخر نجاح. */
  lastExternalError: string | null = null;
  lastExternalOkAt: string | null = null;
  dir() {
    const d = process.env.BACKUP_DIR ?? join(process.env.ALMARWA_DATA ?? join(homedir(), '.almarwa'), 'backups');
    mkdirSync(d, { recursive: true });
    return d;
  }

  onModuleInit() {
    if (process.env.NODE_ENV === 'test' || process.env.AUTO_BACKUP === 'off') return;
    const tick = () => this.autoIfDue().catch(e => { this.lastError = e?.message ?? 'غير معروف'; console.error('auto backup failed:', this.lastError); });
    setTimeout(tick, 60_000).unref();
    setInterval(tick, 3600_000).unref();
  }

  list(activity: number = act()) {
    return readdirSync(this.dir()).filter(f => /^almarwa-.*\.json\.gz$/.test(f) && fileActivity(f) === activity)
      .map(f => { const st = statSync(join(this.dir(), f)); return { file: f, bytes: st.size, at: st.mtime.toISOString(), auto: f.includes('-auto-') }; })
      .sort((a, b) => (a.at < b.at ? 1 : a.at > b.at ? -1 : 0));
  }

  async status() {
    let external = '';
    try { external = await this.externalDir(); } catch { /* no shop open yet */ }
    return { folder: this.dir(), lastError: this.lastError, keep: KEEP, daily: true, externalDir: external,
      lastExternalError: this.lastExternalError, lastExternalOkAt: this.lastExternalOkAt };
  }

  /** الفولدر الخارجي اللي صاحب المحل اختاره (فلاشة عادةً). فاضي = النسخ الخارجي مقفول. */
  async externalDir(): Promise<string> {
    const r = await this.db.setting.findUnique({ where: { key: 'backupExternalDir' } });
    return (r?.value ?? '').trim();
  }

  /** نسخة على الفولدر الخارجي بعد كل نسخة عادية. فلاشة مش متوصلة = تنبيه عربي، مش فشل للنسخة نفسها. */
  private async copyOut(name: string) {
    let dir = '';
    try { dir = await this.externalDir(); } catch { return; }
    if (!dir) { this.lastExternalError = null; return; }
    const src = join(this.dir(), name);
    try {
      if (!existsSync(dir) || !statSync(dir).isDirectory()) {
        this.lastExternalError = `الفولدر «${dir}» مش موجود (الفلاشة مش متوصلة؟). وصّلها أو اختار فولدر تاني من الإعدادات.`;
        return;
      }
      const to = join(dir, name);
      copyFileSync(src, to);
      if (statSync(to).size !== statSync(src).size) throw new Error('copy size mismatch');
      this.lastExternalOkAt = new Date().toISOString();
      this.lastExternalError = null;
      // الفولدر الخارجي ميفضلش يتملي: آخر 30 نسخة بس
      const olds = readdirSync(dir).filter(f => /^almarwa-.*\.json\.gz$/.test(f))
        .map(f => ({ f, t: statSync(join(dir, f)).mtimeMs })).sort((a, b) => b.t - a.t);
      for (const o of olds.slice(30)) unlinkSync(join(dir, o.f));
    } catch {
      this.lastExternalError = `مقدرناش نكتب النسخة على «${dir}». اتأكد إن الفلاشة متوصلة ومش مقفولة للكتابة، أو اختار فولدر تاني من الإعدادات.`;
    }
  }

  /** يتأكد إن الفولدر الخارجي موجود والكتابة فيه شغالة، قبل ما صاحب المحل يعتمد عليه. */
  async checkExternal(dir?: string) {
    const d = (dir ?? (await this.externalDir())).trim();
    if (!d) fail('مفيش فولدر خارجي متظبط.', 'اختار الفولدر اللي عايز النسخة اليومية تتنسخ فيه (فلاشة مثلًا).');
    if (!existsSync(d) || !statSync(d).isDirectory()) fail(`الفولدر «${d}» مش موجود.`, 'وصّل الفلاشة الأول (أو اعمل الفولدر)، وبعدين اختاره من الإعدادات تاني.', 409);
    try { const t = join(d, '.almarwa-write-test'); writeFileSync(t, 'ok'); unlinkSync(t); }
    catch { fail(`مقدرناش نكتب في «${d}».`, 'الفلاشة مقفولة للكتابة أو عليها حماية. شيل الحماية أو اختار فولدر تاني.', 409); }
    return { ok: true, dir: d };
  }

  /** Once a day: if no automatic copy was made today (shop's local date), make one. Checked hourly, so a PC that was off at night still gets today's copy. */
  async autoIfDue() {
    const day = (d: Date) => `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`;
    // one daily copy for EACH activity: the timer has no request, so it names every activity itself
    for (const a of await this.db.activity.findMany({ select: { id: true } })) {
      const last = this.list(a.id).find(f => f.auto);
      if (last && day(new Date(last.at)) === day(new Date())) continue;
      await runInActivity(a.id, () => this.create(true));
    }
    this.lastError = null;
  }

  async snapshot() {
    const data: Record<string, any[]> = {};
    await this.db.$transaction(async tx => {
      for (const t of TABLES) {
        if (t === 'Counter') data[t] = await tx.counter.findMany({ where: { name: { in: counterNames(act()) } } });
        else if (t === 'Setting') data[t] = await tx.setting.findMany({ where: { key: { notIn: SECRET_SETTINGS } } });
        else if (t === 'User') data[t] = (await tx.user.findMany()).map((u: any) => {
          const row = { ...u };
          for (const k of USER_SECRETS) delete row[k];
          return row;
        });
        else if (PLAIN.includes(t)) data[t] = await (tx as any)[DELEGATE[t]].findMany({ where: { activityId: act() } });
        else data[t] = await (tx as any)[DELEGATE[t]].findMany();
      }
    }, { isolationLevel: 'RepeatableRead' });
    const activity = await this.db.activity.findUnique({ where: { id: act() } });
    return { version: 2, activityId: act(), activityName: activity?.name ?? '', createdAt: new Date().toISOString(), data };
  }

  /** Writes a backup, verifies it by reading it back, and only then removes old ones (keeps last 3). */
  async create(auto = false) {
    const snap = await this.snapshot();
    const name = `almarwa-a${snap.activityId}-${auto ? 'auto-' : ''}${snap.createdAt.replace(/[:.]/g, '-')}.json.gz`;
    const path = join(this.dir(), name);
    writeFileSync(path, gzipSync(Buffer.from(JSON.stringify(snap))));
    const back = JSON.parse(gunzipSync(readFileSync(path)).toString());
    const ok = TABLES.every(t => back.data[t]?.length === snap.data[t].length);
    if (!ok) { unlinkSync(path); fail('النسخة الاحتياطية طلعت ناقصة.', 'اتأكد من مساحة القرص الفاضية وجرّب تاني. النسخ القديمة لسه موجودة.', 500); }
    for (const kind of [true, false]) for (const old of this.list().filter(f => f.auto === kind).slice(KEEP)) unlinkSync(join(this.dir(), old.file));
    await this.copyOut(name); // نسخة على الفلاشة لو صاحب المحل ظابطها
    return { file: name, bytes: statSync(path).size, rows: Object.fromEntries(TABLES.map(t => [t, snap.data[t].length])), externalError: this.lastExternalError };
  }

  /** The most a backup may expand to. A shop's copy is tens of megabytes; a file that unpacks to
   *  gigabytes is a bomb, not a backup, and it must not be allowed to eat the till's memory. */
  private static readonly maxExpanded = 512 * 1024 * 1024;
  private unpack(buf: Buffer): string {
    return gunzipSync(buf, { maxOutputLength: BackupService.maxExpanded }).toString();
  }

  /** Saves a backup file picked from disk (base64 of the .json.gz) into the backups folder so it can be restored like any other copy. */
  importFile(b64: string) {
    let buf: Buffer;
    try { buf = Buffer.from(String(b64 ?? ''), 'base64'); } catch { buf = Buffer.alloc(0); }
    let snap: any = null;
    try { snap = JSON.parse(this.unpack(buf)); } catch { /* not a backup, or bigger than a backup can be */ }
    if (!snap || ![1, 2].includes(snap.version) || !snap.data || typeof snap.data !== 'object')
      fail('الملف ده مش نسخة احتياطية من المروه.', 'اختار ملف اسمه بيبدأ بـ almarwa- وينتهي بـ .json.gz (من «نسخة احتياطية الآن» أو الملف التجريبي).');
    const from = snap.version === 2 ? Number(snap.activityId) : 1;
    if (from !== act()) fail(`النسخة دي بتاعة نشاط تاني${snap.activityName ? ` («${snap.activityName}»)` : ''}.`, 'افتح النشاط ده من القايمة فوق وبعدين استورد النسخة من جواه.', 409);
    const name = `almarwa-a${from}-import-${new Date().toISOString().replace(/[:.]/g, '-')}.json.gz`;
    writeFileSync(join(this.dir(), name), buf);
    return { file: name, bytes: buf.length };
  }

  /** One backup file as base64, so the app can save a copy wherever the user chooses. */
  readFile(file: string) {
    if (!/^almarwa-[\w-]+\.json\.gz$/.test(file) || !existsSync(join(this.dir(), file)))
      fail('ملف النسخة الاحتياطية مش موجود.', 'اختار ملف من قائمة النسخ المتاحة.', 404);
    return { file, data: readFileSync(join(this.dir(), file)).toString('base64') };
  }

  async restore(file: string) {
    if (!/^almarwa-[\w-]+\.json\.gz$/.test(file) || !existsSync(join(this.dir(), file)))
      fail('ملف النسخة الاحتياطية مش موجود.', 'اختار ملف من قائمة النسخ المتاحة.', 404);
    let snap: any;
    try { snap = JSON.parse(this.unpack(readFileSync(join(this.dir(), file)))); } catch { snap = null; }
    if (!snap || !snap.data || !TABLES.every(t => Array.isArray(snap.data[t]) || MAY_BE_MISSING.includes(t)))
      fail('ملف النسخة دي تالف ومينفعش نرجّعه. بياناتك الحالية ما اتغيرتش.', 'اختار نسخة تانية من القايمة (الأحدث اللي قبلها).');
    if (![1, 2].includes(snap.version)) fail('النسخة دي من إصدار مش مدعوم.', 'استخدم نسخة اتعملت من نفس البرنامج.');
    if (await this.db.shift.findFirst({ where: { closedAt: null } }))
      fail('فيه وردية مفتوحة، ومينفعش نرجّع نسخة احتياطية دلوقتي.', 'اقفل الوردية الأول من شاشة الوردية وبعدين جرّب الاسترجاع تاني.', 409);
    const local = await this.db.setting.findMany({ where: { key: { in: KEEP_LOCAL } } });
    await this.create(); // safety copy of the current state before replacing it
    const A = act();
    const from = snap.version === 2 ? Number(snap.activityId) : 1;
    if (from !== A) fail(`النسخة دي بتاعة نشاط تاني${snap.activityName ? ` («${snap.activityName}»)` : ''}، ومش هترجع هنا.`, 'افتح النشاط اللي النسخة بتاعته من القايمة فوق وبعدين ارجّعها. بيانات النشاط الحالي ما اتغيرتش.', 409);
    // «سجل العمليات» مش بيتلمس في الاستعادة: لا صفوفه بتتمسح ولا صفوف من الملف بتتدخل — السجل بيفضل زي ما هو
    const SCOPED_TABLES = TABLES.filter(t => !SHARED.includes(t) && t !== 'Counter' && t !== 'AuditLog');
    // A table the file does not carry is left exactly as this machine has it. A file from before 26/12/2026 has no
    // instalment plans, no stocktakes and no brand versions in it; emptying those tables because the file is silent
    // would throw away the shop's instalments and count sheets while telling it the restore succeeded.
    const carried = (t: string) => Array.isArray(snap.data[t]);
    const notInFile = TABLES.filter(t => !carried(t));
    // Old file, no ActivityBrand in it: the brand number a sale carries may point at a brand row that is not here.
    // A brand this activity still has stays linked; any other number is dropped instead of failing the whole restore
    // on a foreign key (the invoice then prints with the activity's current brand name and logo).
    const brandIds = new Set<number>(carried('ActivityBrand')
      ? (snap.data.ActivityBrand as any[]).map(b => Number(b.id))
      : (await this.db.activityBrand.findMany({ where: { activityId: A }, select: { id: true } })).map(b => b.id));
    try {
      await this.db.$transaction(async tx => {
      // only THIS activity's rows are replaced. Other activities, the users and the settings are not touched.
      // صف في جدول مش في الملف بيفضل زي ما هو — إلا لو أبوه في الملف: ساعتها الأب بيتمسح، والابن المعلّق عليه
      // لازم يمشي معاه، وإلا الحذف بيتصادم مع مفتاح الربط (مستند اتشال وأقساطه لسه موجودة).
      // صف في جدول مش في الملف بيفضل زي ما هو (زي أقساط قديمة على فاتورة موجودة في النسخة).
      // بس الفاتورة نفسها بتتمسح وتترجع في نفس المعاملة، ومفتاح الربط بيمنع المسح والابن لسه موجود —
      // فبنشيل الأبناء اللي أبوهم في الملف، ونرجّعهم زي ما كانوا بعد ما الأب يرجع. مفيش صف بيضيع.
      const KEEP_AROUND: Array<[string, string, string]> = [
        ['InstallmentPlan', 'saleId', 'Sale'],
        ['InstallmentPlan', 'partyId', 'Party'],
        ['StocktakeLine', 'stocktakeId', 'Stocktake'],
        ['StocktakeLine', 'itemId', 'Item'],
        ['AccountMove', 'accountId', 'MoneyAccount'],
      ];
      const held: Array<{ table: string; rows: any[] }> = [];
      const hold = async (child: string, where: any) => {
        if (carried(child)) return;
        const rows = await (tx as any)[DELEGATE[child]].findMany({ where });
        if (rows.length) { await (tx as any)[DELEGATE[child]].deleteMany({ where }); held.push({ table: child, rows }); }
      };
      // الأقساط الأول: مسح الخطة بيمسح أقساطها معاها (Cascade)، فلو اتأخرنا هنلاقيهم راحوا
      if (!carried('Installment')) {
        const planIds = (await (tx as any).installmentPlan.findMany({ where: { activityId: A }, select: { id: true } })).map((x: any) => x.id);
        if (planIds.length) await hold('Installment', { planId: { in: planIds } });
      }
      for (const [child, col, parent] of KEEP_AROUND) if (carried(parent)) await hold(child, { [col]: { in: ((snap.data[parent] ?? []) as any[]).map(r => Number(r.id)) } });
      for (const t of [...SCOPED_TABLES].reverse()) if (carried(t)) await tx.$executeRawUnsafe(`DELETE FROM "${t}" WHERE "activityId" = ${A}`);
      await tx.$executeRawUnsafe(`DELETE FROM "Counter" WHERE name IN (${counterNames(A).map(n => `'${n}'`).join(',')})`);
      for (const t of TABLES) {
        if (!carried(t)) continue;
        const rows = ((snap.data[t] ?? []) as any[]).map(r => {
          for (const k of DATE_FIELDS) if (r[k]) r[k] = new Date(r[k]);
          if (t === 'Counter' && snap.version === 1) r = { ...r, name: `${r.name}:${A}` };
          if (t === 'Sale' && r.brandId != null && !brandIds.has(r.brandId)) r = { ...r, brandId: null };
          if (!SHARED.includes(t) && t !== 'Counter') r = { ...r, activityId: A };
          return r;
        });
        const keep = t === 'Setting' ? rows.filter(r => !KEEP_LOCAL.includes(r.key)) : rows;
        if (!keep.length) continue;
        // A user the file brings back arrives with no credential it could have carried: a hash nobody knows, no
        // card and no PIN, so the shop sets a new password for that person from the users screen. Users this PC
        // already has are not touched (the insert skips them), and the owner who runs the restore is one of them.
        if (t === 'User') for (const r of keep as any[]) {
          r.passwordHash = await bcrypt.hash(randomBytes(24).toString('hex'), 10);
          for (const k of USER_SECRETS.slice(1)) r[k] = null;
          r.mustChangePassword = true;
        }
        // users and settings are shared by every activity: a restore adds what is missing and never overwrites.
        // audit ids come from the source machine's single sequence, so a copy from another machine (or from an
        // activity that no longer holds those ids here) can collide with rows this restore keeps; colliding audit
        // lines are informational only, so they are skipped instead of failing the whole restore with a 500.
        if (t === 'AuditLog') continue; // صفوف السجل اللي في الملف ما بتتدخلش — السجل بيتكتب من البرنامج بس
        await (tx as any)[DELEGATE[t]].createMany(SHARED.includes(t) ? { data: keep, skipDuplicates: true } : { data: keep });
      }
      // اللي شلناه بيرجع زي ما كان: الخطة قبل أقساطها، والسطور بعد أبوها
      for (const t of ['InstallmentPlan', 'StocktakeLine', 'AccountMove', 'Installment']) {
        const rows = held.find(h => h.table === t)?.rows ?? [];
        if (rows.length) await (tx as any)[DELEGATE[t]].createMany({ data: rows });
      }
      for (const t of ['User', ...SCOPED_TABLES.filter(x => !NO_ID.includes(x))])
        await tx.$executeRawUnsafe(`SELECT setval(pg_get_serial_sequence('"${t}"','id'), COALESCE((SELECT MAX(id) FROM "${t}"),0)+1, false)`);
      }, { timeout: 120_000 });
    } catch (e: any) {
      // a failed restore must explain itself in Arabic, never a bare 500: the transaction rolled back, nothing changed
      if (e instanceof HttpException) throw e;
      if (e?.code === 'P2002')
        fail('النسخة دي فيها بيانات بتتعارض مع بيانات موجودة — غالبًا اتعملت على جهاز أو نسخة برنامج تانية، ومينفعش تترجع فوق الموجود. بياناتك الحالية ما اتغيرتش.', 'استخدم نسخة اتعملت من نفس البرنامج على نفس الجهاز. لو قصدك تنقل شغل جهاز قديم، ابعت النسخة للدعم الفني وهما يجهزوهالك.', 409);
      fail('الاسترجاع ما كملش بسبب خطأ غير متوقع. بياناتك الحالية ما اتغيرتش.', 'جرّب تاني، ولو الخطأ تكرر ابعت ملف server.log من مجلد بيانات البرنامج للدعم الفني.', 500);
    }
    const { audit } = await import('../common/audit');
    await audit(this.db, { action: 'backup_restore', ref: file, detail: `استرجاع النسخة الاحتياطية ${file}` });
    // notInFile says which tables this file never carried (an old file, or a table the backup did not know yet):
    // those kept this machine's rows. The app can tell the owner instead of letting it believe the file covered them.
    return { restored: file, notInFile };
  }
}
