import { BadRequestException, CallHandler, ExecutionContext, Injectable, NestInterceptor } from '@nestjs/common';
import { Observable } from 'rxjs';
import { runInActivity } from './activity-context';
import { PrismaService } from '../prisma.service';

/** Routes that run before an activity is chosen (login, setup, the activity list itself, the licence). */
const OPEN = [/^\/auth\b/, /^\/setup\b/, /^\/ping\b/, /^\/activities\b/, /^\/license\b/, /^\/profile\/login\b/, /^\/server\.crt$/]; // الشهادة بيفتحها متصفح الموبايل من غير حساب ولا نشاط

/**
 * The customer screen opens in a browser that has no account and no activity switcher:
 * a TV or a tablet on the shop's network. Reading it carries no activity header, so the
 * page and its one-second poll are let through - `?k=` is what guards the data, and the
 * cashier's own push (`POST /display/live`) still needs its activity like every other write.
 *
 * The page's own stylesheet and script are served by this backend (`/display/app.css`, `/display/app.js`) so the
 * page can carry a strict CSP with no inline code; they are opened with it, or the TV would paint an unstyled page.
 *
 * `/tv/<code>` is the short address printed on the TV: it is a redirect to the keyed screen, so it
 * carries the same standing (the code is the lock, and the screen itself checks it). Without this
 * line the interceptor answers 400 before the redirect ever runs - the TV address would open a blank
 * JSON page on every device that has no account.
 */
const OPEN_DISPLAY_READ = /^\/(display(\/live|\/app\.css|\/app\.js)?|tv(\/[A-Za-z0-9]{1,12})?)$/;

/**
 * Reads the activity the app is showing from the `x-activity` header and puts it around the whole
 * request, so every database call inside it is scoped to that activity. A request with no activity
 * on a shop route is refused here, before any query runs.
 */
@Injectable()
export class ActivityInterceptor implements NestInterceptor {
  constructor(private db: PrismaService) {}
  intercept(ctx: ExecutionContext, next: CallHandler): Observable<unknown> {
    const req = ctx.switchToHttp().getRequest();
    const path: string = req.path ?? req.url ?? '';
    if (OPEN.some(r => r.test(path))) return next.handle();
    if (req.method === 'GET' && OPEN_DISPLAY_READ.test(path.split('?')[0])) return next.handle();
    const raw = req.headers?.['x-activity'] ?? req.query?.activity;
    const id = Number(raw);
    if (!raw || !Number.isInteger(id) || id <= 0) {
      throw new BadRequestException('مفيش نشاط محدد في الطلب. اختار النشاط من القائمة فوق وبعدين جرّب تاني.');
    }
    req.activityId = id;
    return new Observable(sub => {
      // an activity that does not exist is refused here: it must never look like an empty shop
      this.db.activity.findUnique({ where: { id } }).then(found => {
        if (!found) return sub.error(new BadRequestException('النشاط ده مش موجود. اختار نشاط من القائمة فوق، أو حدّث الصفحة وجرّب تاني.'));
        runInActivity(id, () => {
          next.handle().subscribe({
            next: v => sub.next(v),
            error: e => sub.error(e),
            complete: () => sub.complete(),
          });
        });
      }, e => sub.error(e));
    });
  }
}
