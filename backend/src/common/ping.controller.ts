import { Controller, Get } from '@nestjs/common';
import { Public } from '../auth/guard';

/** Identifies this product on a port (used by the app to find the local server and to avoid double start). */
@Controller('ping')
export class PingController {
  @Public() @Get() ping() { return { app: 'almarwa' }; }
}
