import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/screens/users.dart';

void main() {
  testWidgets('job picks ready ticks, owner can untick', (t) async {
    var job = 'CASHIER';
    var perms = {...jobPresets['CASHIER']!};
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: SingleChildScrollView(child: StatefulBuilder(
      builder: (c, set) => JobPerms(job: job, perms: perms, onChanged: (j, p) => set(() { job = j; perms = p; })),
    ))))));
    expect(perms, {'sell', 'return'});
    await t.tap(find.byKey(const Key('perm-reports')));
    await t.pump();
    expect(perms.contains('reports'), true);
    await t.tap(find.byKey(const Key('perm-sell')));
    await t.pump();
    expect(perms.contains('sell'), false);
    await t.tap(find.byKey(const Key('jobPick')));
    await t.pumpAndSettle();
    await t.tap(find.text('أمين مخزن').last);
    await t.pumpAndSettle();
    expect(job, 'STOREKEEPER');
    expect(perms, {'items_edit', 'stock_manage', 'cost'});
  });
}
