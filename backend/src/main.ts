import 'reflect-metadata';
import cluster from 'node:cluster';
import { cpus } from 'node:os';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import { ensureDatabase } from './embedded';

async function boot() {
  const app = await NestFactory.create(AppModule);
  app.enableCors();
  await app.listen(Number(process.env.PORT ?? 3100));
}

async function main() {
  // one process per core (same as KAYAN); WORKERS=1 for small shops (default: 2)
  const workers = Number(process.env.WORKERS ?? Math.min(cpus().length, 2));
  if (cluster.isPrimary) {
    await ensureDatabase();
    if (workers > 1) {
      for (let i = 0; i < workers; i++) cluster.fork();
      cluster.on('exit', () => cluster.fork());
      return;
    }
  }
  await boot();
}
main().catch(e => { console.error(e); process.exit(1); });
