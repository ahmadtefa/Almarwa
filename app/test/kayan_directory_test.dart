import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/kayan.dart';
import 'package:almarwa_lite/kayan_directory.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  late Api api;
  late List<String> asked;
  var configured = true;

  setUp(() {
    asked = [];
    configured = true;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      asked.add(req.url.toString());
      if (p == '/kayan/state') {
        return _json({'configured': configured, 'connected': true, 'pending': 0, 'failed': 0, 'decisions': 0});
      }
      if (p == '/kayan/items') {
        final q = req.url.queryParameters['q'] ?? '';
        final all = [
          {'kayanId': 'k1', 'code': 'T1', 'barcode': '7001', 'nameAr': 'شاي كيان', 'pricePiasters': 1250, 'stock': 40},
          {'kayanId': 'k2', 'code': 'S1', 'barcode': '7002', 'nameAr': 'سكر كيان', 'pricePiasters': 3000, 'stock': 7},
        ];
        return _json(q.isEmpty ? all : all.where((i) => '${i['nameAr']}'.contains(q)).toList());
      }
      if (p == '/kayan/customers') {
        return _json([
          {'kayanId': 'c1', 'code': 'CUS-1', 'nameAr': 'شركة النور', 'phone': '01000000000'},
        ]);
      }
      if (p == '/settings') return _json({'shopName': 'المحل'});
      return _json([]);
    });
    api = Api('http://x', client: client)..token = 't';
  });

  Widget app(Widget home) => MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: home),
      );

  Future<void> openDialog(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(Builder(builder: (ctx) => Center(child: TextButton(
      key: const Key('open'),
      onPressed: () => showKayanDirectory(ctx, api),
      child: const Text('افتح'),
    )))));
    await t.tap(find.byKey(const Key('open')));
    await t.pumpAndSettle();
  }

  testWidgets('the office catalogue is shown with its price and stock, read only', (t) async {
    await openDialog(t);
    expect(find.text('دليل المروه (قراءة فقط)'), findsOneWidget);
    expect(find.text('شاي كيان'), findsOneWidget);
    expect(find.text('12.50 ج.م'), findsOneWidget);
    expect(find.text('المخزون 40'), findsOneWidget);
    // nothing on the row offers a change
    expect(find.byIcon(Icons.edit), findsNothing);
    expect(find.byIcon(Icons.delete), findsNothing);
  });

  testWidgets('the customers tab lists the office customers with their phone', (t) async {
    await openDialog(t);
    await t.tap(find.text('العملاء'));
    await t.pumpAndSettle();
    expect(find.text('شركة النور'), findsOneWidget);
    expect(find.text('CUS-1 · 01000000000'), findsOneWidget);
  });

  testWidgets('a search asks the office copy for that word', (t) async {
    await openDialog(t);
    await t.enterText(find.byKey(const Key('kayanDirSearch')), 'سكر');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(asked.any((u) => u.contains('/kayan/items') && u.contains('q=%D8%B3%D9%83%D8%B1')), isTrue);
    expect(find.text('سكر كيان'), findsOneWidget);
    expect(find.text('شاي كيان'), findsNothing);
  });

  testWidgets('«مسح» empties the search and brings the whole list back', (t) async {
    await openDialog(t);
    await t.enterText(find.byKey(const Key('kayanDirSearch')), 'سكر');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('شاي كيان'), findsNothing);
    await t.tap(find.byKey(const Key('kayanDirClear')));
    await t.pumpAndSettle();
    expect(find.text('شاي كيان'), findsOneWidget);
    expect(find.text('سكر كيان'), findsOneWidget);
  });

  testWidgets('the till shows the directory button only when it is paired', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final poller = KayanPoller(api, every: const Duration(days: 1));
    addTearDown(poller.dispose);

    configured = false;
    await poller.refresh();
    await t.pumpWidget(app(CashierScreen(api: api, kayan: poller)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('kayanDirBtn')), findsNothing);

    configured = true;
    await poller.refresh();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('kayanDirBtn')), findsOneWidget);
  });
}
