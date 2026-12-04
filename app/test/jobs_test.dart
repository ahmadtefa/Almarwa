import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/screens/users.dart';
import 'package:almarwa_lite/screens/login.dart';

void main() {
  testWidgets('job picks ready ticks, owner can untick', (t) async {
    var job = 'CASHIER';
    var perms = {...jobPresets['CASHIER']!};
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: SingleChildScrollView(child: StatefulBuilder(
      builder: (c, set) => JobPerms(job: job, perms: perms, onChanged: (j, p) => set(() { job = j; perms = p; })),
    ))))));
    expect(perms, {'sell', 'return'});
    await t.ensureVisible(find.byKey(const Key('perm-reports')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('perm-reports')));
    await t.pump();
    expect(perms.contains('reports'), true);
    await t.ensureVisible(find.byKey(const Key('perm-sell')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('perm-sell')));
    await t.pump();
    expect(perms.contains('sell'), false);
    await t.ensureVisible(find.byKey(const Key('jobPick')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('jobPick')));
    await t.pumpAndSettle();
    await t.tap(find.text('أمين مخزن').last);
    await t.pumpAndSettle();
    expect(job, 'STOREKEEPER');
    expect(perms, {'items_edit', 'stock_manage', 'stock_receive', 'stock_count', 'stock_writeoff', 'cost'});
  });

  test('an elevated server says what to do, in Arabic', () {
    final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}almarwa-admin.log');
    f.writeAsStringSync('Execution of PostgreSQL by a user with administrative permissions is not\npermitted.');
    final hint = serverLogHint(logPath: f.path);
    expect(hint.contains('صلاحيات «مسؤول»'), true);
    f.deleteSync();
  });

  test('server log lines lose colour codes', () {
    expect(cleanLogLine('\u001b[32m[Nest] 9608  - \u001b[39m\u001b[38;5;3m+0ms\u001b[39m LOG'), '[Nest] 9608  - +0ms LOG');
    expect(cleanLogLine('\ufffd[39m\ufffd[32mMapped {/license, GET}\ufffd[39m'), 'Mapped {/license, GET}');
  });
}
