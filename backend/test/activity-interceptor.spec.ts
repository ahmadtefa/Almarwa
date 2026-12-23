import { BadRequestException } from '@nestjs/common';
import { of } from 'rxjs';
import { ActivityInterceptor } from '../src/common/activity.interceptor';

/**
 * The interceptor decides, before any query runs, whether a request may open without a chosen
 * activity. The TV screen is the case that broke: `/tv/<code>` is a redirect to the keyed screen
 * and the TV has no account, so the redirect must not be refused with a 400 first.
 *
 * This spec is the unit-level guard; `display.spec.ts` proves the same thing over HTTP.
 */
function call(method: string, path: string, extra: { headers?: Record<string, any>; query?: Record<string, any> } = {}) {
  const req: any = { method, path, headers: extra.headers ?? {}, query: extra.query ?? {} };
  const ctx: any = { switchToHttp: () => ({ getRequest: () => req }) };
  const next: any = { handle: () => of('handled') };
  const db: any = { activity: { findUnique: async () => ({ id: 1 }) } };
  return { interceptor: new ActivityInterceptor(db), ctx, next, req };
}

const opens = (method: string, path: string) => {
  const { interceptor, ctx, next } = call(method, path);
  expect(() => interceptor.intercept(ctx, next)).not.toThrow();
};

const refuses = (method: string, path: string) => {
  const { interceptor, ctx, next } = call(method, path);
  expect(() => interceptor.intercept(ctx, next)).toThrow(BadRequestException);
};

describe('which requests may open without an activity', () => {
  it('the short TV address opens: /tv/<code> redirects to the keyed screen', () => {
    opens('GET', '/tv/2abcde');
    opens('GET', '/tv/2ABCDE'); // اللي بيكتبه بنفسه بحروف كبيرة
  });

  it('the screen page, its one-second poll, and the two files the page loads open', () => {
    opens('GET', '/display');
    opens('GET', '/display/live');
    opens('GET', '/display/app.css');
    opens('GET', '/display/app.js');
  });

  it('the login and setup routes still open', () => {
    opens('GET', '/ping');
    opens('POST', '/auth/login');
  });

  it('a shop route with no activity is still refused: the lock is not a general opening', () => {
    refuses('GET', '/customers');
    refuses('GET', '/sales');
  });

  it('a write under /tv still needs its activity', () => {
    refuses('POST', '/tv/2abcde');
    refuses('DELETE', '/tv');
  });

  it('nothing else under /display is opened', () => {
    refuses('GET', '/display/customers');
    refuses('GET', '/display/app.js/x');
  });

  it('a deeper path under /tv is not opened', () => {
    refuses('GET', '/tv/2abcde/customers');
    refuses('GET', '/tvx');
  });
});
