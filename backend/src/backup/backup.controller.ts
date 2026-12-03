import { Body, Controller, Get, Param, Post } from '@nestjs/common';
import { BackupService } from './backup.service';
import { OwnerOnly } from '../auth/guard';

@OwnerOnly()
@Controller('backup')
export class BackupController {
  constructor(private s: BackupService) {}
  @Get() list() { return this.s.list(); }
  @Get('status') status() { return this.s.status(); }
  @Get('file/:name') file(@Param('name') name: string) { return this.s.readFile(name); }
  @Post('now') now() { return this.s.create(); }
  /** يجرّب الفولدر الخارجي (فلاشة) قبل الاعتماد عليه. */
  @Post('external-check') checkExternal(@Body() b: { dir?: string }) { return this.s.checkExternal(b?.dir); }
  @Post('import') import(@Body() b: { data?: string }) { return this.s.importFile(b.data ?? ''); }
  @Post('restore') restore(@Body() b: { file: string }) { return this.s.restore(b.file); }
}
