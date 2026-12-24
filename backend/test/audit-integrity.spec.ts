import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { audit, lastAuditFailure } from '../src/common/audit';
import { BackupService } from '../src/backup/backup.service';
import { gzipSync, gunzipSync } from 'zlib';
import { writeFileSync } from 'fs';
import { join } from 'path';

/** «سجل العمليات»: كل رفض صلاحية بيتسجل، السجل ما يتعدلش ولا يتمسح، والاستعادة ما بتلمسوش. */
describe('audit trail integrity', () => {
  let app: INestApplication, db: PrismaService, h: any, owner = '', cashier = '';
  const au = (t = owner) => ({ Authorization: `Bearer ${t}` });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService); h = app.getHttpServer();
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","SaleLine","Sale","Shift","Item","Party","PartyEntry","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    const l = await request(h).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    owner = l.body.token;
    if (l.body.mustChangePassword) {
      await request(h).post('/auth/change-password').set(au()).send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-x' }).expect(201);
      owner = (await request(h).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-x' })).body.token;
    }
    // كاشير عنده بيع ومرتجع بس — مفيش تقارير ولا إعدادات
    await request(h).post('/users').set(au()).send({ fullName: 'كاشير', username: 'cash1', password: 'Cash-2026-x', role: 'CASHIER', perms: ['sell', 'return'] }).expect(201);
    // أول دخول بيفرض تغيير كلمة السر — بنغيّرها زي ما الكاشير بيعمل في المحل
    const first = (await request(h).post('/auth/login').send({ username: 'cash1', password: 'Cash-2026-x' })).body;
    await request(h).post('/auth/change-password').set({ Authorization: `Bearer ${first.token}` })
      .send({ oldPassword: 'Cash-2026-x', newPassword: 'Cash-2026-y' }).expect(201);
    cashier = (await request(h).post('/auth/login').send({ username: 'cash1', password: 'Cash-2026-y' })).body.token;
  });
  afterAll(async () => { await app.close(); });

  it('a refused permission leaves a line: who, which screen, and what was needed', async () => {
    const before = await db.auditLog.count({ where: { action: 'perm_denied' } });
    await request(h).get('/reports/stock-value').set(au(cashier)).expect(403);
    const rows = await db.auditLog.findMany({ where: { action: 'perm_denied' }, orderBy: { id: 'desc' } });
    expect(rows.length).toBe(before + 1);
    const r = rows[0];
    expect(r.userName).toBe('كاشير');
    expect(r.ref).toContain('/reports/stock-value');
    expect(r.detail).toContain('تقارير');
    expect(r.at).toBeInstanceOf(Date);
  });

  it('a log row cannot be rewritten or deleted — the database refuses it', async () => {
    const row = await db.auditLog.findFirst({ orderBy: { id: 'desc' } });
    await expect(db.auditLog.update({ where: { id: row!.id }, data: { detail: 'متغيّر' } })).rejects.toBeTruthy();
    await expect(db.auditLog.delete({ where: { id: row!.id } })).rejects.toBeTruthy();
    const again = await db.auditLog.findUnique({ where: { id: row!.id } });
    expect(again!.detail).toBe(row!.detail);
  });

  it('a restore leaves the log alone: rows stay, and the file brings none in', async () => {
    const beforeIds = (await db.auditLog.findMany({ select: { id: true } })).map(r => r.id).sort();
    const made = (await request(h).post('/backup/now').set(au()).expect(201)).body;
    const b64 = (await request(h).get(`/backup/file/${made.file}`).set(au()).expect(200)).body.data as string;
    const snap = JSON.parse(gunzipSync(Buffer.from(b64, 'base64')).toString());
    expect(Array.isArray(snap.data.AuditLog)).toBe(true);
    snap.data.AuditLog = [{ id: 999999, activityId: 1, userName: 'مزوّر', action: 'sale_void', ref: 'x', detail: 'من الملف', at: new Date().toISOString() }];
    const forged = 'almarwa-a1-forged-test.json.gz';
    writeFileSync(join(app.get(BackupService).dir(), forged), gzipSync(Buffer.from(JSON.stringify(snap))));
    await request(h).post('/backup/restore').set(au()).send({ file: forged }).expect(201);
    // مفيش صف قديم اتشال، ومفيش صف من الملف دخل — السطر الوحيد الجديد هو سطر الاستعادة نفسه
    const afterIds = (await db.auditLog.findMany({ select: { id: true, action: true } }));
    for (const id of beforeIds) expect(afterIds.some(r => r.id === id)).toBe(true);
    expect(afterIds.some(r => r.id === 999999)).toBe(false);
    expect(afterIds.filter(r => !beforeIds.includes(r.id)).map(r => r.action)).toEqual(['backup_restore']);
  });

  it('the owner sees a failed log write instead of losing it', async () => {
    const ok = (await request(h).get('/audit/status').set(au()).expect(200)).body;
    expect(ok.ok).toBe(true);
    const broken = { $executeRaw: async () => { throw new Error('القرص ممتلئ'); } } as any;
    await audit(broken, { action: 'sale_void', userId: null });
    expect(lastAuditFailure()).not.toBeNull();
    expect(lastAuditFailure()!.message).toContain('القرص ممتلئ');
    const bad = (await request(h).get('/audit/status').set(au()).expect(200)).body;
    expect(bad.ok).toBe(false);
    expect(bad.lastFailure.action).toBe('sale_void');
  });
});
