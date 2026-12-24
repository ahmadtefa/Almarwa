import type { NextFunction, Request, Response } from 'express';

/**
 * سطر واحد في اللوج لأي طلب بياخد أكتر من ثانيتين: المسار، والوقت اللي خده، والجهاز اللي طلبه.
 *
 * ليه: الفتحة البطيئة من جهاز تاني (أو أي بطء في الشاشة) كانت مالهاش أي أثر في `server.log` —
 * السجل بيسجّل التشغيل والأخطاء بس. فالسطر ده هو اللي بيقول فين الوقت راح بدليل، بدل التخمين.
 * سطر واحد لكل طلب بطيء، مالوش أي أثر على الطلب نفسه ولا على سرعته.
 */
export const SLOW_MS = 2000;

export function slowLog(req: Request, res: Response, next: NextFunction) {
  const at = Date.now();
  res.on('finish', () => {
    const ms = Date.now() - at;
    if (ms < SLOW_MS) return;
    // الأقواس الزايدة والزوائد في العنوان مالهاش لازمة في اللوج: المسار وبس
    const path = String((req as any).originalUrl ?? req.url ?? '').split('?')[0].slice(0, 120);
    const raw = String((req as any).ip ?? (req.socket as any)?.remoteAddress ?? '');
    const ip = raw.replace(/^::ffff:/, '') || 'جهاز مش معروف';
    console.log(`[${new Date().toISOString()}] طلب بطيء: ${req.method} ${path} خد ${ms} مللي ثانية من ${ip}`);
  });
  next();
}
