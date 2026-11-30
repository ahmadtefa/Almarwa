import { Test } from '@nestjs/testing';
import request from 'supertest';
import { mkdtempSync, mkdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { AppModule } from '../src/app.module';
import { findWebRoot, mountWeb } from '../src/web';

describe('web access: the app opens from any browser on the same port', () => {
  const root = mkdtempSync(join(tmpdir(), 'almarwa-web-'));
  writeFileSync(join(root, 'index.html'), '<html>المروه</html>');
  mkdirSync(join(root, 'assets'));
  writeFileSync(join(root, 'assets', 'a.js'), 'console.log(1)');

  const boot = async (web: string | null) => {
    const m = await Test.createTestingModule({ imports: [AppModule] }).compile();
    const app = m.createNestApplication();
    mountWeb(app, web);
    await app.init();
    return app;
  };

  it('serves the page on / and files, keeps the API working, unknown paths stay 404', async () => {
    const app = await boot(root);
    const h = app.getHttpServer();
    const r = await request(h).get('/').expect(200);
    expect(r.text).toContain('المروه');
    await request(h).get('/assets/a.js').expect(200);
    const ping = await request(h).get('/ping').expect(200);
    expect(ping.body.app).toBe('almarwa'); // API not shadowed by the page
    await request(h).get('/items').expect(401); // still protected
    await request(h).get('/no-such-page').expect(404);
    await app.close();
  });

  it('without a web folder / is a plain 404 and the API still works', async () => {
    const app = await boot(null);
    const h = app.getHttpServer();
    await request(h).get('/').expect(404);
    await request(h).get('/ping').expect(200);
    await app.close();
  });

  it('finds the folder from ALMARWA_WEB_ROOT, ignores a folder without index.html', () => {
    expect(findWebRoot({ ALMARWA_WEB_ROOT: root } as any, '/nonexistent/a/b')).toBe(root);
    expect(findWebRoot({ ALMARWA_WEB_ROOT: join(root, 'assets') } as any, '/nonexistent/a/b')).toBeNull();
  });
});
