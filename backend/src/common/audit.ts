import { activityIdOrNull } from './activity-context';

export type AuditEvent = {
  action: string; // sale_void | price_override | discount_over | return | item_price | stock_writeoff | stocktake_diff | drawer_in | drawer_out | drawer_open | user_create | user_update | user_badge | backup_restore | login_fail | perm_denied
  userId?: number | null;
  userName?: string;
  ref?: string;
  detail?: string;
  amountPiasters?: number;
};

/** The last time writing the log failed, so the owner sees it instead of losing it silently. */
export type AuditFailure = { at: string; action: string; message: string };
let lastFailure: AuditFailure | null = null;
/** The newest failure, or null while the log is being written. Read by «سجل العمليات». */
export function lastAuditFailure(): AuditFailure | null { return lastFailure; }

/**
 * Writes one row to the owner's «سجل العمليات». Raw SQL so it works inside a transaction and outside any
 * request (a failed login has no activity yet: it is recorded on the shop's first activity).
 * Never throws: the audit trail must not break the action it describes.
 */
export async function audit(db: any, e: AuditEvent) {
  try {
    const activityId = activityIdOrNull() ?? 1;
    let userName = e.userName;
    if (!userName && e.userId) userName = (await db.user.findUnique({ where: { id: e.userId }, select: { fullName: true } }))?.fullName;
    await db.$executeRaw`INSERT INTO "AuditLog" ("activityId", "userId", "userName", "action", "ref", "detail", "amountPiasters")
      VALUES (${activityId}, ${e.userId ?? null}, ${userName ?? '—'}, ${e.action}, ${e.ref ?? null}, ${e.detail ?? null}, ${e.amountPiasters ?? null})`;
  } catch (err: any) {
    // A missing audit row must never fail the sale, the restore or the login answer — but it must not vanish
    // either: the failure is kept and «سجل العمليات» shows it to the owner until the next row is written.
    lastFailure = { at: new Date().toISOString(), action: e.action, message: String(err?.message ?? err).slice(0, 300) };
    console.error(`AUDIT: تعذّر تسجيل «${e.action}» في سجل العمليات: ${lastFailure.message}`);
  }
}
