import { createPrivateKey, X509Certificate } from 'node:crypto';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync, mkdirSync } from 'node:fs';
import https from 'node:https';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { ensureSelfSigned, localIPv4, selfSignedPem } from '../src/self_signed';

/** السيرفر بيعمل شهادة آمنة لنفسه أول مرة، وبيعيد استخدامها بعد كده، ولو حاجة بايظة بيكمّل على http. */
describe('the certificate the server makes for itself', () => {
  let dir = '';
  const quiet = () => { /* messages are checked through the returned value */ };
  const logs: string[] = [];
  const keep = (m: string) => { logs.push(m); };
  beforeEach(() => { dir = mkdtempSync(join(tmpdir(), 'almarwa-auto-')); logs.length = 0; });
  afterEach(() => { try { rmSync(dir, { recursive: true, force: true }); } catch { /* nothing to clean */ } });

  it('makes one on the first run, covering the machine and localhost, valid for two years', () => {
    const tls = ensureSelfSigned({ ALMARWA_DATA: dir }, quiet);
    expect(tls).not.toBeNull();
    expect(existsSync(join(dir, 'certs', 'server.crt'))).toBe(true);
    expect(existsSync(join(dir, 'certs', 'server.key'))).toBe(true);

    const x = new X509Certificate(tls!.cert);
    expect(x.checkPrivateKey(createPrivateKey(tls!.key))).toBe(true);
    expect(x.subject).toContain('Almarwa');
    expect(x.subjectAltName).toContain('DNS:localhost');
    expect(x.subjectAltName).toContain('IP Address:127.0.0.1');
    for (const ip of localIPv4()) expect(x.subjectAltName).toContain(`IP Address:${ip}`);
    const days = (new Date(x.validTo).getTime() - Date.now()) / 86400000;
    expect(days).toBeGreaterThan(700);
    expect(days).toBeLessThan(740);
  });

  it('the pair really works for https', async () => {
    const { cert, key } = selfSignedPem(['localhost', '127.0.0.1']);
    const server = https.createServer({ cert, key }, (_req, res) => res.end('ok'));
    await new Promise<void>(resolve => server.listen(0, '127.0.0.1', () => resolve()));
    const port = (server.address() as any).port;
    const body = await new Promise<string>((resolve, reject) => {
      https.get({ host: '127.0.0.1', port, path: '/', rejectUnauthorized: false }, r => {
        let b = ''; r.on('data', c => (b += c)); r.on('end', () => resolve(b));
      }).on('error', reject);
    });
    await new Promise<void>(resolve => server.close(() => resolve()));
    expect(body).toBe('ok');
  });

  it('the second run reuses the same certificate, it does not make a new one', () => {
    const first = ensureSelfSigned({ ALMARWA_DATA: dir }, quiet)!;
    const stamp = statSync(join(dir, 'certs', 'server.crt')).mtimeMs;
    const second = ensureSelfSigned({ ALMARWA_DATA: dir }, quiet)!;
    expect(second.cert.equals(first.cert)).toBe(true);
    expect(second.key.equals(first.key)).toBe(true);
    expect(statSync(join(dir, 'certs', 'server.crt')).mtimeMs).toBe(stamp);
    expect(logs.length).toBe(0);
  });

  it('a broken certificate that the shop owner put there is left alone, and it stays on http with the reason', () => {
    mkdirSync(join(dir, 'certs'), { recursive: true });
    writeFileSync(join(dir, 'certs', 'server.crt'), 'not a certificate');
    writeFileSync(join(dir, 'certs', 'server.key'), 'not a key');
    expect(ensureSelfSigned({ ALMARWA_DATA: dir }, keep)).toBeNull();
    expect(readFileSync(join(dir, 'certs', 'server.crt'), 'utf8')).toBe('not a certificate');
    expect(logs.join(' ')).toContain('مش شغالة');
    expect(logs.join(' ')).toContain('http');
  });

  it('its own certificate gone bad is replaced with a fresh one', () => {
    ensureSelfSigned({ ALMARWA_DATA: dir }, quiet);
    writeFileSync(join(dir, 'certs', 'server.crt'), 'half a file');
    const again = ensureSelfSigned({ ALMARWA_DATA: dir }, keep);
    expect(again).not.toBeNull();
    expect(() => new X509Certificate(readFileSync(join(dir, 'certs', 'server.crt')))).not.toThrow();
    expect(logs.join(' ')).toContain('هعمل واحدة جديدة');
  });

  it('ALMARWA_TLS_AUTO=off makes nothing at all', () => {
    expect(ensureSelfSigned({ ALMARWA_DATA: dir, ALMARWA_TLS_AUTO: 'off' }, keep)).toBeNull();
    expect(existsSync(join(dir, 'certs'))).toBe(false);
    expect(logs.join(' ')).toContain('http');
  });
});
