import { Injectable, OnModuleInit } from '@nestjs/common';
import { PrismaService } from '../prisma.service';

/**
 * «سجل العمليات» بيتقفل على مستوى قاعدة البيانات: trigger بيرفض أي تعديل أو حذف على "AuditLog"،
 * فالسطر ما يتغيّرش من البرنامج ولا من استعلام غلط ولا من استعادة. الإضافة بس هي المسموحة.
 * لو التركيب فشل، البرنامج بيفضل شغال والسطر بيتكتب في اللوج — القفل مش بيوقف البيع.
 */
export async function ensureAuditLock(db: PrismaService) {
  try {
    await db.$executeRawUnsafe(`CREATE OR REPLACE FUNCTION audit_log_immutable() RETURNS trigger AS $$
      BEGIN
        RAISE EXCEPTION 'AuditLog is append-only: % is refused', TG_OP;
      END; $$ LANGUAGE plpgsql`);
    await db.$executeRawUnsafe(`DROP TRIGGER IF EXISTS audit_log_immutable ON "AuditLog"`);
    await db.$executeRawUnsafe(`CREATE TRIGGER audit_log_immutable BEFORE UPDATE OR DELETE ON "AuditLog" FOR EACH ROW EXECUTE FUNCTION audit_log_immutable()`);
  } catch (e: any) {
    console.error(`AUDIT: تعذّر تركيب قفل السجل: ${e?.message ?? e}`);
  }
}

/**
 * بيركّب القفل مرة واحدة لما البرنامج يقوم — وبيتركّب في التستات كمان لأنها بتبني نفس الموديول.
 */
@Injectable()
export class AuditLockService implements OnModuleInit {
  constructor(private db: PrismaService) {}
  async onModuleInit() { await ensureAuditLock(this.db); }
}
