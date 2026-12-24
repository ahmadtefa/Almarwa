import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

const _shai = {'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 3};
const _zeit = {'id': 2, 'name': 'زيت', 'pricePiasters': 12000, 'unitType': 'PIECE', 'stock': 10,
  'sellUnit': {'id': 9, 'name': 'كرتونة', 'factor': 12, 'pricePiasters': 12000}};
const _lahma = {'id': 3, 'name': 'لحمة', 'pricePiasters': 30000, 'unitType': 'WEIGHT', 'stock': 1500,
  'scaleWeightGrams': 2000, 'viaScale': true};

void main() {
  late Api api;
  late int salesCalls;
  setUp(() {
    salesCalls = 0;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/quick') return _json([_shai]);
      if (p == '/categories') return _json([]);
      if (p == '/auth/badge-check') return _json({'isBadge': false});
      if (p == '/items/barcode/111') return _json(_shai);
      if (p == '/items/barcode/777') return _json(_zeit);
      if (p == '/items/barcode/888') return _json(_lahma);
      if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
      if (p == '/sales') { salesCalls++; return _json({'id': 1, 'number': 10000001}, 201); }
      return _json([]);
    });
    api = Api('http://x', client: client)..token = 't';
  });

  Widget app() => MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: CashierScreen(api: api)),
      );

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
  }

  Future<void> scan(WidgetTester t, String code) async {
    await t.enterText(find.byKey(const Key('scan')), code);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
  }

  final warn = find.byKey(const Key('stockWarn'));

  testWidgets('التحذير بيظهر وقت اختيار الصنف لما الكمية تعدّي الرصيد، مش عند «دفع»', (t) async {
    await open(t);
    for (var i = 0; i < 3; i++) { await scan(t, '111'); }
    // 3 قطع من رصيد 3: لسه مفيش تحذير
    expect(warn, findsNothing);
    // الرابعة عدّت الرصيد: الرسالة ظهرت في نفس لحظة الإضافة، وقبل أي «دفع»
    await scan(t, '111');
    expect(warn, findsOneWidget);
    expect(find.descendant(of: warn, matching: find.textContaining('الكمية المطلوبة من «شاي» أكبر من الرصيد (3)')), findsOneWidget);
    expect(find.descendant(of: warn, matching: find.textContaining('قلّل الكمية أو سجّل استلام بضاعة الأول')), findsOneWidget);
    // ونفس الجملة في إشعار فوري، مش بعد ما يحاول يدفع
    expect(find.textContaining('أكبر من الرصيد (3)'), findsWidgets);
    expect(salesCalls, 0);
    // رجّع الكمية للرصيد: التحذير بيروح
    await t.tap(find.descendant(of: find.byKey(const Key('line0')), matching: find.byTooltip('نقص')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(warn, findsNothing);
  });

  testWidgets('زرار «زيادة» بيحذّر في نفس الضغطة اللي عدّت الرصيد', (t) async {
    await open(t);
    await scan(t, '111');
    final plus = find.descendant(of: find.byKey(const Key('line0')), matching: find.byTooltip('زيادة'));
    await t.tap(plus); await t.pump();
    await t.tap(plus); await t.pump();
    // 3 قطع: على الرصيد بالظبط
    expect(warn, findsNothing);
    await t.tap(plus);
    await t.pump();
    expect(warn, findsOneWidget);
    expect(find.descendant(of: warn, matching: find.textContaining('أكبر من الرصيد (3)')), findsOneWidget);
    expect(salesCalls, 0);
  });

  testWidgets('الكرتونة بتتحسب بعدد قطعها: كرتونة 12 من رصيد 10 بتحذّر على طول', (t) async {
    await open(t);
    await scan(t, '777');
    expect(warn, findsOneWidget);
    expect(find.descendant(of: warn, matching: find.textContaining('الكمية المطلوبة من «زيت» أكبر من الرصيد (10)')), findsOneWidget);
  });

  testWidgets('الموزون: الوزن اللي عدّى الجرامات اللي في المخزن بيحذّر على طول', (t) async {
    await open(t);
    await scan(t, '888');
    expect(warn, findsOneWidget);
    expect(find.descendant(of: warn, matching: find.textContaining('الكمية المطلوبة من «لحمة» أكبر من الرصيد (1500)')), findsOneWidget);
  });
}
