import { Controller, Get } from '@nestjs/common';
import { Need } from '../auth/guard';
import { lanAddress } from '../tls';
import { networkInterfaces } from 'node:os';

/** عنوان الجهاز في الشبكة وبورتاته: الشاشة بتعرض منها لينك تحميل الشهادة وكود QR للموبايل. */
@Controller('network')
export class NetworkController {
  @Need('settings') @Get() info() {
    const addresses: string[] = [];
    for (const list of Object.values(networkInterfaces())) {
      for (const a of list ?? []) if (a.family === 'IPv4' && !a.internal) addresses.push(a.address);
    }
    const httpPort = Number(process.env.PORT ?? 3100);
    const httpsPort = Number(process.env.HTTPS_PORT ?? httpPort + 1);
    return { httpPort, httpsPort, addresses, address: lanAddress() ?? addresses[0] ?? null };
  }
}
