import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final day = {
    'date': '2026-12-04',
    'openShifts': 1,
    'rows': [
      {'userId': 2, 'name': 'منى', 'shifts': 1, 'openShifts': 0, 'count': 2, 'salesPiasters': 3000, 'cashPiasters': 2000, 'cardPiasters': 1000,
        'creditPiasters': 0, 'returnsPiasters': 1000, 'expectedPiasters': 3000, 'countedPiasters': 2500, 'differencePiasters': -500},
      {'userId': 1, 'name': 'أحمد', 'shifts': 1, 'openShifts': 1, 'count': 1, 'salesPiasters': 3000, 'cashPiasters': 0, 'cardPiasters': 0,
        'creditPiasters': 3000, 'returnsPiasters': 0, 'expectedPiasters': 0, 'countedPiasters': 0, 'differencePiasters': 0},
    ],
    'totals': {'shifts': 2, 'count': 3, 'salesPiasters': 6000, 'cashPiasters': 2000, 'cardPiasters': 1000, 'creditPiasters': 3000,
      'returnsPiasters': 1000, 'expectedPiasters': 3000, 'countedPiasters': 2500, 'differencePiasters': -500},
  };

  test('إقفال الكاشير: الأعمدة والإجمالي والفرق بالسالب عجز', () {
    final t = tableFor('close', day);
    expect(t.title, 'إقفال الكاشير اليومي');
    expect(t.headers.length, 11);
    expect(t.headers[0], 'الكاشير');
    expect(t.rows.first[0], 'منى');
    expect(t.rows.first[10], '-5.00'); // عجز ٥ جنيه
    expect(t.rows[1][9], 'مفتوحة');    // وردية لسه مفتوحة: مفيش معدود
    expect(t.rows[1][10], '-');
    expect(t.totals!.first, 'الإجمالي');
    expect(t.totals![3], '60.00');
    expect(t.totals![10], '-5.00');
    expect(t.notes.any((n) => n.contains('عجز')), isTrue);
    expect(t.notes.any((n) => n.contains('وردية لسه مفتوحة')), isTrue);
  });

  testWidgets('تبويب «إقفال الكاشير» بيطلب تقرير اليوم ويوريه', (t) async {
    t.view.physicalSize = const Size(1200, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final asked = <String>[];
    final api = Api('http://x', client: MockClient((req) async {
      asked.add(req.url.toString());
      if (req.url.path == '/reports/cashier-day') return js(day);
      if (req.url.path == '/reports/by-day') return js({'from': '2026-12-04', 'to': '2026-12-04', 'rows': [], 'totals': {
        'count': 0, 'grossPiasters': 0, 'cashPiasters': 0, 'cardPiasters': 0, 'discountPiasters': 0, 'returnsPiasters': 0, 'retailPiasters': 0,
        'wholesalePiasters': 0, 'netPiasters': 0, 'profitPiasters': 0, 'expensesPiasters': 0, 'profitAfterExpensesPiasters': 0}});
      if (req.url.path == '/settings') return js({'shopName': 'المروه'});
      return js({});
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: ReportsScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-close')));
    await t.pumpAndSettle();
    expect(asked.any((u) => u.contains('/reports/cashier-day?date=')), isTrue);
    expect(find.text('المتوقع'), findsOneWidget);
    expect(find.text('الفرق'), findsOneWidget);
    expect(find.text('مفتوحة'), findsOneWidget);
    expect(find.text('الإجمالي'), findsNWidgets(2)); // فوق وتحت زي أي تقرير
    // على تبويب الإقفال مفيش «إلى»: يوم واحد بس
    expect(find.byKey(const Key('toBtn')), findsNothing);
    expect(t.takeException(), isNull);
  });
}
