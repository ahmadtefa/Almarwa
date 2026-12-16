import { existsSync, readFileSync } from 'node:fs';
import { homedir, networkInterfaces } from 'node:os';
import { join } from 'node:path';

/** شهادة TLS لو صاحب المحل حطها. الكاميرا في المتصفح بتشتغل بس على اتصال آمن (https أو localhost). */
export interface TlsFiles { cert: Buffer; key: Buffer; from: string }

export const certsDir = (env: NodeJS.ProcessEnv = process.env) =>
  join(env.ALMARWA_DATA ?? join(homedir(), '.almarwa'), 'certs');

/**
 * مكان الشهادة والمفتاح، بالترتيب:
 *   1. متغيرات البيئة ALMARWA_TLS_CERT و ALMARWA_TLS_KEY
 *   2. فولدر certs جوه فولدر بيانات المحل (‎%USERPROFILE%\.almarwa\certs)
 *   3. فولدر certs جنب السيرفر
 *
 * لازم الاتنين مع بعض: شهادة من غير مفتاح (أو العكس) إعداد ناقص، والبرنامج بيكمّل على http
 * ويكتب السبب، مايقفش.
 */
export function findTls(env: NodeJS.ProcessEnv = process.env, dir: string = __dirname): TlsFiles | null {
  const pairs: Array<[string | undefined, string | undefined]> = [
    [env.ALMARWA_TLS_CERT, env.ALMARWA_TLS_KEY],
    [join(certsDir(env), 'server.crt'), join(certsDir(env), 'server.key')],
    [join(dir, '..', '..', 'certs', 'server.crt'), join(dir, '..', '..', 'certs', 'server.key')],
    [join(dir, '..', 'certs', 'server.crt'), join(dir, '..', 'certs', 'server.key')],
  ];
  for (const [cert, key] of pairs) {
    if (!cert || !key) continue;
    if (!existsSync(cert) || !existsSync(key)) continue;
    return { cert: readFileSync(cert), key: readFileSync(key), from: cert };
  }
  return null;
}

/** عنوان الجهاز في الشبكة المحلية، عشان صاحب المحل يعرف يفتح منه على الموبايل. */
export function lanAddress(): string | null {
  for (const list of Object.values(networkInterfaces())) {
    for (const a of list ?? []) {
      if (a.family === 'IPv4' && !a.internal) return a.address;
    }
  }
  return null;
}
