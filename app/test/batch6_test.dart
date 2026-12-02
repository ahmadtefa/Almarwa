import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/cart.dart';
import 'package:almarwa_lite/money.dart';

/// Batch 6: ten-digit invoice numbers, and a line discount typed as money or as a percent.
void main() {
  test('invoice numbers stay at eight digits', () {
    expect(fmtInvNo(1), '00000001');
    expect(fmtInvNo(1001), '00001001');
  });

  test('a line discount typed as money computes the percent', () {
    final d = lineDiscountOf(lineGross: 44000, piasters: 4400); // 440.00 line, 44.00 off
    expect(d.piasters, 4400);
    expect(d.percent, closeTo(10.0, 0.001));
  });

  test('a line discount typed as a percent computes the money', () {
    final d = lineDiscountOf(lineGross: 3500, percent: 10); // 35.00 line, 10%
    expect(d.piasters, 350);
    expect(d.percent, closeTo(10.0, 0.001));
  });

  test('a line discount never exceeds the line, and a zero line discounts nothing', () {
    expect(lineDiscountOf(lineGross: 1000, piasters: 5000).piasters, 1000);
    expect(lineDiscountOf(lineGross: 1000, percent: 150).piasters, 1000);
    expect(lineDiscountOf(lineGross: 0, piasters: 500).piasters, 0);
    expect(lineDiscountOf(lineGross: 1000, piasters: -5).piasters, 0);
  });

  test('the line total reflects the discount while the list amount stays available', () {
    final l = CartLine(itemId: 1, name: 'شاي', pricePiasters: 3500, qty: 2);
    expect(lineAmount(l.isWeight, l.effectivePricePiasters, l.qty), 7000);
    l.lineDiscountPiasters = 700;
    expect(l.total, 6300); // 70.00 - 7.00
    expect(l.effectivePricePiasters, 3500); // the list price is untouched
  });
}
