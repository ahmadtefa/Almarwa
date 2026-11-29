import 'reflect-metadata';
import cluster from 'node:cluster';
import { cpus } from 'node:os';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';

async function boot() {
  const app = await NestFactory.create(AppModule);
  app.enableCors();
  await app.listen(Number(process.env.PORT ?? 3100));
}
// one process per core (same as KAYAN); WORKERS=1 for small shops
const workers = Number(process.env.WORKERS ?? Math.min(cpus().length, 4));
if (workers > 1 && cluster.isPrimary) {
  for (let i = 0; i < workers; i++) cluster.fork();
  cluster.on('exit', () => cluster.fork());
} else { boot(); }
