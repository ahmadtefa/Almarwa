import { __testOnlySetDefaultActivity } from '../src/common/activity-context';
// Old specs were written for one shop. They keep working by sending activity 1 explicitly on every request.
__testOnlySetDefaultActivity(1);
jest.mock('supertest', () => {
  const real = jest.requireActual('supertest');
  const wrap = (server: any) => {
    const agent = real(server);
    return new Proxy(agent, {
      get(t, m: string) {
        if (['get', 'post', 'put', 'patch', 'delete'].includes(m)) {
          return (...a: any[]) => { const r = t[m](...a); return (globalThis as any).__noActivityHeader ? r : r.set('x-activity', '1'); };
        }
        return t[m];
      },
    });
  };
  return Object.assign(wrap, real, { default: wrap, __esModule: true });
});
