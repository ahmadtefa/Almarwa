import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/api.dart';

/// A fresh-install Admin must hold every permission the build ships, and a login answer without a
/// perms list must not quietly cost a manager the till's price edit or the purchase screens.
void main() {
  test('the fallback permission list covers every tickable permission the build ships', () {
    const expected = ['sell', 'return', 'return_unlimited', 'discount_unlimited', 'price_edit', 'credit_sale',
      'cost', 'items_edit', 'stock_manage', 'purchase', 'void_inv', 'reports', 'shifts_all'];
    expect(Api.allTickablePerms, expected);
  });

  test('a manager logging in without a perms list keeps price_edit, items_edit, purchase and void', () {
    final api = Api('http://x');
    api.applySession({'token': 't', 'role': 'MANAGER', 'name': 'مدير'}); // no perms field at all
    for (final p in ['price_edit', 'items_edit', 'purchase', 'void_inv', 'discount_unlimited', 'cost', 'reports']) {
      expect(api.can(p), isTrue, reason: 'a manager must keep $p');
    }
  });

  test('a cashier without a perms list keeps only selling and returning', () {
    final api = Api('http://x');
    api.applySession({'token': 't', 'role': 'CASHIER', 'name': 'كاشير'});
    expect(api.can('sell'), isTrue);
    expect(api.can('return'), isTrue);
    expect(api.can('price_edit'), isFalse);
    expect(api.can('items_edit'), isFalse);
  });

  test('the owner can everything regardless of the list', () {
    final api = Api('http://x');
    api.applySession({'token': 't', 'role': 'OWNER', 'name': 'صاحب المحل'});
    for (final p in [...Api.allTickablePerms, 'items_delete', 'users', 'settings', 'backup', 'license']) {
      expect(api.can(p), isTrue);
    }
  });
}
