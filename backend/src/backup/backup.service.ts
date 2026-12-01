import { Injectable, OnModuleInit } from '@nestjs/common';
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, unlinkSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { gunzipSync, gzipSync } from 'node:zlib';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';

// Order matters for restore (parents first).
const TABLES = ['User', 'Setting', 'Category', 'Party', 'Item', 'ItemImage', 'ItemUnit', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockMove', 'ExpenseCategory', 'Expense', 'StockAlert', 'PartyEntry', 'Counter'] as const;
const DELEGATE: Record<string, string> = { User: 'user', Setting: 'setting', Category: 'category', Party: 'party', PartyEntry: 'partyEntry', Item: 'item', ItemImage: 'itemImage', ItemUnit: 'itemUnit', Shift: 'shift', Sale: 'sale', SaleLine: 'saleLine', SaleReturn: 'saleReturn', SaleReturnLine: 'saleReturnLine', Purchase: 'purchase', PurchaseLine: 'purchaseLine', PurchaseReturn: 'purchaseReturn', PurchaseReturnLine: 'purchaseReturnLine', StockMove: 'stockMove', ExpenseCategory: 'expenseCategory', Expense: 'expense', StockAlert: 'stockAlert', Counter: 'counter' };
const DATE_FIELDS = ['at', 'openedAt', 'closedAt', 'returnedAt', 'badgeSetAt', 'updatedAt', 'createdAt', 'voidedAt'];
/** Settings that belong to THIS PC (activation / trial start): a restored copy must never replace them. */
// machineUuid too: the machine id is derived from it, so replacing it would unbind an activation made on this PC.
const KEEP_LOCAL = ['licenseState', 'trialStart', 'machineUuid'];
const KEEP = 7; // last 7 automatic (daily) and, separately, last 7 manual / before-restore copies

@Injectable()
export class BackupService implements OnModuleInit {
  constructor(private db: PrismaService) {}
  lastError: string | null = null;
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

  list() {
    return readdirSync(this.dir()).filter(f => /^almarwa-.*\.json\.gz$/.test(f))
      .map(f => { const st = statSync(join(this.dir(), f)); return { file: f, bytes: st.size, at: st.mtime.toISOString(), auto: f.startsWith('almarwa-auto-') }; })
      .sort((a, b) => (a.at < b.at ? 1 : a.at > b.at ? -1 : 0));
  }

  status() { return { folder: this.dir(), lastError: this.lastError, keep: KEEP, daily: true }; }

  /** Once a day: if no automatic copy was made today (shop's local date), make one. Checked hourly, so a PC that was off at night still gets today's copy. */
  async autoIfDue() {
    const day = (d: Date) => `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`;
    const last = this.list().find(f => f.auto);
    if (last && day(new Date(last.at)) === day(new Date())) return;
    await this.create(true);
    this.lastError = null;
  }

  async snapshot() {
    const data: Record<string, any[]> = {};
    await this.db.$transaction(async tx => {
      for (const t of TABLES) data[t] = await (tx as any)[DELEGATE[t]].findMany();
    }, { isolationLevel: 'RepeatableRead' });
    return { version: 1, createdAt: new Date().toISOString(), data };
  }

  /** Writes a backup, verifies it by reading it back, and only then removes old ones (keeps last 3). */
  async create(auto = false) {
    const snap = await this.snapshot();
    const name = `almarwa-${auto ? 'auto-' : ''}${snap.createdAt.replace(/[:.]/g, '-')}.json.gz`;
    const path = join(this.dir(), name);
    writeFileSync(path, gzipSync(Buffer.from(JSON.stringify(snap))));
    const back = JSON.parse(gunzipSync(readFileSync(path)).toString());
    const ok = TABLES.every(t => back.data[t]?.length === snap.data[t].length);
    if (!ok) { unlinkSync(path); fail('النسخة الاحتياطية طلعت ناقصة.', 'اتأكد من مساحة القرص الفاضية وجرّب تاني. النسخ القديمة لسه موجودة.', 500); }
    for (const kind of [true, false]) for (const old of this.list().filter(f => f.auto === kind).slice(KEEP)) unlinkSync(join(this.dir(), old.file));
    return { file: name, bytes: statSync(path).size, rows: Object.fromEntries(TABLES.map(t => [t, snap.data[t].length])) };
  }

  /** Saves a backup file picked from disk (base64 of the .json.gz) into the backups folder so it can be restored like any other copy. */
  importFile(b64: string) {
    let buf: Buffer;
    try { buf = Buffer.from(String(b64 ?? ''), 'base64'); } catch { buf = Buffer.alloc(0); }
    let snap: any = null;
    try { snap = JSON.parse(gunzipSync(buf).toString()); } catch { /* not a backup */ }
    if (!snap || snap.version !== 1 || !snap.data || typeof snap.data !== 'object')
      fail('الملف ده مش نسخة احتياطية من المروه.', 'اختار ملف اسمه بيبدأ بـ almarwa- وينتهي بـ .json.gz (من «نسخة احتياطية الآن» أو الملف التجريبي).');
    const name = `almarwa-import-${new Date().toISOString().replace(/[:.]/g, '-')}.json.gz`;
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
    try { snap = JSON.parse(gunzipSync(readFileSync(join(this.dir(), file))).toString()); } catch { snap = null; }
    if (!snap || !snap.data || !TABLES.every(t => Array.isArray(snap.data[t]) || ['ItemImage', 'ItemUnit', 'Party', 'PartyEntry', 'SaleReturn', 'SaleReturnLine', 'ExpenseCategory', 'Expense', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockAlert'].includes(t)))
      fail('ملف النسخة دي تالف ومينفعش نرجّعه. بياناتك الحالية ما اتغيرتش.', 'اختار نسخة تانية من القايمة (الأحدث اللي قبلها).');
    if (snap.version !== 1) fail('النسخة دي من إصدار مش مدعوم.', 'استخدم نسخة اتعملت من نفس البرنامج.');
    if (await this.db.shift.findFirst({ where: { closedAt: null } }))
      fail('فيه وردية مفتوحة، ومينفعش نرجّع نسخة احتياطية دلوقتي.', 'اقفل الوردية الأول من شاشة الوردية وبعدين جرّب الاسترجاع تاني.', 409);
    const local = await this.db.setting.findMany({ where: { key: { in: KEEP_LOCAL } } });
    await this.create(); // safety copy of the current state before replacing it
    await this.db.$transaction(async tx => {
      await tx.$executeRawUnsafe(`TRUNCATE ${[...TABLES].reverse().map(t => `"${t}"`).join(',')} RESTART IDENTITY CASCADE`);
      for (const t of TABLES) {
        const rows = ((snap.data[t] ?? []) as any[]).map(r => {
          for (const k of DATE_FIELDS) if (r[k]) r[k] = new Date(r[k]);
          return r;
        });
        const keep = t === 'Setting' ? rows.filter(r => !KEEP_LOCAL.includes(r.key)) : rows;
        if (keep.length) await (tx as any)[DELEGATE[t]].createMany({ data: keep });
      }
      if (local.length) await tx.setting.createMany({ data: local });
      for (const t of ['User', 'Category', 'Party', 'PartyEntry', 'Item', 'ItemUnit', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockMove', 'ExpenseCategory', 'Expense', 'StockAlert'])
        await tx.$executeRawUnsafe(`SELECT setval(pg_get_serial_sequence('"${t}"','id'), COALESCE((SELECT MAX(id) FROM "${t}"),0)+1, false)`);
    }, { timeout: 120_000 });
    return { restored: file };
  }
}
