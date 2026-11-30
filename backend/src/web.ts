import { existsSync } from 'node:fs';
import { join } from 'node:path';

/** Folder holding the built web app (index.html). Setup puts it next to the backend as `server\web`. */
export function findWebRoot(env: NodeJS.ProcessEnv = process.env, dir: string = __dirname): string | null {
  const candidates = [
    env.ALMARWA_WEB_ROOT,
    join(dir, '..', '..', 'web'), // Setup: server\backend\dist -> server\web
    join(dir, '..', 'web'),
    join(dir, '..', '..', 'app', 'build', 'web'), // developer checkout
  ].filter(Boolean) as string[];
  return candidates.find(d => existsSync(join(d, 'index.html'))) ?? null;
}

/**
 * Serves the web app on the same port as the API, so any browser on the shop network can open http://SERVER-IP:3100.
 * Only real files and "/" are served: an unknown path stays a normal 404 (API routes are never shadowed).
 */
export function mountWeb(app: any, root: string | null = findWebRoot()): string | null {
  if (!root) return null;
  const http = app.getHttpAdapter().getInstance();
  const express = require('express');
  http.use(express.static(root, { index: false, maxAge: 0, setHeaders: (res: any) => res.setHeader('Cache-Control', 'no-cache') }));
  http.get('/', (_req: any, res: any) => { res.setHeader('Cache-Control', 'no-cache'); res.sendFile(join(root, 'index.html')); });
  return root;
}
