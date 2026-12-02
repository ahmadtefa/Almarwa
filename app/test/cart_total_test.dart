import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/cart.dart';

void main() {
  test('a fresh cart with one line has the line price as its total', () {
    final c = Cart();
    c.add(1, 'شاي', 8500);
    expect(c.subtotal, 8500);
    expect(c.discountPiasters, 0);
    expect(c.total, 8500);
  });
  test('a wholesale line is recorded as wholesale and keeps its own price', () {
    final c = Cart();
    c.add(1, 'شاي', 7000, priceList: 'WHOLESALE');
    c.add(1, 'شاي', 8500);
    expect(c.lines.length, 2);
    expect(c.lines.first.isWholesale, isTrue);
    expect(c.total, 15500);
  });
}
