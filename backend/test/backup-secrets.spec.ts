import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { gunzipSync } from 'node:zlib';
import * as bcrypt from 'bcryptjs';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';
import { BackupService } from '../src/backup/backup.service';
import { pgPassword } from '../src/embedded';

/**
 * الأسرار اللي ما تسافرش مع النسخة، وباسورد قاعدة البيانات.
 *
 * النسخة الاحتياطية بتتنسخ على فلاشة وبتتاخد من المحل، فما ينفعش تشيل باسورد جهاز كيان
 * نص صريح. وفي نفس الوقت الاسترجاع لازم يفضل شغال: المستخدمون بيفضلوا في النسخة (بهاش
 * كلمات السر) عشان المحل يقدر يدخل بعد ما يرجع نسخته.
 */
describe('a backup carries the shop, not its passwords', () => {
  let app: INestApplication, db: PrismaService, dir = '', tok = '';
  const h = () => app.getHttpServer();
  const as = () => ({ Authorization: `Bearer ${tok}`, 'x-activity': '1' });

  beforeAll(async () => {
    dir = mkdtempSync(join(tmpdir(), 'almarwa-backup-'));
    process.env.BACKUP_DIR = dir;
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication();
    await app.init();
    db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "Activity","Counter","Setting","User" RESTART IDENTITY CASCADE');
    await db.$executeRawUnsafe(`INSERT INTO "Activity"(name) VALUES ('النشاط الأساسي')`);
    await app.get(AuthService).onModuleInit();
    const l = await request(h()).post('/auth/login').send({ username: 'admin', password: 'admin1234' }).expect(201);
    await request(h()).post('/auth/change-password').set({ Authorization: `Bearer ${l.body.token}` })
      .send({ oldPassword: 'admin1234', newPassword: 'Almarwa-2026-shop' }).expect(201);
    tok = l.body.token;
    // a paired till: the office's device password sits in the settings table
    await db.setting.createMany({ data: [
      { key: 'kayanPass', value: 'office-device-password' },
      { key: 'kayanUser', value: 'lite-device' },
      { key: 'kayanDevice', value: 'DEV-1' },
      { key: 'shopName', value: 'محل المروة' },
    ], skipDuplicates: true });
    // كاشير بكارت وPIN: هاشاتهم هي اللي ما ينفعش تسافر مع النسخة
    await db.user.create({ data: {
      username: 'cash-restore', fullName: 'كاشير النسخة', role: 'CASHIER', job: 'CASHIER',
      passwordHash: bcrypt.hashSync('Cashier-2026-pass', 10),
      pinHash: bcrypt.hashSync('4321', 10),
      badgeHash: bcrypt.hashSync('99CARD1234', 10),
    } });
  });

  afterAll(async () => { await app.close(); if (dir) rmSync(dir, { recursive: true, force: true }); });

  it('the file holds the shop and the users, and none of the KAYAN password', async () => {
    const made = await request(h()).post('/backup/now').set(as()).expect(201);
    const raw = gunzipSync(readFileSync(join(dir, made.body.file))).toString();
    const snap = JSON.parse(raw);
    const keys: string[] = (snap.data.Setting as any[]).map((r) => r.key);
    expect(keys).toContain('shopName');
    expect(keys).not.toContain('kayanPass');
    expect(keys).not.toContain('kayanUser');
    expect(raw).not.toContain('office-device-password');
    // the users travel as people, never as credentials: no password, PIN, card or KAYAN fingerprint
    expect((snap.data.User as any[]).length).toBeGreaterThan(0);
    for (const u of snap.data.User as any[]) {
      expect(u.username).toBeTruthy();
      for (const k of ['passwordHash', 'pinHash', 'badgeHash', 'kayanBadgeHash']) expect(u[k]).toBeUndefined();
    }
    expect(raw).not.toMatch(/\$2[aby]\$/); // ولا هاش bcrypt واحد في الملف كله
  });

  it('a user the file brings back arrives with no working password, and the owner sets a new one', async () => {
    // الكاشير موجود وقت النسخة، وبيتشال بعدها، والاسترجاع بيرجّعه — بلا كلمة سر شغالة
    const made = await request(h()).post('/backup/now').set(as()).expect(201);
    const gone = await db.user.findUnique({ where: { username: 'cash-restore' } });
    if (gone) await db.user.delete({ where: { id: gone.id } });
    await request(h()).post('/backup/restore').set(as()).send({ file: made.body.file }).expect(201);
    const back = await db.user.findUnique({ where: { username: 'cash-restore' } });
    expect(back).not.toBeNull();
    expect(back!.mustChangePassword).toBe(true);
    expect(back!.pinHash).toBeNull();
    expect(back!.badgeHash).toBeNull();
    // ومحدش يعرف الباسورد اللي اتولد، فالدخول بيه مرفوض لحد ما المالك يحط واحد
    await request(h()).post('/auth/login').send({ username: 'cash-restore', password: 'Whatever-2026-x' }).expect(401);
  });

  it('a restore still leaves the shop able to sign in with its own password', async () => {
    const made = await request(h()).post('/backup/now').set(as()).expect(201);
    await request(h()).post('/backup/restore').set(as()).send({ file: made.body.file }).expect(201);
    await request(h()).post('/auth/login').send({ username: 'admin', password: 'Almarwa-2026-shop' }).expect(201);
    // the machine that made the copy keeps its own KAYAN password: a restore never overwrites settings
    const kept = await db.setting.findUnique({ where: { key: 'kayanPass' } });
    expect(kept?.value).toBe('office-device-password');
  });
});

describe('the database password is not the same on every install', () => {
  it('a new install gets a random password, kept owner-only in its data folder', () => {
    const dir = mkdtempSync(join(tmpdir(), 'almarwa-pg-'));
    try {
      const first = pgPassword(dir, true, {} as any);
      expect(first).toMatch(/^[0-9a-f]{48}$/);
      expect(first).not.toBe('almarwa-local');
      const file = join(dir, 'pg.password');
      expect(readFileSync(file, 'utf8').trim()).toBe(first);
      if (process.platform !== 'win32') expect(statSync(file).mode & 0o077).toBe(0);
      // the next start reads the same one instead of making a new password for an existing database
      expect(pgPassword(dir, true, {} as any)).toBe(first);
    } finally { rmSync(dir, { recursive: true, force: true }); }
  });

  it('an install that already has a database keeps the password it was created with', () => {
    const dir = mkdtempSync(join(tmpdir(), 'almarwa-pg-old-'));
    try {
      expect(pgPassword(dir, false, {} as any)).toBe('almarwa-local');
      writeFileSync(join(dir, 'pg.password'), 'kept-from-before');
      expect(pgPassword(dir, false, {} as any)).toBe('kept-from-before');
    } finally { rmSync(dir, { recursive: true, force: true }); }
  });

  it('an explicit environment password wins', () => {
    const dir = mkdtempSync(join(tmpdir(), 'almarwa-pg-env-'));
    try {
      expect(pgPassword(dir, true, { ALMARWA_PG_PASSWORD: 'from-env' } as any)).toBe('from-env');
    } finally { rmSync(dir, { recursive: true, force: true }); }
  });
});
