/**
 * قلب إعادة تعيين كلمة مرور صاحب المحل: بيحدّث صف المالك بس، وبيسجل سطر واحد في سجل العمليات،
 * في جملة واحدة (atomic) عشان مايحصلش نص شغل لو الجهاز اتقفل في النص.
 * الملف ده منفصل عن ملف التشغيل عشان الاختبارات تنادي عليه مباشرة.
 */

const RESET_ACTION = 'owner_password_reset';
const RESET_BY = 'صيانة الجهاز';
const RESET_DETAIL = 'إعادة تعيين كلمة مرور المالك من الجهاز، من غير فتح البرنامج';

// جملة واحدة: تحديث المالك، تجميع اللي اتغير، وسطر السجل. مفيش BEGIN/COMMIT يدوي.
const SQL = `
WITH up AS (
  UPDATE "User" SET "passwordHash" = $1, "mustChangePassword" = false, "active" = true
  WHERE role = 'OWNER'
  RETURNING id, username, "fullName"
), agg AS (
  SELECT count(*)::int AS changed,
         coalesce(json_agg(json_build_object('username', username, 'fullName', "fullName") ORDER BY id), '[]'::json) AS accounts
  FROM up
), log AS (
  INSERT INTO "AuditLog" ("activityId", "userName", action, detail)
  SELECT (SELECT id FROM "Activity" ORDER BY id LIMIT 1), $2, $3, $4
  WHERE (SELECT changed FROM agg) > 0 AND EXISTS (SELECT 1 FROM "Activity")
  RETURNING id
)
SELECT (SELECT changed FROM agg) AS changed,
       (SELECT count(*)::int FROM log) AS logged,
       (SELECT accounts FROM agg) AS accounts`;

/**
 * @param query (sql, params) => rows — أي حاجة بتشغّل جملة وترجّع صفوف (pg Client أو Prisma)
 * @param newPass كلمة المرور الجديدة زي ما المستخدم كتبها
 * @param hashPassword async (pass) => hash
 */
async function resetOwner(query, newPass, hashPassword) {
  const pass = String(newPass ?? '').trim();
  if (pass.length < 6) {
    return { ok: false, changed: 0, logged: 0, accounts: [], message: 'كلمة المرور لازم 6 حروف أو أرقام على الأقل. مفيش حاجة اتغيرت.' };
  }
  const hash = await hashPassword(pass);
  const rows = await query(SQL, [hash, RESET_BY, RESET_ACTION, RESET_DETAIL]);
  const r = (rows && rows[0]) || { changed: 0, logged: 0, accounts: [] };
  const changed = Number(r.changed ?? 0);
  if (!changed) {
    return { ok: false, changed: 0, logged: 0, accounts: [], message: 'مفيش حساب صاحب محل في قاعدة البيانات. مفيش حاجة اتغيرت.' };
  }
  const accounts = r.accounts ?? [];
  const who = accounts.map((a) => `${a.username} (${a.fullName})`).join('، ');
  return { ok: true, changed, logged: Number(r.logged ?? 0), accounts, message: `اتغيّرت كلمة مرور صاحب المحل. الحساب: ${who}` };
}

module.exports = { resetOwner, RESET_ACTION, RESET_BY, RESET_DETAIL };
