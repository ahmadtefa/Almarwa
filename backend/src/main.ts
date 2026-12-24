import 'reflect-metadata';
import cluster from 'node:cluster';
import { cpus } from 'node:os';
import { NestFactory } from '@nestjs/core';
import { NestExpressApplication } from '@nestjs/platform-express';
import { AppModule } from './app.module';
import { ensureDatabase } from './embedded';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { mountWeb } from './web';
import { harden } from './hardening';
import { slowLog } from './common/slow-log';
import { PrismaService } from './prisma.service';
import { ensureScaleCodeIndex } from './items/scale-code-index';
import { PortError, resolvePort } from './common/ports';
import { planExposure } from './common/exposure';
import { findTls, lanAddress } from './tls';
import { ensureSelfSigned } from './self_signed';
import http from 'node:http';
import https from 'node:https';

const dataDir = () => process.env.ALMARWA_DATA ?? join(homedir(), '.almarwa');

/** True when an Almarwa server from this data folder already answers (Startup + Setup may both launch it). */
async function alreadyRunning(): Promise<boolean> {
  try {
    const port = Number(readFileSync(join(dataDir(), 'server.port'), 'utf8'));
    const r = await fetch(`http://127.0.0.1:${port}/ping`, { signal: AbortSignal.timeout(1500) });
    return ((await r.json()) as any).app === 'almarwa';
  } catch { return false; }
}

async function boot() {
  const app = await NestFactory.create<NestExpressApplication>(AppModule);
  // أول حاجة: قياس وقت كل طلب، فأي بطء في الفتح من جهاز تاني يسيب سطر في server.log
  app.use(slowLog);
  harden(app); // security headers, and no body over 5 MB except a shop's backup
  // one weighed item per scale code, in the database too; a shop that already holds a duplicate keeps opening and
  // gets a warning instead (see the module)
  await ensureScaleCodeIndex(app.get(PrismaService));
  // No CORS: the app is native, and the web build and the display page are served from this same origin.
  const web = mountWeb(app);
  if (web && cluster.isPrimary) console.log(`صفحة الويب متاحة من المتصفح على نفس العنوان (${web}).`);
  const port = Number(process.env.PORT ?? 3100);
  // حارس الإتاحة: مفيش سماع على كل الواجهات من غير قرار مكتوب
  let exposure = 'lan';
  try { exposure = (await app.get(PrismaService).setting.findUnique({ where: { key: 'networkExposure' } }))?.value ?? 'lan'; } catch { /* أول تشغيل */ }
  const plan = planExposure(exposure);
  for (const line of plan.lines) console.log(`EXPOSURE: ${line}`);
  await app.listen(port, plan.host);
  // 127.0.0.1 و0.0.0.0 الاتنين IPv4 بس. ويندوز بيسأل ::1 الأول لما حد يكتب localhost، فالشورت كت اللي
  // السيتاب بيعمله و«localhost:3100» في المتصفح بيقفوا يستنوا على عنوان مفيش حد بيرد عليه — البرنامج
  // شغال ومحدش قادر يوصله. فبنفتح نفس البورت على ::1 في كل الأوضاع (ده لوباك الجهاز نفسه، مش فتح للشبكة).
  if (plan.host === '127.0.0.1' || plan.host === '0.0.0.0') {
    try {
      const loop6 = http.createServer(app.getHttpAdapter().getInstance());
      await new Promise<void>((resolve, reject) => { loop6.once('error', reject); loop6.listen(port, '::1', () => resolve()); });
      console.log('البرنامج كمان بيسمع على ::1، عشان «localhost» يفتح من نفس الجهاز زي العادة.');
    } catch (e: any) {
      console.log(`مقدرتش أفتح ::1 على بورت ${port}: ${e?.message ?? e}. البرنامج شغال على 127.0.0.1.`);
    }
  }
  // الكاميرا في المتصفح محتاجة https. الوضع الحالي بيفضل http زي ما هو، وبنفتح كمان مستمع آمن على بورت
  // تاني لما تكون الشهادة والمفتاح موجودين، فالويندوز واللان مابيتغيّروش.
  // شهادة صاحب المحل هي الأولوية؛ لو مفيش، البرنامج بيعمل واحدة لنفسه (اتعملت قبل ما العمال يبدأوا).
  const tls = findTls() ?? ensureSelfSigned();
  if (tls) {
    const securePort = Number(process.env.HTTPS_PORT ?? port + 1);
    try {
      const server = https.createServer({ key: tls.key, cert: tls.cert }, app.getHttpAdapter().getInstance());
      await new Promise<void>((resolve, reject) => { server.once('error', reject); server.listen(securePort, () => resolve()); });
      const lan = lanAddress();
      console.log(`النسخة الآمنة (https) على بورت ${securePort}${lan ? `: افتح من الموبايل https://${lan}:${securePort}` : ''} عشان الكاميرا تشتغل.`);
    } catch (e: any) {
      // مستمع آمن ما قدرش يفتح (بورت مشغول مثلاً): السيرفر بيفضل شغال على http
      console.log(`مقدرتش أفتح https على بورت ${securePort}: ${e?.message ?? e}. السيرفر شغال على http زي العادة.`);
    }
  }
}

async function main() {
  // one process per core (same as KAYAN); WORKERS=1 for small shops (default: 2)
  const workers = Number(process.env.WORKERS ?? Math.min(cpus().length, 2));
  if (cluster.isPrimary) {
    if (await alreadyRunning()) { console.log('المروه شغال بالفعل على الجهاز ده.'); return; }
    await ensureDatabase();
    // backend port: 3100 (or the next free one up to 3109). The chosen port is saved for the app and the logs.
    const port = await resolvePort({ name: 'السيرفر', envName: 'PORT', env: process.env.PORT, start: 3100, count: 10 });
    process.env.PORT = String(port);
    try { mkdirSync(dataDir(), { recursive: true }); writeFileSync(join(dataDir(), 'server.port'), String(port)); } catch { /* read-only data folder: not fatal */ }
    // شهادة آمنة مرة واحدة قبل ما العمال يبدأوا، عشان الكاميرا تشتغل من الموبايل من غير أي خطوة يدوية
    ensureSelfSigned();
    console.log(`[${new Date().toISOString()}] المروه شغال على بورت ${port}.`);
    if (workers > 1) {
      for (let i = 0; i < workers; i++) cluster.fork();
      cluster.on('exit', () => cluster.fork());
      return;
    }
  }
  await boot();
}
/** Always prints something useful: libraries sometimes reject with a string, an object or nothing at all. */
function describeError(e: unknown): string {
  if (e instanceof Error) return e.stack ?? e.message;
  if (e === undefined || e === null) return 'فشل تشغيل السيرفر بدون رسالة خطأ. شوف ملف server.log في مجلد البيانات، أو شغّل البرنامج من حساب ويندوز عادي مش Administrator.';
  if (typeof e === 'string') return e;
  try { return JSON.stringify(e); } catch { return String(e); }
}
process.on('unhandledRejection', e => { console.error(describeError(e)); process.exit(1); });
main().catch(e => {
  console.error(e instanceof PortError ? `خطأ: ${e.message}` : describeError(e));
  process.exit(1);
});
