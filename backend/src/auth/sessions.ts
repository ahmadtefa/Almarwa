import { randomBytes } from 'node:crypto';
import { PrismaService } from '../prisma.service';

/**
 * The sessions a user has open right now. Every token carries its own id (jti) and the guard refuses a token
 * whose id is not on the list, so a token copied off the machine, or left on a phone that was sold, stops
 * working the moment the password changes or the user signs out instead of living out its twelve hours.
 *
 * The list lives in the settings table, not in a new column, so a shop's existing database needs no upgrade.
 * No list at all means this build has never ended a session for that user: older tokens still count, and the
 * first password change or sign-out creates the list and retires them.
 */
const TOKEN_LIFE_MS = 13 * 60 * 60 * 1000; // a token lives twelve hours; a little over that is still alive
const MAX_SESSIONS = 20; // one shop, a handful of devices: anything older than this cannot be a live session

type Entry = [string, number];

const key = (userId: number) => `sessionsLive:${userId}`;

export const newSessionId = () => randomBytes(8).toString('hex');

/** null = this user's sessions were never ended on this build (tokens from before the upgrade still count). */
export async function liveSessions(db: PrismaService, userId: number): Promise<Entry[] | null> {
  const r = await db.setting.findUnique({ where: { key: key(userId) } });
  if (!r) return null;
  try {
    const list = JSON.parse(r.value);
    return Array.isArray(list) ? list.filter((x: any) => Array.isArray(x) && typeof x[0] === 'string') : [];
  } catch { return []; } // a damaged list must not open the door
}

export async function isLive(db: PrismaService, userId: number, jti?: string): Promise<boolean> {
  const list = await liveSessions(db, userId);
  if (list === null) return true; // never ended: nothing to compare against yet
  return !!jti && list.some(([id]) => id === jti);
}

/** Records a session that just signed in, and forgets the ones that are past the token's life. */
export async function addSession(db: PrismaService, userId: number, jti: string) {
  const list = (await liveSessions(db, userId)) ?? [];
  const now = Date.now();
  const kept = list.filter(([, at]) => now - at < TOKEN_LIFE_MS && at <= now).slice(-(MAX_SESSIONS - 1));
  const value = JSON.stringify([...kept, [jti, now] as Entry]);
  await db.setting.upsert({ where: { key: key(userId) }, create: { key: key(userId), value }, update: { value } });
}

/** الخمول: الجلسة بتقفل لوحدها بعد مدة مالهاش فيها أي حركة. الافتراضي ٣٠ دقيقة، ومن الإعدادات. */
export const DEFAULT_IDLE_MINUTES = 30;
let idleCache: { at: number; minutes: number } | null = null;

export async function idleMinutes(db: PrismaService): Promise<number> {
  if (idleCache && Date.now() - idleCache.at < 60_000) return idleCache.minutes;
  let minutes = DEFAULT_IDLE_MINUTES;
  try {
    const r = await db.setting.findUnique({ where: { key: 'sessionIdleMinutes' } });
    const n = Number(r?.value);
    if (Number.isInteger(n) && n >= 5 && n <= 480) minutes = n;
  } catch { /* الإعداد مش موجود: بنستخدم الافتراضي */ }
  idleCache = { at: Date.now(), minutes };
  return minutes;
}

/** للاختبارات: بنصفّر الكاش بعد تغيير الإعداد */
export function forgetIdleCache() { idleCache = null; }

export type SessionState = 'ok' | 'idle' | 'gone';

/**
 * حالة الجلسة في طلب واحد: «gone» لو مش في القايمة، «idle» لو عدّت مدة الخمول من غير حركة،
 * و«ok» مع تحديث وقت آخر حركة (مرة كل دقيقة بالكتير، مش مع كل طلب).
 */
export async function sessionState(db: PrismaService, userId: number, jti?: string): Promise<SessionState> {
  const list = await liveSessions(db, userId);
  if (list === null) return 'ok'; // لسه مفيش قايمة: توكنات قديمة بتفضل شغالة زي الأول
  const found = jti ? list.find(([id]) => id === jti) : undefined;
  if (!found) return 'gone';
  const idle = (await idleMinutes(db)) * 60_000;
  const now = Date.now();
  if (now - found[1] > idle) return 'idle';
  if (now - found[1] > 60_000) {
    // حركة جديدة: بنحدّث وقت الجلسة (مرة كل دقيقة) عشان الخمول يتحسب من آخر حركة فعلية
    const value = JSON.stringify(list.map(([id, at]) => [id, id === jti ? now : at]));
    await db.setting.update({ where: { key: key(userId) }, data: { value } }).catch(() => { /* مش هنوقف الطلب لو التحديث فشل */ });
  }
  return 'ok';
}

/** Ends every session of this user except `keep` (null ends them all). */
export async function endSessions(db: PrismaService, userId: number, keep: string | null) {
  const value = JSON.stringify(keep ? [[keep, Date.now()] as Entry] : []);
  await db.setting.upsert({ where: { key: key(userId) }, create: { key: key(userId), value }, update: { value } });
}
