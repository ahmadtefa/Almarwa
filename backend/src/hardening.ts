import { NestExpressApplication } from '@nestjs/platform-express';

/**
 * The two things every answer carries whatever the route: the browser is not allowed to guess a type, frame the
 * program, or pass the shop's address on to the next site, and no request body over 5 MB is read at all. A shop
 * backup is the one body that can be big, so `/backup/import` gets its own reader above the limit.
 */
export function harden(app: NestExpressApplication) {
  app.use((_req: any, res: any, next: any) => {
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('X-Frame-Options', 'DENY');
    res.setHeader('Referrer-Policy', 'no-referrer');
    // HSTS على المستمع الآمن بس (3101). المستمع العادي (3100) بيفضل زي ما هو، لأن النفق بيوجّه عليه على
    // اللوباك والتلفزيونات المتظبطة عليه؛ وإرسال HSTS منه كان هيقفل http لأي متصفح جرّبه.
    if ((req.socket as any)?.encrypted === true) res.setHeader('Strict-Transport-Security', 'max-age=31536000');
    next();
  });
  // registered before the 5 MB reader: the body is read here first, and the small reader leaves it alone
  app.use('/backup/import', require('express').json({ limit: '200mb' }));
  app.useBodyParser('json', { limit: '5mb' });
}
