import { Test } from '@nestjs/testing';
import { mkdtempSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { gzipSync, gunzipSync } from 'node:zlib';
import { readFileSync } from 'node:fs';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupService } from '../src/backup/backup.service';

describe('restore from a file chosen on disk', () => {
  it('imports a backup file, restores it, and refuses a file that is not a backup', async () => {
    process.env.BACKUP_DIR = mkdtempSync(join(tmpdir(), 'almarwa-bk-'));
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService), bk = app.get(BackupService);
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","PartyEntry","Expense","Shift","ItemUnit","ItemImage","Item","Category","Counter","Setting","User","Party","ExpenseCategory" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.category.create({ data: { name: 'من ملف', activityId: 1 } });
    const made = await bk.create();
    const gz = readFileSync(join(process.env.BACKUP_DIR!, made.file));
    expect(Buffer.from(bk.readFile(made.file).data, 'base64').equals(gz)).toBe(true);
    expect(() => bk.readFile('../x.json.gz')).toThrow();
    await db.category.deleteMany();
    const imp = bk.importFile(gz.toString('base64'));
    expect(imp.file).toMatch(/^almarwa-a1-import-.*\.json\.gz$/);
    await bk.restore(imp.file);
    expect((await db.category.findMany()).map(c => c.name)).toEqual(['من ملف']);
    expect(() => bk.importFile(Buffer.from('hello').toString('base64'))).toThrow();
    expect(() => bk.importFile(gzipSync(Buffer.from('{"version":2}')).toString('base64'))).toThrow();
    await app.close();
  });

  it('restores a copy from another machine and leaves the log exactly as it was', async () => {
    process.env.BACKUP_DIR = mkdtempSync(join(tmpdir(), 'almarwa-bk-'));
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService), bk = app.get(BackupService);
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","PartyEntry","Expense","Shift","ItemUnit","ItemImage","Item","Category","Counter","Setting","User","Party","ExpenseCategory","AuditLog" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    // the target PC already used its audit sequence: activity 2 holds rows with the same ids the file carries
    await db.activity.create({ data: { name: 'نشاط تاني' } });
    // raw insert: the scoped prisma writes always land on the current activity, and this row must sit on the other one
    await db.$executeRawUnsafe(`INSERT INTO "AuditLog" (id, "activityId", "userName", action, detail) VALUES (1, 2, 'admin', 'user_edit', 'سطر قديم على الجهاز')`);
    const empty: Record<string, any[]> = {};
    for (const t of ['User', 'Setting', 'Category', 'Party', 'Item', 'ItemImage', 'ItemUnit', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockMove', 'ExpenseCategory', 'Expense', 'StockAlert', 'StockBatch', 'PartyEntry', 'Counter', 'DrawerMove', 'ItemPriceLog', 'LoyaltyEvent', 'LoyaltyReset']) empty[t] = [];
    empty.AuditLog = [
      { id: 1, activityId: 1, userId: null, userName: 'admin', action: 'item_price', ref: '5', detail: 'سطر من نسخة جهاز تاني', amountPiasters: null, at: new Date().toISOString() },
      { id: 2, activityId: 1, userId: null, userName: 'admin', action: 'sale', ref: '3', detail: 'بيع من نسخة جهاز تاني', amountPiasters: 500, at: new Date().toISOString() },
    ];
    const { writeFileSync } = await import('node:fs');
    writeFileSync(join(process.env.BACKUP_DIR!, 'almarwa-a1-other-machine.json.gz'), gzipSync(Buffer.from(JSON.stringify({ version: 2, activityId: 1, activityName: 'الأساسي', createdAt: new Date().toISOString(), data: empty }))));
    await bk.restore('almarwa-a1-other-machine.json.gz');
    // raw read: the scoped prisma client only sees the current activity, and the kept local row sits on the other one
    const audit = await db.$queryRawUnsafe('SELECT id, detail FROM "AuditLog" ORDER BY id') as any[];
    // السجل ما بيتلمسش في الاستعادة: الصف المحلي بيفضل زي ما هو، ومفيش صف من الملف بيتدخل —
    // السجل بيتكتب من البرنامج بس، عشان ملف نسخة ما يقدرش يزوّر أو يمسح سطر
    expect(audit.find(a => a.id === 1)?.detail).toBe('سطر قديم على الجهاز');
    expect(audit.some(a => a.detail === 'بيع من نسخة جهاز تاني')).toBe(false);
    await app.close();
  });

  it('a file whose row ids collide with another activity is refused in Arabic (never a bare 500) and changes nothing', async () => {
    process.env.BACKUP_DIR = mkdtempSync(join(tmpdir(), 'almarwa-bk-'));
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService), bk = app.get(BackupService);
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","PartyEntry","Expense","Shift","ItemUnit","ItemImage","Item","Category","Counter","Setting","User","Party","ExpenseCategory","AuditLog" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.activity.create({ data: { name: 'نشاط تاني' } });
    // one id sequence per table serves the whole machine: the other activity already holds category id 1
    await db.$executeRawUnsafe(`INSERT INTO "Category" (id, "activityId", name) VALUES (1, 2, 'فئة النشاط التاني')`);
    await db.$executeRawUnsafe(`SELECT setval(pg_get_serial_sequence('"Category"','id'), 10, false)`);
    await db.category.create({ data: { name: 'فئتي الحالية', activityId: 1 } });
    const empty: Record<string, any[]> = {};
    for (const t of ['User', 'Setting', 'Party', 'Item', 'ItemImage', 'ItemUnit', 'Shift', 'Sale', 'SaleLine', 'SaleReturn', 'SaleReturnLine', 'Purchase', 'PurchaseLine', 'PurchaseReturn', 'PurchaseReturnLine', 'StockMove', 'ExpenseCategory', 'Expense', 'StockAlert', 'StockBatch', 'PartyEntry', 'Counter', 'DrawerMove', 'ItemPriceLog', 'LoyaltyEvent', 'LoyaltyReset', 'AuditLog']) empty[t] = [];
    // a copy from another machine (or a generated file) can carry ids that the other activity already uses here
    empty.Category = [{ id: 1, activityId: 1, name: 'فئة من نسخة جهاز تاني' }];
    const { writeFileSync } = await import('node:fs');
    writeFileSync(join(process.env.BACKUP_DIR!, 'almarwa-a1-collide.json.gz'), gzipSync(Buffer.from(JSON.stringify({ version: 2, activityId: 1, activityName: 'الأساسي', createdAt: new Date().toISOString(), data: empty }))));
    const err = await bk.restore('almarwa-a1-collide.json.gz').then(() => null, (e: any) => e);
    expect(err?.getStatus?.()).toBe(409);
    expect(String(err?.message ?? '')).toContain('ما اتغيرتش');
    const cats = await db.$queryRawUnsafe('SELECT id, "activityId", name FROM "Category" ORDER BY id') as any[];
    expect(cats.length).toBe(2); // the local rows of both activities survive, nothing from the file landed
    expect(cats.some(c => c.name === 'فئة من نسخة جهاز تاني')).toBe(false);
    await app.close();
  });
});
