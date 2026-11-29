import { Injectable, OnModuleInit } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import * as bcrypt from 'bcryptjs';
import { PrismaService } from '../prisma.service';
import { LicenseService } from '../license/license.service';
import { fail } from '../common/errors';

@Injectable()
export class AuthService implements OnModuleInit {
  constructor(private db: PrismaService, private jwt: JwtService, private lic: LicenseService) {}

  /** First run: create the owner. Password comes from env or must be changed at first login. */
  async onModuleInit() {
    if ((await this.db.user.count()) === 0) {
      await this.db.user.create({ data: {
        username: 'admin', fullName: 'صاحب المحل', role: 'OWNER',
        passwordHash: await bcrypt.hash(process.env.INITIAL_ADMIN_PASSWORD ?? 'admin1234', 10) } });
    }
  }

  async login(username: string, password: string) {
    const u = await this.db.user.findUnique({ where: { username } });
    if (!u || !u.active || !(await bcrypt.compare(password, u.passwordHash)))
      fail('اسم المستخدم أو كلمة المرور غير صحيحة.', 'راجع الكتابة وتأكد إن زر الحروف الكبيرة مقفول، أو اطلب من صاحب المحل يعيد ضبط كلمة المرور.', 401);
    return { token: await this.jwt.signAsync({ sub: u.id, role: u.role }), role: u.role, name: u.fullName, mustChangePassword: u.mustChangePassword };
  }

  async createUser(username: string, password: string, fullName: string, role: 'OWNER' | 'CASHIER') {
    const seats = (await this.lic.status()).seats;
    if ((await this.db.user.count({ where: { active: true } })) >= seats)
      fail(`وصلت للحد الأقصى: ${seats} مستخدم.`, 'عطّل مستخدم قديم الأول أو اطلب ترخيص أكبر.');
    if (password.length < 8) fail('كلمة المرور قصيرة.', 'اكتب 8 حروف أو أرقام على الأقل.');
    if (await this.db.user.findUnique({ where: { username } }))
      fail('اسم المستخدم موجود قبل كده.', 'اختار اسم تاني.');
    return this.db.user.create({ data: { username, fullName, role, passwordHash: await bcrypt.hash(password, 10) },
      select: { id: true, username: true, role: true, fullName: true } });
  }

  async changePassword(userId: number, oldPassword: string, newPassword: string) {
    const u = await this.db.user.findUnique({ where: { id: userId } });
    if (!u || !(await bcrypt.compare(oldPassword ?? '', u.passwordHash)))
      fail('كلمة المرور الحالية غير صحيحة.', 'اكتب كلمة المرور الحالية كما هي.');
    if (!newPassword || newPassword.length < 8) fail('كلمة المرور الجديدة قصيرة.', 'اكتب 8 حروف أو أرقام على الأقل.');
    if (newPassword === oldPassword) fail('كلمة المرور الجديدة نفس القديمة.', 'اختار كلمة مرور مختلفة.');
    await this.db.user.update({ where: { id: userId }, data: { passwordHash: await bcrypt.hash(newPassword, 10), mustChangePassword: false } });
    return { ok: true };
  }
}
