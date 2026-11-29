import { Body, Controller, Delete, Get, Put, Req } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { fail } from '../common/errors';

/** Self-service only: every user sets his own picture. There is deliberately no target user id. */
@Controller('profile/photo')
export class ProfileController {
  constructor(private db: PrismaService) {}
  @Get() async get(@Req() r: any) {
    const u = await this.db.user.findUnique({ where: { id: r.user.sub }, select: { photo: true } });
    return { data: u?.photo ?? null };
  }
  @Put() async set(@Req() r: any, @Body() b: { data?: string }) {
    const data = String(b?.data ?? '');
    if (!/^[A-Za-z0-9+/=]+$/.test(data) || data.length > 400_000) fail('الصورة غير صالحة أو كبيرة.', 'اختار صورة PNG أو JPG أصغر.');
    const head = Buffer.from(data.slice(0, 16), 'base64');
    const png = head.subarray(0, 4).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47])), jpg = head[0] === 0xff && head[1] === 0xd8;
    if (!png && !jpg) fail('الملف ده مش صورة PNG أو JPG.', 'اختار صورة بصيغة PNG أو JPG.');
    await this.db.user.update({ where: { id: r.user.sub }, data: { photo: data } });
    return { ok: true };
  }
  @Delete() async clear(@Req() r: any) {
    await this.db.user.update({ where: { id: r.user.sub }, data: { photo: null } });
    return { ok: true };
  }
}
