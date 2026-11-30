import 'package:almarwa_lite/cart.dart';
import 'package:almarwa_lite/held_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Cart mk(String n, int price) { final c = Cart(); c.add(n.hashCode, n, price); return c; }

void main() {
  testWidgets('tapping any held sale returns it (no forced order)', (t) async {
    final held = [mk('شاي', 1000), mk('سكر', 2500), mk('زيت', 7000)];
    int? got = -1;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () async { got = await pickHeld(c, held); }, child: const Text('go')))));
    await t.tap(find.text('go')); await t.pumpAndSettle();
    expect(find.byKey(const Key('held0')), findsOneWidget);
    expect(find.byKey(const Key('held2')), findsOneWidget);
    expect(find.textContaining('1 صنف'), findsNWidgets(3));
    await t.tap(find.byKey(const Key('held0'))); await t.pumpAndSettle();
    expect(got, 0);
  });
  test('held time survives save/load', () {
    final c = mk('شاي', 1000); c.heldAt = DateTime(2026, 1, 2, 9, 5);
    expect(Cart.fromJson(c.toJson()).heldAt, DateTime(2026, 1, 2, 9, 5));
    expect(heldTime(c.heldAt), '09:05');
  });
}
