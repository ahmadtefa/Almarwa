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
});
