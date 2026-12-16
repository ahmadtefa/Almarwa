import { createPrivateKey, generateKeyPairSync, randomBytes, sign, X509Certificate } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { networkInterfaces } from 'node:os';
import { join } from 'node:path';
import { certsDir, TlsFiles } from './tls';

/**
 * شهادة آمنة يعملها السيرفر لنفسه أول مرة، عشان الكاميرا في المتصفح تشتغل من الموبايل من غير أي خطوة يدوية.
 * صاحب المحل لو حط شهادة بنفسه، اللي بتاعته هي اللي تشتغل (findTls بتلاقيها الأول).
 */

const DAY = 24 * 60 * 60 * 1000;
/** سنتين: أطول من كده المتصفحات بقت بترفض الشهادات الطويلة. */
export const SELF_SIGNED_DAYS = 730;
const MARKER = 'generated';

// --- DER (ASN.1): الشهادة شجرة tag/length/value، بنبنيها بإيدينا بدل أي مكتبة خارجية.
const derLen = (n: number): Buffer => {
  if (n < 0x80) return Buffer.from([n]);
  const b: number[] = [];
  for (let v = n; v > 0; v = Math.floor(v / 256)) b.unshift(v & 0xff);
  return Buffer.from([0x80 | b.length, ...b]);
};
const tlv = (tag: number, content: Buffer): Buffer => Buffer.concat([Buffer.from([tag]), derLen(content.length), content]);
const seq = (...items: Buffer[]): Buffer => tlv(0x30, Buffer.concat(items));
const set = (...items: Buffer[]): Buffer => tlv(0x31, Buffer.concat(items));
const octet = (b: Buffer): Buffer => tlv(0x04, b);
const explicit = (n: number, b: Buffer): Buffer => tlv(0xa0 + n, b);
const boolTrue = Buffer.from([0x01, 0x01, 0xff]);
const utf8 = (s: string): Buffer => tlv(0x0c, Buffer.from(s, 'utf8'));
const bitString = (b: Buffer, unused = 0): Buffer => tlv(0x03, Buffer.concat([Buffer.from([unused]), b]));
const int = (b: Buffer): Buffer => {
  let v = b;
  while (v.length > 1 && v[0] === 0 && !(v[1] & 0x80)) v = v.subarray(1);
  if (v[0] & 0x80) v = Buffer.concat([Buffer.from([0]), v]);
  return tlv(0x02, v);
};
const intNum = (n: number): Buffer => int(Buffer.from([n]));
const oid = (s: string): Buffer => {
  const p = s.split('.').map(Number);
  const out: number[] = [40 * p[0] + p[1]];
  for (const x of p.slice(2)) {
    const st: number[] = [x & 0x7f];
    for (let v = Math.floor(x / 128); v > 0; v = Math.floor(v / 128)) st.unshift((v & 0x7f) | 0x80);
    out.push(...st);
  }
  return tlv(0x06, Buffer.from(out));
};
/** UTCTime: الشهادات اللي بتخلص قبل 2050 بتتكتب YYMMDDHHMMSSZ. */
const utc = (d: Date): Buffer => tlv(0x17, Buffer.from(d.toISOString().replace(/[-:T]/g, '').slice(2, 14) + 'Z', 'ascii'));
const pem = (label: string, der: Buffer): Buffer => {
  const b64 = der.toString('base64').replace(/(.{64})/g, '$1\n').replace(/\n$/, '');
  return Buffer.from(`-----BEGIN ${label}-----\n${b64}\n-----END ${label}-----\n`);
};
const ipv4 = (ip: string): Buffer => Buffer.from(ip.split('.').map(Number));

