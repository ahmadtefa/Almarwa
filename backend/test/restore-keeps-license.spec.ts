import { Test } from '@nestjs/testing';
import { mkdtempSync, copyFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupService } from '../src/backup/backup.service';

describe('restore never replaces this PC\'s activation / trial start', () => {
  it('keeps licenseState and trialStart, and brings back the backup data', async () => {
    process.env.BACKUP_DIR = mkdtempSync(join(tmpdir(), 'almarwa-bk-'));
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = m.createNestApplication(); await app.init();
    const db = app.get(PrismaService), bk = app.get(BackupService);
    await db.$executeRawUnsafe('TRUNCATE "SaleReturnLine","SaleReturn","StockMove","SaleLine","Sale","PartyEntry","Expense","Shift","ItemUnit","ItemImage","Item","Category","Counter","Setting","User","Party","ExpenseCategory" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.category.create({ data: { name: 'من النسخة', activityId: 1 } });
    // النسخة جاية من جهاز محدّث، ففيها علامة إنه وقّع صف ترخيصه
    await db.setting.createMany({ data: [{ key: 'licenseStateSigned', value: '1' }] });
    const made = await bk.create();
    await db.category.deleteMany();
    await db.setting.createMany({ data: [{ key: 'licenseState', value: 'ACTIVATED-HERE' }, { key: 'trialStart', value: '2026-01-01T00:00:00.000Z' }, { key: 'machineUuid', value: 'THIS-PC-UUID' }] });
    // والجهاز ده لسه على صف قديم من غير علامة، فلو العلامة رجعت مع النسخة صفه عمره ما هيتوقّع
    await db.setting.deleteMany({ where: { key: 'licenseStateSigned' } });
    await bk.restore(made.file);
    expect((await db.category.findMany()).map(c => c.name)).toEqual(['من النسخة']);
    expect((await db.setting.findUnique({ where: { key: 'licenseState' } }))!.value).toBe('ACTIVATED-HERE');
    expect((await db.setting.findUnique({ where: { key: 'trialStart' } }))!.value).toBe('2026-01-01T00:00:00.000Z');
    expect((await db.setting.findUnique({ where: { key: 'machineUuid' } }))!.value).toBe('THIS-PC-UUID');
    // علامة التوقيع محلية: مابتجيلش من نسخة جهاز تاني
    expect(await db.setting.findUnique({ where: { key: 'licenseStateSigned' } })).toBeNull();
    await app.close();
  });
});
