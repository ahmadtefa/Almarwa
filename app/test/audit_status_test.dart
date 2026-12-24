import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/audit.dart';

/// «سجل العمليات» بيقول للمالك لو الكتابة فشلت، بدل ما الفشل يضيع في صمت.
void main() {
  http.Response js(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json; charset=utf-8'});

  Future<void> pump(WidgetTester t, Map<String, dynamic> status) async {
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/audit/status') return js(status);
      if (p == '/users') return js([]);
      if (p == '/audit') return js([
        {'id': 2, 'userName': 'كاشير', 'action': 'perm_denied', 'ref': 'GET /reports/stock-value', 'detail': 'محتاج صلاحية «تقارير»', 'at': '2026-12-24T09:15:00.000Z'},
        {'id': 1, 'userName': 'صاحب المحل', 'action': 'sale_void', 'ref': '12', 'detail': 'إلغاء', 'at': '2026-12-24T09:00:00.000Z'},
      ]);
      return js([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: AuditScreen(api: api)),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('لما الكتابة تفشل، المالك بيشوف سطر واضح بالساعة والسبب', (t) async {
    await pump(t, {'ok': false, 'lastFailure': {'at': '2026-12-24T10:30:00.000Z', 'action': 'sale_void', 'message': 'القرص ممتلئ'}});
    expect(find.byKey(const Key('auditProblemLine')), findsOneWidget);
    final line = t.widget<Text>(find.descendant(of: find.byKey(const Key('auditProblemLine')), matching: find.byType(Text)));
    expect(line.data, contains('السجل مش بيسجل'));
    expect(line.data, contains('إلغاء فاتورة'));
    expect(line.data, contains('24/12/2026'));
    expect(line.data, contains('البيع شغال عادي'));
  });

  testWidgets('والسجل سليم: مفيش سطر إنذار', (t) async {
    await pump(t, {'ok': true, 'lastFailure': null});
    expect(find.byKey(const Key('auditProblemLine')), findsNothing);
  });

  testWidgets('رفض الصلاحية بيتكتب في السجل باسم العملية', (t) async {
    await pump(t, {'ok': true, 'lastFailure': null});
    expect(find.textContaining('محاولة بدون صلاحية'), findsWidgets);
  });
}
