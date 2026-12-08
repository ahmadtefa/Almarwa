import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { join } from 'node:path';
import * as bcrypt from 'bcryptjs';
import { AppModule } from '../src/app.module';
import { AuthService } from '../src/auth/auth.service';
import { PrismaService } from '../src/prisma.service';

/**
 * صاحب المحل بينسى كلمة مروره. إعادة التعيين بتحصل من الجهاز نفسه (بند في أيقونة التِري أو reset-owner.cmd)،
 * وبتغيّر صف المالك بس وبتسجل سطر واحد في سجل العمليات. أي حاجة تانية في قاعدة البيانات بتفضل زي ما هي.
 */
// نفس الملف اللي الأمر بينادي عليه: CommonJS عشان الاختبار يقدر يحمّله مباشرة
const { resetOwner: resetOwnerCore } = require(join(__dirname, '..', '..', 'installer', 'server', 'reset-owner-core.js'));

describe('owner password reset from the machine', () => {
  let app: INestApplication, db: PrismaService;
  const resetOwner = (q: any, p: string, h: any) => resetOwnerCore(q, p, h);
  const query = (sql: string, params: any[]) => db.$queryRawUnsafe(sql, ...params) as Promise<any[]>;
  const owner = () => db.user.findFirstOrThrow({ where: { role: 'OWNER' } });
  const auditCount = () => db.auditLog.count({ where: { action: 'owner_password_reset' } });

  beforeAll(async () => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.init(); db = app.get(PrismaService);
    await db.$executeRawUnsafe('TRUNCATE "AuditLog","User" RESTART IDENTITY CASCADE');
    await app.get(AuthService).onModuleInit();
    await db.user.updateMany({ data: { mustChangePassword: false } });
  });
  afterAll(async () => { await app.close(); });

  it('a short password changes nothing and writes no audit line', async () => {
    const before = await owner();
    const res = await resetOwner(query, '123', (p: string) => bcrypt.hash(p, 10));
    expect(res.ok).toBe(false);
    expect(res.message).toContain('6');
    const after = await owner();
    expect(after.passwordHash).toBe(before.passwordHash);
    expect(await auditCount()).toBe(0);
  });

  it('the owner password is replaced, the login works with it, and the log says who did it', async () => {
    const before = await owner();
    const res = await resetOwner(query, 'shop-2026', (p: string) => bcrypt.hash(p, 10));
    expect(res.ok).toBe(true);
    expect(res.changed).toBe(1);
    expect(res.logged).toBe(1);
    const after = await owner();
    expect(after.id).toBe(before.id);
    expect(after.passwordHash).not.toBe(before.passwordHash);
    expect(bcrypt.compareSync('shop-2026', after.passwordHash)).toBe(true);
    expect(after.mustChangePassword).toBe(false);
    expect(after.active).toBe(true);
    const log = await db.auditLog.findFirstOrThrow({ where: { action: 'owner_password_reset' } });
    expect(log.userName).toBe('صيانة الجهاز');
    expect(log.detail).toContain('كلمة مرور المالك');
    expect(log.at).toBeTruthy();
  });

  it('nobody else is touched: the cashier keeps the same password and the counts do not move', async () => {
    const cashier = await db.user.create({ data: { username: 'cash-1', fullName: 'كاشير', role: 'CASHIER', passwordHash: bcrypt.hashSync('cash-123', 10) } });
    const users = await db.user.count();
    const parties = await db.party.count();
    const sales = await db.sale.count();
    const res = await resetOwner(query, 'another-2026', (p: string) => bcrypt.hash(p, 10));
    expect(res.ok).toBe(true);
    const still = await db.user.findUniqueOrThrow({ where: { id: cashier.id } });
    expect(still.passwordHash).toBe(cashier.passwordHash);
    expect(still.mustChangePassword).toBe(cashier.mustChangePassword);
    expect(await db.user.count()).toBe(users);
    expect(await db.party.count()).toBe(parties);
    expect(await db.sale.count()).toBe(sales);
    expect(await auditCount()).toBe(2); // سطر لكل إعادة تعيين، ومفيش سطر زيادة
  });
});
