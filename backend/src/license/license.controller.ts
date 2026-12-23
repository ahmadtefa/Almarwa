import { Body, Controller, Get, Post, Req } from '@nestjs/common';
import { LicenseService } from './license.service';
import { OwnerOnly } from '../auth/guard';

@Controller('license')
export class LicenseController {
  constructor(private s: LicenseService) {}
  /**
   * حالة الترخيص لكل مستخدم (شاشة «حول» بتعرضها)، لكن بصمة مفتاح المورّد للمالك بس: مش محتاجها
   * أي شاشة تانية، ومش حاجة تتسلّم لمستخدم عادي.
   */
  @Get() async status(@Req() req: any) {
    const state = { ...(await this.s.status(true)) };
    return req.user?.role === 'OWNER' ? { ...state, keyId: this.s.keyFingerprint() } : state;
  }
  @OwnerOnly() @Get('request') request() { return this.s.requestCode(); }
  @OwnerOnly() @Post('activate') activate(@Body() b: { code: string }) { return this.s.activate(b.code); }
}
