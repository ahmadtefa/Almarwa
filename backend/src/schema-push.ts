import { spawnSync } from 'node:child_process';
import { join } from 'node:path';

/** Statements that can never lose data. A new unique index only fails (loudly) if duplicates exist; it deletes nothing. */
export function isSafeSchemaSql(sql: string): { safe: boolean; bad: string[] } {
  const stmts = sql.split('\n').filter(l => !l.trim().startsWith('--')).join('\n').split(';').map(s => s.trim()).filter(Boolean);
  const bad = stmts.filter(s0 => {
    // Prisma folds the temporary-default drop into the same ALTER TABLE as any new column: take that clause out first
    const s = s0.replace(/,\s*ALTER COLUMN "activityId" DROP DEFAULT/gi, '').trim();
    if (/^CREATE TABLE\b/i.test(s) || /^CREATE (UNIQUE )?INDEX\b/i.test(s) || /^CREATE TYPE\b/i.test(s)) return false;
    if (/^ALTER TYPE\b.*\bADD VALUE\b/is.test(s)) return false;
    // the activity migration adds activityId with a temporary DEFAULT 1 and drops it at the end: dropping a default loses nothing
    if (/^ALTER TABLE "\w+" ALTER COLUMN "activityId" DROP DEFAULT$/i.test(s)) return false;
    if (/^ALTER TABLE\b.*\bADD CONSTRAINT\b.*\b(FOREIGN KEY|UNIQUE)\b/is.test(s)) return false;
    if (/^ALTER TABLE\b/i.test(s) && /\bADD COLUMN\b/i.test(s) && !/\b(DROP|ALTER COLUMN|RENAME)\b/i.test(s)) {
      // a new required column without a default would fail or lose data on a table with rows
      return /\bNOT NULL\b/i.test(s) && !/\bDEFAULT\b/i.test(s);
    }
    return true;
  });
  return { safe: bad.length === 0, bad };
}

const CLI = () => require.resolve('prisma/build/index.js');

function run(args: string[], env: NodeJS.ProcessEnv, cwd?: string) {
  // stdin is closed on purpose: the CLI must never wait for a keyboard answer (nobody sees the console)
  const r = spawnSync(process.execPath, [CLI(), ...args], { env, cwd, stdio: ['ignore', 'pipe', 'pipe'], encoding: 'utf8', timeout: 300_000 });
  const out = `${r.stdout ?? ''}${r.stderr ?? ''}`;
  if (out) process.stdout.write(out);
  return { ok: r.status === 0 && !r.error, out, timedOut: (r.error as any)?.code === 'ETIMEDOUT' };
}

/**
 * Brings the database up to this version's tables without ever asking a question.
 * - normal case: plain push.
 * - prisma refuses with a data-loss warning: look at the exact SQL it wants; if it only creates tables, indexes or
 *   nullable/defaulted columns, apply it with the flag; anything that drops or changes data stops with a clear message.
 */
export function applySchema(env: NodeJS.ProcessEnv = process.env, cwd: string = process.cwd()): void {
  const first = run(['db', 'push', '--skip-generate'], env, cwd);
  if (first.ok) return;
  if (first.timedOut) throw new Error('تجهيز جداول البرنامج أخد أكتر من 5 دقايق. قفل برنامج الحماية مؤقتًا أو أضف C:\\ProgramData\\AlmarwaLite للاستثناءات، وبعدين شغّل «Almarwa Server» تاني.');
  if (/accept-data-loss/.test(first.out)) {
    const diff = run(['migrate', 'diff', '--from-url', env.DATABASE_URL ?? '', '--to-schema-datamodel', join(cwd, 'prisma', 'schema.prisma'), '--script'], env, cwd);
    if (diff.ok && isSafeSchemaSql(diff.out).safe) {
      const again = run(['db', 'push', '--skip-generate', '--accept-data-loss'], env, cwd);
      if (again.ok) return;
    } else if (diff.ok) {
      throw new Error('نسخة البيانات القديمة محتاجة تغيير ممكن يمسح بيانات، فالبرنامج وقف علشان ما يضيّعش حاجة. اعمل نسخة احتياطية من C:\\ProgramData\\AlmarwaLite وكلّم الدعم الفني قبل ما تكمل.');
    }
  }
  throw new Error('فشل تجهيز جداول البرنامج. شوف آخر سطور السجل C:\\ProgramData\\AlmarwaLite\\server.log. جرّب تقفل برنامج الحماية مؤقتًا، وبعدين شغّل «Almarwa Server» تاني، ولو فضل نفس الخطأ كلّم الدعم الفني.');
}
