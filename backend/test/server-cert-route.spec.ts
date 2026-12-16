import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AppModule } from '../src/app.module';

/**
 * الشهادة العامة على /server.crt: بتتقدّم زي ما هي من غير تسجيل دخول (الموبايل بيفتحها من المتصفح)،
 * والمفتاح الخاص عمره ما بيتقدّم. المحتوى نفسه مش سر.
 */
describe('the certificate download', () => {
  let app: INestApplication, dir = '';
  const prev = { cert: process.env.ALMARWA_TLS_CERT, key: process.env.ALMARWA_TLS_KEY };
  beforeAll(async () => {
    dir = mkdtempSync(join(tmpdir(), 'almarwa-cert-'));
    process.env.ALMARWA_TLS_CERT = join(dir, 'server.crt');
    process.env.ALMARWA_TLS_KEY = join(dir, 'server.key');
    writeFileSync(process.env.ALMARWA_TLS_CERT, 'CERT-CONTENT');
    writeFileSync(process.env.ALMARWA_TLS_KEY, 'KEY-CONTENT');
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = m.createNestApplication(); await app.listen(0, '127.0.0.1');
  });
  afterAll(async () => {
    await app.close();
    if (prev.cert === undefined) delete process.env.ALMARWA_TLS_CERT; else process.env.ALMARWA_TLS_CERT = prev.cert;
    if (prev.key === undefined) delete process.env.ALMARWA_TLS_KEY; else process.env.ALMARWA_TLS_KEY = prev.key;
    try { rmSync(dir, { recursive: true, force: true }); } catch { /* nothing to clean */ }
  });

  it('serves the certificate as a CA certificate the phone can install, with no sign-in', async () => {
    const r = await fetch(`${await app.getUrl()}/server.crt`);
    expect(r.status).toBe(200);
    expect(r.headers.get('content-type')).toContain('x-x509-ca-cert');
    const body = await r.text();
    expect(body).toBe('CERT-CONTENT');
    expect(body).not.toContain('KEY-CONTENT');
  });
});
