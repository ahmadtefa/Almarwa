import { businessDate, businessDayWindow } from '../src/kayan/kayan-map';

/**
 * The shop's day is Cairo's day, and its 24 hours have to be Cairo's 24 hours whatever zone the server's own clock
 * is set to. A UTC server (the CI runner, a PC left on UTC) used to read the day in its own zone, so just after
 * Cairo midnight the window started in the future and the returns screen came back empty.
 */
describe('the business day is the shop\'s day, not the server clock\'s day', () => {
  it('a sale at 23:30 UTC belongs to the Cairo day that has just begun, not to yesterday', () => {
    const { start, end } = businessDayWindow('2026-12-17');
    expect(start.toISOString()).toBe('2026-12-16T22:00:00.000Z'); // Cairo midnight, +02:00 in winter
    expect(end.toISOString()).toBe('2026-12-17T22:00:00.000Z');
    const sale = new Date('2026-12-16T23:30:00Z'); // 01:30 on the 17th in Cairo
    expect(businessDate(sale)).toBe('2026-12-17');
    expect(sale >= start && sale < end).toBe(true);
  });

  it('a summer day starts an hour earlier, because Cairo is on daylight saving then', () => {
    const { start, end } = businessDayWindow('2026-07-01');
    expect(start.toISOString()).toBe('2026-06-30T21:00:00.000Z'); // +03:00
    expect(end.toISOString()).toBe('2026-07-01T21:00:00.000Z');
  });

  it('the day the clocks go forward is 23 hours long and still starts on its own first instant', () => {
    // Cairo moves to daylight saving at midnight on the last Friday of April, so that midnight does not exist.
    const { start, end } = businessDayWindow('2026-04-24');
    expect(start.toISOString()).toBe('2026-04-23T22:00:00.000Z');
    expect(end.toISOString()).toBe('2026-04-24T21:00:00.000Z');
    expect(end.getTime() - start.getTime()).toBe(23 * 3600000);
  });

  it('the day the clocks go back is 25 hours long', () => {
    const { start, end } = businessDayWindow('2026-10-29');
    expect(end.getTime() - start.getTime()).toBe(25 * 3600000);
  });

  it('an impossible date stays impossible, so the screen refuses it instead of opening an empty list', () => {
    expect(isNaN(businessDayWindow('2026-13-45').start.getTime())).toBe(true);
  });
});
