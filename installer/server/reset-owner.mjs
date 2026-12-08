/**
 * إعادة تعيين كلمة مرور صاحب المحل من غير ما تلمس أي بيانات تانية.
 *
 * الاستخدام (ويندوز، والبرنامج مفتوح علشان قاعدة البيانات تكون شغالة):
 *   "C:\Program Files\AlmarwaLite\reset-owner.cmd"                 ← بيسأل عن كلمة المرور وهي مستخبية
 *   echo كلمة-المرور | "...\server\almarwa-node.exe" "...\server\reset-owner.mjs" --reset-owner-password
 *
 * بيقرأ بورت قاعدة البيانات من postmaster.pid في مجلد البيانات، وبيحدّث صف المالك بس،
 * وبيسجل سطر في سجل العمليات. مفيش أي حذف ولا تعديل على أي جدول تاني.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createRequire } from 'node:module';
import { resetOwner } from './reset-owner-core.js';

const backendDir = process.env.ALMARWA_BACKEND || 'C:\\Program Files\\AlmarwaLite\\server\\backend';
const dataDir = process.env.ALMARWA_DATA || 'C:\\ProgramData\\AlmarwaLite';
const req = createRequire(join(backendDir, 'package.json'));
const { Client } = req('pg');
const bcrypt = req('bcryptjs');

async function readStdin() {
  if (process.stdin.isTTY) return '';
  let s = '';
  for await (const chunk of process.stdin) s += chunk;
  return s;
}

// كلمة المرور ممكن تيجي من الـ stdin (الطريقة الآمنة: مش بتظهر في قائمة العمليات) أو كوسيط.
const args = process.argv.slice(2);
const fromArgv = args.find((a) => !a.startsWith('--')) ?? '';
const newPass = (fromArgv || (await readStdin())).trim();

if (!newPass) {
  console.log('اكتب كلمة المرور الجديدة. الأسهل: شغّل reset-owner.cmd وهو هيسألك عنها.');
  process.exit(1);
}

let port = Number(process.env.ALMARWA_PG_PORT || 0);
if (!port) {
  try { port = Number(readFileSync(join(dataDir, 'pgdata', 'postmaster.pid'), 'utf8').split(/\r?\n/)[3]); } catch { /* not running */ }
}
if (!Number.isInteger(port) || port <= 0) {
  console.log('قاعدة البيانات مش شغالة. افتح المروه لايت وسيبه مفتوح وجرّب تاني.');
  process.exit(1);
}

const c = new Client({ host: 'localhost', port, user: process.env.PGUSER || 'almarwa',
  password: process.env.PGPASSWORD || 'almarwa-local', database: process.env.PGDATABASE || 'almarwa' });
try {
  await c.connect();
  const res = await resetOwner((sql, params) => c.query(sql, params).then((r) => r.rows), newPass, (p) => bcrypt.hash(p, 10));
  console.log(res.message);
  process.exitCode = res.ok ? 0 : 1;
} catch (e) {
  console.log(`مقدرتش أوصل لقاعدة البيانات على بورت ${port}: ${e?.message ?? e}`);
  process.exitCode = 1;
} finally { try { await c.end(); } catch { /* already closed */ } }
