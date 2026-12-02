import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/shift.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  Future<void> pump(WidgetTester t, MockClient c, {List<String> perms = const ['sell', 'return', 'shifts_all']}) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    final api = Api('http://x', client: c)..token = 't'..perms = perms;
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: ShiftScreen(api: api))));
    await t.pumpAndSettle();
  }

  MockClient server(List<String> posts) => MockClient((req) async {
        if (req.method == 'POST') { posts.add('${req.url.path} ${req.body}'); return js({'ok': true}); }
        if (req.url.path == '/shift/summary') return js({'salesCount': 0, 'salesTotalPiasters': 0, 'cashSalesPiasters': 0, 'cardSalesPiasters': 0, 'creditSalesPiasters': 0, 'floatPiasters': 10000, 'cashRefundsPiasters': 0, 'drawerExpensesPiasters': 0, 'customerSupplierCashPiasters': 0, 'drawerInPiasters': 5000, 'drawerOutPiasters': 3000, 'expectedPiasters': 12000});
        if (req.url.path == '/shift/drawer') return js([{'kind': 'IN', 'amountPiasters': 5000, 'reason': 'فكة من البنك'}, {'kind': 'OUT', 'amountPiasters': 3000, 'reason': 'سلفة'}]);
        if (req.url.path == '/shift') return js({'id': 1, 'openedAt': '2026-11-30T09:00:00Z'});
        return js([]);
      });

  testWidgets('manager sees in/out buttons, the moves, and the summary lines; the expected figure includes them', (t) async {
    await pump(t, server([]));
    expect(find.byKey(const Key('drawerIn')), findsOneWidget);
    expect(find.byKey(const Key('drawerOut')), findsOneWidget);
    expect(find.byKey(const Key('drawerOpen')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('sumDrawerIn'))).data, '50.00');
    expect(t.widget<Text>(find.byKey(const Key('sumDrawerOut'))).data, '-30.00');
    expect(t.widget<Text>(find.byKey(const Key('sumExpected'))).data, '120.00');
    expect(find.textContaining('فكة من البنك'), findsOneWidget);
  });

  testWidgets('pay-in sends the amount in piasters with the reason; an empty reason is refused with the fix and sends nothing', (t) async {
    final posts = <String>[];
    await pump(t, server(posts));
    await t.tap(find.byKey(const Key('drawerIn'))); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '25'); await t.tap(find.text('تم')); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), ''); await t.tap(find.text('تم')); await t.pumpAndSettle();
    expect(find.textContaining('السبب مطلوب'), findsOneWidget);
    expect(posts, isEmpty);
    await t.pump(const Duration(seconds: 6)); await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('drawerIn'))); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '25'); await t.tap(find.text('تم')); await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'فكة'); await t.tap(find.text('تم')); await t.pumpAndSettle();
    expect(posts.single, contains('/shift/drawer'));
    expect(posts.single, contains('"amountPiasters":2500'));
    expect(posts.single, contains('"kind":"IN"'));
  });

  testWidgets('a cashier has no drawer buttons', (t) async {
    await pump(t, server([]), perms: const ['sell', 'return']);
    expect(find.byKey(const Key('drawerIn')), findsNothing);
    expect(find.byKey(const Key('drawerOpen')), findsNothing);
  });
}
