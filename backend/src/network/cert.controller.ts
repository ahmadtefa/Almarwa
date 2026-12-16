import { Controller, Get, Res } from '@nestjs/common';
import { Public } from '../auth/guard';
import { findTls } from '../tls';
import { fail } from '../common/errors';

/**
 * الشهادة اللي السيرفر عملها بنفسه، على نفس بورت الـhttp، عشان تتحمّل على الموبايل بضغطة من شاشة الإعدادات
 * أو بكود QR. محتواها مش سر: الشهادة العامة بس، والمفتاح الخاص عمره ما بيتقدّم.
 */
@Controller()
export class CertificateController {
  @Public() @Get('server.crt')
  cert(@Res() res: any) {
    const tls = findTls();
    if (!tls) fail('مفيش شهادة على السيرفر لسه.', 'شغّل السيرفر مرة، وهو بيعمل شهادة لوحده، أو حط شهادة في فولدر certs.');
    res.setHeader('Content-Type', 'application/x-x509-ca-cert');
    res.setHeader('Content-Disposition', 'attachment; filename="server.crt"');
    res.setHeader('Cache-Control', 'no-store');
    res.end(tls!.cert);
  }
}
