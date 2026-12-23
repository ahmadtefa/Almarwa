import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import request from 'supertest';
import { mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { gunzipSync } from 'node:zlib';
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
    // the users travel with their hashes, otherwise a restored shop could not sign in
    expect((snap.data.User as any[]).length).toBeGreaterThan(0);
    expect(String((snap.data.User as any[])[0].passwordHash ?? '')).toMatch(/^\$2/);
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
