import 'dart:convert';
import 'package:almarwa_lite/api.dart';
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
  final sales = <Map<String, dynamic>>[];
  late Api api;
  setUp(() {
    sales.clear();
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 9});
      if (p == '/loyalty/phone/01055544433') {
        return _json({'phone': '01055544433', 'name': 'عميل خصم', 'partyId': 3, 'discountPct': 15, 'totalPiasters': 0, 'tier': null, 'nextTier': null});
      }
      if (p.startsWith('/loyalty/phone/')) return _json({'phone': p.split('/').last, 'name': null, 'partyId': null, 'discountPct': 0, 'totalPiasters': 0, 'tier': null, 'nextTier': null});
      if (p == '/sales' && req.method == 'POST') {
        final b = jsonDecode(req.body) as Map<String, dynamic>;
        sales.add(b);
        final disc = b['discountPiasters'] as int? ?? 0;
        return _json({'number': 9, 'subtotalPiasters': 1000, 'discountPiasters': disc, 'totalPiasters': 1000 - disc,
          'cashPiasters': b['cashPiasters'] ?? 1000 - disc, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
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

  testWidgets('رقم عميل عليه خصم: الخصم بيظهر وبيتحسب لوحده وبيتبعت مع الفاتورة', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    // قبل الرقم: الإجمالي 10.00 ومفيش خصم
    expect(find.text('الإجمالي 10.00'), findsOneWidget);
    expect(find.byKey(const Key('customerDiscount')), findsNothing);
    // كتابة رقم عميل عليه 15%
    await t.enterText(find.byKey(const Key('loyaltyPhone')), '01055544433');
    await t.pump(const Duration(milliseconds: 400)); // phone-lookup debounce
    await t.pumpAndSettle();
    expect(find.text('العميل: عميل خصم - خصم 15% = 1.50'), findsOneWidget);
    expect(find.text('الإجمالي 8.50'), findsOneWidget);
    // خانة النقدي (لسه ما اتلمستش) بتتبع الإجمالي الجديد
    expect(find.widgetWithText(TextField, '8.50'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(sales, hasLength(1));
    expect(sales.single['loyaltyPhone'], '01055544433');
    expect(sales.single['discountPiasters'], 150, reason: '15% من 10.00 = 1.50 بتتبعت للسيرفر زي ما ظهرت للكاشير');
    expect(find.text('فاتورة رقم 00000009'), findsOneWidget);
    await t.tap(find.text('تمام'));
    await t.pumpAndSettle();
  });

  testWidgets('رقم مش مسجل أو فاضي: مفيش خصم والإجمالي زي ما هو', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('loyaltyPhone')), '01000000000');
    await t.pump(const Duration(milliseconds: 400)); // phone-lookup debounce
    await t.pumpAndSettle();
    expect(find.byKey(const Key('customerDiscount')), findsNothing);
    expect(find.text('الإجمالي 10.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(sales.single['discountPiasters'] ?? 0, 0);
    await t.tap(find.text('تمام'));
    await t.pumpAndSettle();
  });
}
