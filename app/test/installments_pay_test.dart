import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/alerts.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: child));

void main() {
  testWidgets('the pay screen has cash and card, and a short payment stops and asks for the customer', (t) async {
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? posted;
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _j({'shopName': 'المحل', 'receiptFooter': ''});
      if (p == '/items/quick') return _j([]);
      if (p == '/items/barcode/111') return _j({'id': 1, 'name': 'شنطة', 'pricePiasters': 30000, 'unitType': 'PIECE', 'stock': 9});
      if (p == '/parties') return _j([{'id': 7, 'name': 'علي حسن', 'phone': '01000000001'}]);
      if (p == '/items/instalment-prices') return _j({'months': 4, 'rows': [{'itemId': 1, 'unitId': null, 'pricePiasters': 26000}]});
      if (p == '/items/instalment-prices') return _j({'months': 4, 'rows': [{'itemId': 1, 'unitId': null, 'pricePiasters': 26000}]});
      if (p == '/sales' && req.method == 'POST') { posted = jsonDecode(req.body) as Map<String, dynamic>; return _j({'id': 1, 'number': 5, 'totalPiasters': 30000, 'cashPiasters': 10000, 'cardPiasters': 0, 'changePiasters': 0}, 201); }
      return _j([]);
    });
    final api = Api('http://x', client: client)..token = 't'..perms = ['sell', 'credit_sale'];
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(CashierScreen(api: api)));
    await t.pumpAndSettle();

    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();

    // الكاش بيتعبى لوحده بالإجمالي، والكارت خانة فاضية بيكتبها اللي بيدفع
    expect(t.widget<TextField>(find.byKey(const Key('cashField'))).controller!.text, '300.00');
    expect(find.byKey(const Key('cardField')), findsOneWidget);

    await t.enterText(find.byKey(const Key('cashField')), '100');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('creditRemainder')), findsOneWidget); // الباقي على الحساب، مش كارت مخترع
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    // البرنامج وقف وطلب العميل
    expect(find.byKey(const Key('creditCustomer')), findsOneWidget);
    expect(posted, isNull);
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    expect(posted, isNull);
  });

  testWidgets('a real split payment goes through as typed cash + card', (t) async {
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? posted;
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _j({'shopName': 'المحل', 'receiptFooter': ''});
      if (p == '/items/quick') return _j([]);
      if (p == '/items/barcode/111') return _j({'id': 1, 'name': 'شنطة', 'pricePiasters': 30000, 'unitType': 'PIECE', 'stock': 9});
      if (p == '/sales' && req.method == 'POST') { posted = jsonDecode(req.body) as Map<String, dynamic>; return _j({'id': 1, 'number': 5, 'totalPiasters': 30000, 'cashPiasters': 20000, 'cardPiasters': 10000, 'changePiasters': 0}, 201); }
      return _j([]);
    });
    final api = Api('http://x', client: client)..token = 't'..perms = ['sell', 'credit_sale'];
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(CashierScreen(api: api)));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cashField')), '200');
    await t.enterText(find.byKey(const Key('cardField')), '100');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(posted, isNotNull);
    expect(posted!['cashPiasters'], 20000);
    expect(posted!['cardPiasters'], 10000);
  });

  testWidgets('with the instalment chip on, a short payment asks for the customer then the plan, and the sale carries it', (t) async {
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? posted;
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _j({'shopName': 'المحل', 'receiptFooter': ''});
      if (p == '/items/quick') return _j([]);
      if (p == '/items/barcode/111') return _j({'id': 1, 'name': 'شنطة', 'pricePiasters': 30000, 'unitType': 'PIECE', 'stock': 9});
      if (p == '/parties') return _j([{'id': 7, 'name': 'علي حسن', 'phone': '01000000001'}]);
      if (p == '/items/instalment-prices') return _j({'months': 4, 'rows': [{'itemId': 1, 'unitId': null, 'pricePiasters': 26000}]});
      if (p == '/sales' && req.method == 'POST') { posted = jsonDecode(req.body) as Map<String, dynamic>; return _j({'id': 1, 'number': 5, 'totalPiasters': 30000, 'cashPiasters': 10000, 'cardPiasters': 0, 'changePiasters': 0}, 201); }
      return _j([]);
    });
    final api = Api('http://x', client: client)..token = 't'..perms = ['sell', 'credit_sale'];
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(CashierScreen(api: api)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('installmentChip')), findsOneWidget);
    await t.tap(find.byKey(const Key('installmentChip')));
    await t.pumpAndSettle();
    // الشهور بتتسأل قبل الدفع: هي اللي بتحدد سعر التقسيط
    expect(find.byKey(const Key('instMonthsAsk')), findsOneWidget);
    await t.enterText(find.byKey(const Key('instMonthsAsk')), '4');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('instMonthsOk')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cashField')), '100');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    // العميل الأول
    await t.tap(find.byKey(const Key('creditCustomer')));
    await t.pumpAndSettle();
    await t.tap(find.text('علي حسن').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('restCredit')));
    await t.pumpAndSettle();
    // بعدها شاشة التقسيط
    expect(find.byKey(const Key('instCountText')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('instCountText'))).data, contains('4'));
    await t.tap(find.byKey(const Key('instOk')));
    await t.pumpAndSettle();
    expect(posted, isNotNull);
    expect(posted!['partyId'], 7);
    expect((posted!['installments'] as Map)['count'], 4);
    expect((posted!['installments'] as Map)['every'], 'MONTH');
    expect(posted!['installmentMonths'], 4);
    expect(((posted!['lines'] as List).first as Map)['priceList'], 'INSTALMENT');
  });

  testWidgets('the customers screen has the four tabs, and the instalment tab shows the next one', (t) async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/parties') return _j([
        {'id': 1, 'name': 'علي حسن', 'phone': '01000000001', 'kind': 'CUSTOMER', 'discountPct': 0, 'purchasesPiasters': 30000},
        {'id': 2, 'name': 'منى', 'phone': '01000000002', 'kind': 'CUSTOMER', 'discountPct': 0, 'purchasesPiasters': 5000},
      ]);
      if (p == '/parties/balances') return _j({'rows': [{'id': 1, 'name': 'علي حسن', 'kind': 'CUSTOMER', 'remainingPiasters': 20000}], 'receivablesPiasters': 20000, 'customerCreditsPiasters': 0, 'payablesPiasters': 0});
      if (p == '/installments/customers') return _j({'rows': [{'partyId': 1, 'name': 'علي حسن', 'remainingPiasters': 20000, 'lateCount': 1, 'latePiasters': 5000, 'nextDueAt': '2026-12-01T00:00:00.000Z', 'nextPiasters': 5000, 'plans': 1}], 'lateCount': 1, 'latePiasters': 5000});
      return _j([]);
    });
    final api = Api('http://x', client: client)..token = 't'..role = 'OWNER';
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(PartiesScreen(api: api, kind: 'CUSTOMER')));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('tabAll')), findsOneWidget);
    expect(find.byKey(const Key('tabDue')), findsOneWidget);
    expect(find.byKey(const Key('tabPaid')), findsOneWidget);
    expect(find.byKey(const Key('tabInstallment')), findsOneWidget);

    await t.tap(find.byKey(const Key('tabDue')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('party-1')), findsOneWidget);
    expect(find.byKey(const Key('party-2')), findsNothing); // مسدد، مش عليه باقي

    await t.tap(find.byKey(const Key('tabPaid')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('party-2')), findsOneWidget);
    expect(find.byKey(const Key('party-1')), findsNothing);

    await t.tap(find.byKey(const Key('tabInstallment')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('party-1')), findsOneWidget);
    expect(find.textContaining('القسط الجاي'), findsOneWidget);
    expect(find.text('متأخر'), findsWidgets);
  });

  testWidgets('a late instalment shows in the alerts with the customer name and the amount', (t) async {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/alerts') return _j({'count': 1, 'counts': {'out': 0, 'low': 0, 'installment': 1}, 'rows': [
        {'id': 44, 'kind': 'INSTALLMENT', 'item': null, 'partyId': 1, 'partyName': 'علي حسن', 'amountPiasters': 5000, 'dueAt': '2026-12-01T00:00:00.000Z', 'seq': 2},
      ]});
      return _j([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(AlertsScreen(api: api)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('installmentAlerts')), findsOneWidget);
    expect(find.textContaining('علي حسن'), findsWidgets);
    expect(find.textContaining('50.00'), findsWidgets);
    expect(find.byKey(const Key('collectCash-44')), findsOneWidget);
    expect(find.byKey(const Key('collectCard-44')), findsOneWidget);
  });
}
