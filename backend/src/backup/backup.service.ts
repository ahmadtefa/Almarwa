import { Injectable, OnModuleInit } from '@nestjs/common';
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, unlinkSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { gunzipSync, gzipSync } from 'node:zlib';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';

// Order matters for restore (parents first).
const TABLES = ['User', 'Setting', 'Category', 'Item', 'ItemImage', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'StockMove', 'Counter'] as const;
const DELEGATE: Record<string, string> = { User: 'user', Setting: 'setting', Category: 'category', Item: 'item', ItemImage: 'itemImage', Shift: 'shift', Sale: 'sale', SaleLine: 'saleLine', SaleReturn: 'saleReturn', SaleReturnLine: 'saleReturnLine', StockMove: 'stockMove', Counter: 'counter' };
const DATE_FIELDS = ['at', 'openedAt', 'closedAt', 'returnedAt', 'badgeSetAt', 'updatedAt'];
const KEEP = 3;

@Injectable()
export class BackupService implements OnModuleInit {
  constructor(private db: PrismaService) {}
  dir() {
    const d = process.env.BACKUP_DIR ?? join(process.env.ALMARWA_DATA ?? join(homedir(), '.almarwa'), 'backups');
    mkdirSync(d, { recursive: true });
    return d;
  }

  onModuleInit() {
    if (process.env.NODE_ENV === 'test' || process.env.AUTO_BACKUP === 'off') return;
    const tick = () => this.autoIfDue().catch(e => console.error('auto backup failed:', e?.message));
    setTimeout(tick, 60_000).unref();
    setInterval(tick, 3600_000).unref();
  }

  list() {
    return readdirSync(this.dir()).filter(f => /^almarwa-.*\.json\.gz$/.test(f)).sort().reverse()
      .map(f => ({ file: f, bytes: statSync(join(this.dir(), f)).size }));
  }

  /** Weekly by default (BACKUP_DAYS). Cluster-safe enough: file existence check with day-stamped name. */
  async autoIfDue() {
    const days = Number(process.env.BACKUP_DAYS ?? 7);
    const last = this.list()[0];
    if (last && Date.now() - statSync(join(this.dir(), last.file)).mtimeMs < days * 86400_000) return;
    await this.create();
  }

  async snapshot() {
    const data: Record<string, any[]> = {};
    await this.db.$transaction(async tx => {
      for (const t of TABLES) data[t] = await (tx as any)[DELEGATE[t]].findMany();
    }, { isolationLevel: 'RepeatableRead' });
    return { version: 1, createdAt: new Date().toISOString(), data };
  }

  /** Writes a backup, verifies it by reading it back, and only then removes old ones (keeps last 3). */
  async create() {
    const snap = await this.snapshot();
    const name = `almarwa-${snap.createdAt.replace(/[:.]/g, '-')}.json.gz`;
    const path = join(this.dir(), name);
    writeFileSync(path, gzipSync(Buffer.from(JSON.stringify(snap))));
    const back = JSON.parse(gunzipSync(readFileSync(path)).toString());
    const ok = TABLES.every(t => back.data[t]?.length === snap.data[t].length);
    if (!ok) { unlinkSync(path); fail('النسخة الاحتياطية طلعت ناقصة.', 'اتأكد من مساحة القرص الفاضية وجرّب تاني. النسخ القديمة لسه موجودة.', 500); }
    for (const old of this.list().slice(KEEP)) unlinkSync(join(this.dir(), old.file));
    return { file: name, bytes: statSync(path).size, rows: Object.fromEntries(TABLES.map(t => [t, snap.data[t].length])) };
  }

  async restore(file: string) {
    if (!/^almarwa-[\w-]+\.json\.gz$/.test(file) || !existsSync(join(this.dir(), file)))
      fail('ملف النسخة الاحتياطية مش موجود.', 'اختار ملف من قائمة النسخ المتاحة.', 404);
    const snap = JSON.parse(gunzipSync(readFileSync(join(this.dir(), file))).toString());
    if (snap.version !== 1) fail('النسخة دي من إصدار مش مدعوم.', 'استخدم نسخة اتعملت من نفس البرنامج.');
    if (await this.db.shift.findFirst({ where: { closedAt: null } }))
      fail('فيه وردية مفتوحة، ومينفعش نرجّع نسخة احتياطية دلوقتي.', 'اقفل الوردية الأول من شاشة الوردية وبعدين جرّب الاسترجاع تاني.', 409);
    await this.create(); // safety copy of the current state before replacing it
    await this.db.$transaction(async tx => {
      await tx.$executeRawUnsafe(`TRUNCATE ${[...TABLES].reverse().map(t => `"${t}"`).join(',')} RESTART IDENTITY CASCADE`);
      for (const t of TABLES) {
        const rows = ((snap.data[t] ?? []) as any[]).map(r => {
          for (const k of DATE_FIELDS) if (r[k]) r[k] = new Date(r[k]);
          return r;
        });
        if (rows.length) await (tx as any)[DELEGATE[t]].createMany({ data: rows });
      }
      for (const t of ['User', 'Category', 'Item', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'StockMove'])
        await tx.$executeRawUnsafe(`SELECT setval(pg_get_serial_sequence('"${t}"','id'), COALESCE((SELECT MAX(id) FROM "${t}"),0)+1, false)`);
    }, { timeout: 120_000 });
    return { restored: file };
  }
}
