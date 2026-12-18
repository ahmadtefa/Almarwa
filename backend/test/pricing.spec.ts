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
    expect(rows).toEqual([2167, 2167, 2167, 2167, 2167, 2165]); // 130 ÷ 6 = 21.67 والآخر بياخد الباقي
    expect(rows.reduce((a, b) => a + b, 0)).toBe(13000); // المجموع ما بيضيعش قرش
    expect(splitInstalments(10000, 1)).toEqual([10000]);
    expect(splitInstalments(10000, 0)).toEqual([]);
  });

  it('حالات المصفوفة: 1625 على 6 شهور = 270.83 ×5 والباقي 270.85', () => {
    const rows = splitInstalments(162500, 6);
    expect(rows).toEqual([27083, 27083, 27083, 27083, 27083, 27085]);
    expect(rows.reduce((a, b) => a + b, 0)).toBe(162500);
  });

  it('تعادل المنزلة الثالثة: 1625 على 8 شهور = 203.125 → 203.13 (لأقرب قرش) والباقي 203.09', () => {
    const rows = splitInstalments(162500, 8);
    expect(rows).toEqual([20313, 20313, 20313, 20313, 20313, 20313, 20313, 20309]);
    expect(rows.reduce((a, b) => a + b, 0)).toBe(162500);
  });

  it('إجمالي بكسور: سعر بيع 1234.57 بنسبة 3.75% × 8 شهور → إجمالي 1604.94 والقسط 200.62 والآخر 200.60', () => {
    const total = instalmentPrice(123457, 3.75, 8);
    expect(total).toBe(160494);
    const rows = splitInstalments(total, 8);
    expect(rows.slice(0, 7)).toEqual([20062, 20062, 20062, 20062, 20062, 20062, 20062]);
    expect(rows[7]).toBe(20060);
    expect(rows.reduce((a, b) => a + b, 0)).toBe(160494);
  });

  it('المدد الحدّية: شهر واحد و60 شهر', () => {
    expect(instalmentPrice(125000, 5, 1)).toBe(131250); // 125 + 5% لشهر واحد
    expect(splitInstalments(131250, 1)).toEqual([131250]);
    expect(instalmentPrice(125000, 5, 60)).toBe(500000); // 5% × 60 شهر = 4 أضعاف سعر البيع
    const rows = splitInstalments(500000, 60);
    expect(rows[0]).toBe(8333);
    expect(rows[59]).toBe(8353);
    expect(rows.reduce((a, b) => a + b, 0)).toBe(500000);
  });

  it('النسب الحدّية: صفر و500%', () => {
    expect(priceFromCost(100000, 0)).toBe(100000); // 0%: البيع بسعر الشراء
    expect(priceFromCost(100000, 500)).toBe(600000); // 500%: 6 أضعاف التكلفة
    expect(instalmentPrice(125000, 0, 60)).toBe(125000); // نسبة شهر صفر: التقسيط بسعر البيع لأي مدة
    expect(instalmentPrice(125000, 500, 6)).toBe(3875000); // 500% × 6 شهور
    const rows = splitInstalments(3875000, 6);
    expect(rows[0]).toBe(645833);
    expect(rows[5]).toBe(645835);
    expect(rows.reduce((a, b) => a + b, 0)).toBe(3875000);
  });
});
