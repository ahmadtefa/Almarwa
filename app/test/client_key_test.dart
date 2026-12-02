import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/cart.dart';

Cart _oneLine() => Cart()..add(7, 'شاي', 8500, code: '1');

void main() {
  // The server treats a repeated clientKey as the same sale and returns the first one, so two
  // checkouts must never share a key - even two identical sales one after the other on the till.
  test('two checkouts with the same line get different keys', () {
    final first = _oneLine();
    final second = _oneLine();
    expect(first.clientKey, isNot(second.clientKey));
  });

  test('the same cart keeps one key while the cashier is building it', () {
    final c = _oneLine();
    final k = c.clientKey;
    expect(c.clientKey, k, reason: 'a retry after a dropped connection must reuse the key');
    c.lines.first.qty = 2;
    expect(c.clientKey, isNot(k), reason: 'a changed cart is a different sale');
  });

  test('after a sale the till starts a cart with a new key', () {
    var cart = _oneLine();
    final sold = cart.clientKey;
    cart = Cart(); // what the till does once the sale is saved
    cart.add(7, 'شاي', 8500, code: '1');
    expect(cart.clientKey, isNot(sold), reason: 'selling the same thing twice in a row must make two sales');
  });

  test('a thousand carts made back to back all differ', () {
    final keys = {for (var i = 0; i < 1000; i++) _oneLine().clientKey};
    expect(keys.length, 1000);
  });
}
