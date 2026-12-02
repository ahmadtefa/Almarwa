import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/cart.dart';

void main() {
  // A bit shift on the web is not the number the same code gives on Windows: the browser build
  // turned `1 << 40` into 0, so every total on the till read 0.00 while the cart was full. The
  // shop runs Lite from a phone browser, so this file keeps shifts out of the money code.
  test('the cart total is the money on the cart, whatever the platform', () {
    final c = Cart()
      ..add(1, 'شاي', 8500, code: '1');
    expect(c.subtotal, 8500);
    expect(c.total, 8500);
    c.discountPiasters = 500;
    expect(c.total, 8000);
    c.discountPiasters = 9000;
    expect(c.total, 0, reason: 'a discount larger than the cart floors the total at zero, never negative');
  });

  test('lib/cart.dart uses no bit shift', () {
    final src = File('lib/cart.dart').readAsStringSync();
    final lines = src.split('\n').where((l) => RegExp(r'(?<![<>])<<|(?<![<>])>>(?![>=])').hasMatch(l) && !l.trimLeft().startsWith('//'));
    expect(lines, isEmpty, reason: 'write the number out instead of shifting it: the web reads shifts differently from Windows');
  });
}
