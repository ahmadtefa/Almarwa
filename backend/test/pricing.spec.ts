import { instalmentPrice, pctOf, priceFromCost, splitInstalments } from '../src/common/pricing';

/** حسابات النسب من سعر الشراء: البيع والجملة والتقسيط. أرقام ثابتة عشان أي تغيير في الحساب يبان فورًا. */
describe('نسب الأسعار', () => {
  it('سعر البيع = التكلفة + نسبة الربح، لأقرب قرش', () => {
    expect(priceFromCost(10000, 25)).toBe(12500); // 100 جنيه + 25% = 125
    expect(priceFromCost(10000, 0)).toBe(10000); // نسبة صفر = نفس سعر الشراء
    expect(priceFromCost(1333, 15)).toBe(1533); // 15.33 + 15% = 17.6295 → 17.63
    expect(priceFromCost(0, 25)).toBe(0); // صنف من غير تكلفة
  });

  it('سعر التقسيط = سعر البيع × (1 + نسبة الشهر × الشهور)', () => {
    expect(instalmentPrice(10000, 5, 6)).toBe(13000); // 6 شهور × 5% = 30%
    expect(instalmentPrice(12500, 5, 6)).toBe(16250); // سعر بيع 125 + 30% = 162.50
    expect(instalmentPrice(14000, 5, 6)).toBe(18200); // سعر بيع متعدل بإيد صاحب المحل: 140 + 30%
    expect(instalmentPrice(10000, 5, 1)).toBe(10500);
    expect(instalmentPrice(10000, 5, 12)).toBe(16000);
    expect(instalmentPrice(10000, 0, 6)).toBe(10000); // نسبة صفر: التقسيط بسعر البيع
    expect(instalmentPrice(10000, 5, 0)).toBe(0); // شهور غلط: مفيش سعر
  });

  it('نسبة الصنف تغلب نسبة الإعدادات، ولو مش متسجلة ناخد الإعدادات', () => {
    expect(pctOf(10, '25', '25')).toBe(10); // نسبة الصنف
    expect(pctOf(null, '25', '25')).toBe(25); // نسبة الإعدادات
    expect(pctOf(undefined, undefined, '15')).toBe(15); // مفيش إعدادات: قيمة البداية
    expect(pctOf(null, '', '5')).toBe(5);
  });

  it('الأقساط: كل قسط متساوي وآخر قسط بياخد فرق التقريب', () => {
    const rows = splitInstalments(13000, 6);
    expect(rows).toEqual([2166, 2166, 2166, 2166, 2166, 2170]);
    expect(rows.reduce((a, b) => a + b, 0)).toBe(13000); // المجموع ما بيضيعش قرش
    expect(splitInstalments(10000, 1)).toEqual([10000]);
    expect(splitInstalments(10000, 0)).toEqual([]);
  });
});