/** شهادة موقّعة بمفتاحها هي، صلاحية سنتين، وبتشمل عناوين الجهاز في الشبكة المحلية و localhost. */
export function selfSignedPem(hosts: string[], days = SELF_SIGNED_DAYS, now = new Date()): { cert: Buffer; key: Buffer } {
  const { publicKey, privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const spki = publicKey.export({ type: 'spki', format: 'der' }) as Buffer;
  const keyPem = privateKey.export({ type: 'pkcs8', format: 'pem' }) as unknown as string;
  const sha256Rsa = seq(oid('1.2.840.113549.1.1.11'), Buffer.from([0x05, 0x00]));
  const name = seq(set(seq(oid('2.5.4.3'), utf8('Almarwa'))));
  const serial = Buffer.concat([Buffer.from([0x01]), randomBytes(15)]);
  const validity = seq(utc(new Date(now.getTime() - DAY)), utc(new Date(now.getTime() + days * DAY)));
  const dns = hosts.filter(h => !/^\d+\.\d+\.\d+\.\d+$/.test(h));
  const ips = hosts.filter(h => /^\d+\.\d+\.\d+\.\d+$/.test(h));
  const san = seq(...dns.map(d => tlv(0x82, Buffer.from(d, 'ascii'))), ...ips.map(ip => tlv(0x87, ipv4(ip))));
  const extensions = seq(
    // جهة إصدار لنفسها: كده ينفع تتحط على الموبايل كجذر موثوق مرة واحدة، ومش بيطلع تحذير بعدها
    seq(oid('2.5.29.19'), boolTrue, octet(seq(boolTrue))),
    seq(oid('2.5.29.15'), boolTrue, octet(bitString(Buffer.from([0xa4]), 2))), // digitalSignature + keyEncipherment + keyCertSign
    seq(oid('2.5.29.17'), octet(san)),
    seq(oid('2.5.29.37'), octet(seq(oid('1.3.6.1.5.5.7.3.1')))), // serverAuth
  );
  const tbs = seq(explicit(0, intNum(2)), int(serial), sha256Rsa, name, validity, name, spki, explicit(3, extensions));
  const signature = sign('sha256', tbs, createPrivateKey(keyPem));
  return { cert: pem('CERTIFICATE', seq(tbs, sha256Rsa, bitString(signature))), key: Buffer.from(keyPem) };
}

/** عناوين الجهاز في الشبكة المحلية، اللي الموبايل بيفتح منها. */
export function localIPv4(): string[] {
  const out: string[] = [];
  for (const list of Object.values(networkInterfaces())) {
    for (const a of list ?? []) if (a.family === 'IPv4' && !a.internal) out.push(a.address);
  }
  return out;
}

/** الشهادة والمفتاح متطابقين ولسه صالحين؟ بيرجّع سبب واضح لو في مشكلة. */
function pairProblem(tls: TlsFiles): string | null {
  try {
    const x = new X509Certificate(tls.cert);
    if (!x.checkPrivateKey(createPrivateKey(tls.key))) return 'المفتاح مش بتاع الشهادة';
    if (new Date(x.validTo).getTime() < Date.now()) return `الشهادة خلصت في ${x.validTo}`;
    return null;
  } catch (e: any) {
    return e?.message ?? String(e);
  }
}

/**
 * بتتأكد إن في شهادة شغالة في فولدر الشهادات: بتستخدم الموجود، ولو مفيش بتعمل واحدة.
 * أي فشل بيرجّع null مع رسالة عربية واضحة، والسيرفر بيكمّل على http.
 * ALMARWA_TLS_AUTO=off بيقفل التوليد التلقائي (لما حد عايز يحط شهادة موقّعة حقيقية بس).
 */
export function ensureSelfSigned(env: NodeJS.ProcessEnv = process.env, log: (m: string) => void = console.log): TlsFiles | null {
  const dir = certsDir(env);
  const certPath = join(dir, 'server.crt');
  const keyPath = join(dir, 'server.key');
  const ours = existsSync(join(dir, MARKER));
  const read = (): TlsFiles | null =>
    existsSync(certPath) && existsSync(keyPath) ? { cert: readFileSync(certPath), key: readFileSync(keyPath), from: certPath } : null;

  const existing = read();
  if (existing) {
    const problem = pairProblem(existing);
    if (!problem) return existing;
    if (!ours) {
      // شهادة من عند صاحب المحل: مش بنلمسها، بنقول المشكلة ونكمّل على http
      log(`الشهادة في ${dir} مش شغالة (${problem}). السيرفر شغال على http؛ صلّح الملفين أو شيلهم.`);
      return null;
    }
    log(`الشهادة اللي السيرفر عملها بقت مش شغالة (${problem})، هعمل واحدة جديدة.`);
  }

  const off = /^(0|off|false|no)$/i.test(String(env.ALMARWA_TLS_AUTO ?? '').trim());
  if (off) {
    if (!existing) log('توليد الشهادة التلقائي مقفول (ALMARWA_TLS_AUTO=off)، والسيرفر شغال على http.');
    return null;
  }

  try {
    const { cert, key } = selfSignedPem(['localhost', '127.0.0.1', ...localIPv4()]);
    mkdirSync(dir, { recursive: true });
    writeFileSync(certPath, cert, { mode: 0o644 });
    writeFileSync(keyPath, key, { mode: 0o600 });
    writeFileSync(join(dir, MARKER), new Date().toISOString());
    log(`عملت شهادة آمنة للسيرفر أول مرة وخزنتها في ${dir}.`);
    return { cert, key, from: certPath };
  } catch (e: any) {
    log(`مقدرتش أعمل شهادة آمنة: ${e?.message ?? e}. السيرفر شغال على http زي العادة.`);
    return null;
  }
}
