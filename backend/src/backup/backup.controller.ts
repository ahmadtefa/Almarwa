import { Body, Controller, Get, Post } from '@nestjs/common';
import { BackupService } from './backup.service';
import { OwnerOnly } from '../auth/guard';

@OwnerOnly()
@Controller('backup')
export class BackupController {
  constructor(private s: BackupService) {}
  @Get() list() { return this.s.list(); }
  @Get('status') status() { return this.s.status(); }
  @Post('now') now() { return this.s.create(); }
  @Post('import') import(@Body() b: { data?: string }) { return this.s.importFile(b.data ?? ''); }
  @Post('restore') restore(@Body() b: { file: string }) { return this.s.restore(b.file); }
}
