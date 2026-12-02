import { activityIdOrNull } from './activity-context';

export type AuditEvent = {
  action: string; // sale_void | price_override | discount_over | return | item_price | stock_writeoff | stocktake_diff | drawer_in | drawer_out | drawer_open | user_create | user_update | user_badge | backup_restore | login_fail
  userId?: number | null;
  userName?: string;
  ref?: string;
  detail?: string;
  amountPiasters?: number;
};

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
  } catch { /* a missing audit row must never fail the sale, the restore, or the login answer */ }
}
