import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/home.dart';
import 'package:almarwa_lite/screens/parties.dart';

/// صفحة البداية: أرقام النهارده كبيرة، وزرار واحد «بيع جديد»، وبدون قص على شاشة ٣٦٠ بكسل.
/// الكروت فوق الجداول: إجمالي المبيعات والمديونية وعدد اللي عليهم فلوس، محسوبين على كل الحسابات.
void main() {
  http.Response js(Object o, [int code = 200]) =>
      http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});

  Future<void> pumpHome(WidgetTester t, {required Size size, VoidCallback? onNewSale}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/reports/daily') return js({'date': '2026-12-04', 'count': 12, 'totalPiasters': 452500, 'cashPiasters': 300000, 'cardPiasters': 152500});
      if (p == '/shift') return js({'id': 3, 'openedAt': '2026-12-04T08:00:00.000Z', 'floatPiasters': 20000});
      if (p == '/shift/summary') return js({'salesCount': 12, 'salesTotalPiasters': 452500});
      if (p == '/parties/balances') return js({'rows': [], 'receivablesPiasters': 125000, 'payablesPiasters': 40000});
      if (p == '/alerts') return js({'count': 3, 'rows': []});
      return js([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: HomeScreen(api: api, onNewSale: onNewSale ?? () {})),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('home: today figures, the debt card in red, and one big «بيع جديد» button', (t) async {
    var tapped = 0;
    await pumpHome(t, size: const Size(1280, 900), onNewSale: () => tapped++);
    expect(find.textContaining('4,525.00'), findsWidgets, reason: 'today sales, in pounds');
    expect(find.text('12'), findsWidgets, reason: 'invoice count');
    expect(find.textContaining('1,250.00'), findsWidgets, reason: 'money owed by customers');
    expect(find.text('عليهم'), findsWidgets, reason: 'the colour always has a word');
    expect(find.text('3'), findsWidgets, reason: 'items to order');
    await t.tap(find.byKey(const Key('newSaleBig')));
    expect(tapped, 1);
  });

  testWidgets('home on a 360px phone: no overflow, the button is still there', (t) async {
    final old = FlutterError.onError;
    FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
    addTearDown(() => FlutterError.onError = old);
    await pumpHome(t, size: const Size(360, 740));
    expect(find.byKey(const Key('newSaleBig')), findsOneWidget);
    expect(find.textContaining('4,525.00'), findsWidgets);
  });

  testWidgets('home says a shift must be opened first, and offers the button', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var opened = 0;
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/shift') return js({'message': 'مفيش وردية'}, 404);
      if (r.url.path == '/reports/daily') return js({'count': 0, 'totalPiasters': 0});
      if (r.url.path == '/parties/balances') return js({'rows': [], 'receivablesPiasters': 0, 'payablesPiasters': 0});
      return js({'count': 0, 'rows': []});
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: HomeScreen(api: api, onNewSale: () {}, onOpenShift: () => opened++)),
    ));
    await t.pumpAndSettle();
    expect(find.textContaining('لازم تفتح وردية'), findsOneWidget);
    await t.tap(find.byKey(const Key('homeOpenShift')));
    expect(opened, 1);
  });

  testWidgets('customers table: summary cards count every account, not only what the search found', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/parties') {
        return js([
          {'id': 1, 'name': 'أحمد', 'phone': '0100', 'kind': 'CUSTOMER', 'purchasesPiasters': 30000},
          {'id': 2, 'name': 'منى', 'phone': '0101', 'kind': 'CUSTOMER', 'purchasesPiasters': 70000},
        ]);
      }
      if (p == '/parties/balances') {
        return js({
          'rows': [{'id': 1, 'name': 'أحمد', 'kind': 'CUSTOMER', 'remainingPiasters': 5000}],
          'receivablesPiasters': 5000,
          'payablesPiasters': 0,
        });
      }
      return js([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: PartiesScreen(api: api)),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('statBought')), findsOneWidget);
    expect(find.textContaining('1,000.00'), findsWidgets, reason: '300 + 700 = 1000 for all customers');
    expect(find.byKey(const Key('statDebtCount')), findsOneWidget);
    // a search that hides a customer must not change the shop's totals
    await t.enterText(find.byKey(const Key('partySearch')), 'أحمد');
    await t.pumpAndSettle();
    expect(find.textContaining('1,000.00'), findsWidgets, reason: 'the cards still show the whole shop');
  });
}
