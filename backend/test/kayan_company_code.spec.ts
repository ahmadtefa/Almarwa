import { arabicOfficeError } from '../src/kayan/kayan.service';

/** The office answers a failed sign-in in English; the till must say it in Arabic with the next step. */
describe('office auth answers reach the manager in Arabic', () => {
  it('names the company code and where to find it when the office holds several companies', () => {
    const ar = arabicOfficeError('This installation holds more than one company. Type the company code with the username');
    expect(ar).toContain('أكتر من شركة');
    expect(ar).toContain('كود الشركة');
    expect(ar).toContain('إعدادات الشركات');
    expect(ar).not.toMatch(/company|username/i);
  });

  it('turns a refused device sign-in into the re-pair instruction', () => {
    const ar = arabicOfficeError('Invalid username or password');
    expect(ar).toContain('الغي الاقتران');
    expect(ar).not.toMatch(/invalid/i);
  });

  it('says what an ended session means, and what a suspended account means', () => {
    expect(arabicOfficeError('Invalid or expired refresh token')).toContain('انتهت');
    expect(arabicOfficeError('Account is inactive')).toContain('موقوف');
    expect(arabicOfficeError('Account or session is inactive or unavailable')).toContain('موقوف');
  });

  it('passes anything it does not know through unchanged, so nothing is invented', () => {
    expect(arabicOfficeError('POS_DEVICE_REVOKED')).toBe('POS_DEVICE_REVOKED');
  });
});
