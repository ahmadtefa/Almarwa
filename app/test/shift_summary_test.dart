import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/shift.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  Future<void> pump(WidgetTester t, MockClient c) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final api = Api('http://x', client: c)..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: ShiftScreen(api: api))));
    await t.pumpAndSettle();
  }

  testWidgets('shift screen shows sales total and what the drawer should hold', (t) async {
    await pump(t, MockClient((req) async {
      if (req.url.path == '/shift/summary') return js({'salesCount': 2, 'salesTotalPiasters': 5000, 'cashSalesPiasters': 2000, 'cardSalesPiasters': 3000, 'creditSalesPiasters': 0, 'floatPiasters': 10000, 'cashRefundsPiasters': 2000, 'drawerExpensesPiasters': 0, 'customerSupplierCashPiasters': 0, 'expectedPiasters': 10000});
      if (req.url.path == '/shift') return js({'id': 1, 'openedAt': '2026-11-30T09:00:00Z'});
      return js([]);
    }));
    expect(find.byKey(const Key('shiftSummary')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('sumTotal'))).data, '50.00');
    expect(t.widget<Text>(find.byKey(const Key('sumExpected'))).data, '100.00');
  });

  testWidgets('hidden by the owner: no summary, no crash', (t) async {
    await pump(t, MockClient((req) async {
      if (req.url.path == '/shift/summary') return js({'message': 'صاحب المحل قافل عرض مبلغ الدرج للكاشير.'}, 403);
      if (req.url.path == '/shift') return js({'id': 1, 'openedAt': '2026-11-30T09:00:00Z'});
      return js([]);
    }));
    expect(find.byKey(const Key('shiftSummary')), findsNothing);
    expect(find.text('قفل الوردية'), findsOneWidget);
  });
}
