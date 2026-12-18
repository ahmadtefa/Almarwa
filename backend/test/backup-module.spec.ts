import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { gunzipSync } from 'zlib';
import { existsSync, rmSync } from 'fs';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupController } from '../src/backup/backup.controller';

/** النسخ الاحتياطي من الموديول نفسه: إنشاء وقراءة واستيراد، والحماية من الملفات الغريبة. */
describe('backup module: النسخة الاحتياطية', () => {
  const dir = '/tmp/almwa-backup-spec';
  let app: INestApplication, db: PrismaService, ctl: BackupController, file = '';

  beforeAll(async () => {
    process.env.BACKUP_DIR = dir;
    rmSync(dir, { recursive: true, force: true });
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init();
    db = app.get(PrismaService); ctl = app.get(BackupController);
    await db.$executeRawUnsafe('TRUNCATE "SaleLine","Sale","Shift","Item","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.item.create({ data: { activityId: 1, name: 'شاي', pricePiasters: 1000, costPiasters: 700, stock: 5 } });
  });
  afterAll(async () => { await app.close(); delete process.env.BACKUP_DIR; });

  it('نسخة الآن: بتتكتب على الفولدر وبتترجع أعداد الصفوف', async () => {
    const out = await ctl.now();
    file = out.file;
    expect(file).toMatch(/^almarwa-a\d+-.*\.json\.gz$/);
    expect(existsSync(`${dir}/${file}`)).toBe(true);
    expect(out.rows.Item).toBeGreaterThan(0);
    expect(out.bytes).toBeGreaterThan(0);
  });

  it('القايمة: النسخة الجديدة أول واحدة', async () => {
    const rows = ctl.list();
    expect(rows[0].file).toBe(file);
    expect(rows[0].auto).toBe(false);
  });

  it('قراءة النسخة: بترجع ملف مضغوط فيه بيانات النشاط', async () => {
    const r = ctl.file(file);
    const snap = JSON.parse(gunzipSync(Buffer.from(r.data, 'base64')).toString());
    expect(snap.version).toBe(2);
    expect(snap.activityId).toBe(1);
    expect(Array.isArray(snap.data.Item)).toBe(true);
    expect(snap.data.Item.some((i: any) => i.name === 'شاي')).toBe(true);
  });

  it('استيراد نسخة من برّه: بتتحفظ في القايمة باسم مستورد', async () => {
    const r = ctl.file(file);
    const out = ctl.import({ data: r.data });
    expect(out.file).toContain('import');
    expect(ctl.list().some(f => f.file === out.file)).toBe(true);
  });

  it('ملف مش نسخة احتياطية: بيترفض برسالة عربية تقول الحل', async () => {
    expect(() => ctl.import({ data: Buffer.from('مش نسخة').toString('base64') })).toThrow(/نسخة احتياطية/);
  });

  it('اسم ملف غريب: بيترفض (مفيش خروج بره فولدر النسخ)', async () => {
    expect(() => ctl.file('../../etc/passwd')).toThrow(/مش موجود/);
    expect(() => ctl.file('almarwa-a1-x.json.gz')).toThrow(/مش موجود/);
  });

  it('استرجاع وفيه وردية مفتوحة: بيترفض ويقول اقفل الوردية', async () => {
    await db.shift.create({ data: { activityId: 1, userId: (await db.user.findFirst({ where: { username: 'admin' } }))!.id, floatPiasters: 0 } });
    await expect(ctl.restore({ file })).rejects.toThrow(/وردية/);
  });

  it('حالة النسخ: الفولدر وعدد النسخ المحفوظة', async () => {
    const s = await ctl.status();
    expect(s.folder).toBe(dir);
    expect(s.keep).toBeGreaterThan(0);
    expect(s.daily).toBe(true);
  });
});
