import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/cart.dart';
import 'package:almarwa_lite/money.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  test('invoice numbers pad to 8 digits; longer old numbers show as they are', () {
    expect(fmtInvNo(1), '00000001');
    expect(fmtInvNo(12345678), '12345678');
    expect(fmtInvNo(123456789), '123456789'); // old data, never mangled
  });

  test('cart price override: totals and the sale payload use it, refresh keeps it', () {
    final c = Cart();
    c.add(1, 'شاي', 1000, qty: 2, code: '111');
    c.lines[0].overridePricePiasters = 700;
    expect(c.subtotal, 1400);
    final j = c.toSaleJson(cash: 1400, card: 0);
    expect((j['lines'] as List).first['overridePricePiasters'], 700);
    expect((j['lines'] as List).first['unitPricePiasters'], 1000); // the list price, for freshness checks
    final changed = c.refreshPrices({1: 1200});
    expect(changed, isEmpty); // an overridden line keeps the typed price silently
    expect(c.lines[0].pricePiasters, 1200);
    expect(c.lines[0].effectivePricePiasters, 700);
    // clearing the override falls back to the (new) list price
    c.lines[0].overridePricePiasters = null;
    expect(c.lines[0].effectivePricePiasters, 1200);
    // held-cart round trip keeps the override
    final back = Cart.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
    c.lines[0].overridePricePiasters = 700;
    expect(Cart.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>).lines[0].overridePricePiasters, 700);
    expect(back.lines[0].code, '111');
  });

  test('monthly pnl table: day rows, totals and expense categories', () {
    final t = tableFor('pnl', {
      'month': '2026-12', 'basis': 'الفترة على أساس تاريخ كل عملية زي ما اتسجلت، من غير تسوية استحقاق.',
      'days': [
        {'day': '2026-12-01', 'count': 3, 'grossPiasters': 10000, 'returnsPiasters': 1000, 'netPiasters': 9000, 'profitPiasters': 2000, 'expensesPiasters': 500, 'profitAfterExpensesPiasters': 1500},
      ],
      'expensesByCategory': [{'category': 'إيجار', 'totalPiasters': 50000}],
      'totals': {'invoices': 3, 'grossPiasters': 10000, 'returnsPiasters': 1000, 'netPiasters': 9000, 'cogsPiasters': 7000, 'grossProfitPiasters': 2000, 'expensesPiasters': 500, 'netProfitPiasters': 1500},
    });
    expect(t.title, 'أرباح وخسائر الشهر');
    expect(t.rows.single[4], '90.00'); // الصافي
    expect(t.rows.single[5], '70.00'); // التكلفة = الصافي - مجمل الربح
    expect(t.totals!.last, '15.00'); // صافي الربح
    expect(t.notes.join(' '), contains('إيجار: 500.00'));
    expect(t.notes.first, contains('تاريخ كل عملية'));
  });

  test('dead stock table', () {
    final t = tableFor('dead', {'rows': [{'name': 'مكرونة', 'stock': 4, 'unitType': 'PIECE', 'shelf': 'رف 2'}]});
    expect(t.rows.single, ['مكرونة', '4', 'رف 2']);
  });

  group('cashier price edit and cost toggle', () {
    late Api api;
    Map<String, dynamic>? lastSale;
    setUp(() {
      lastSale = null;
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((req) async {
        final p = req.url.path;
        if (p == '/settings') return _json({'shopName': 'المحل'});
        if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'costPiasters': 600, 'unitType': 'PIECE', 'stock': 9});
        if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
        if (p == '/sales' && req.method == 'POST') { lastSale = jsonDecode(req.body) as Map<String, dynamic>; return _json({'number': 1, 'totalPiasters': 700, 'subtotalPiasters': 700, 'discountPiasters': 0, 'cashPiasters': 700, 'cardPiasters': 0, 'changePiasters': 0}, 201); }
        if (p == '/items') return _json([]);
        return _json([]);
      });
      api = Api('http://x', client: client)
        ..token = 't'
        ..role = 'MANAGER'
        ..perms = ['sell', 'return', 'price_edit', 'cost'];
    });

    Widget app() => MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: CashierScreen(api: api)),
        );

    testWidgets('price edit sets an override, shows the list price struck through, and the sale carries it', (t) async {
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('scan')), '111');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      // open the price dialog from the price cell and type 7
      await t.tap(find.text('10.00').first);
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('priceEditField')), '7');
      await t.tap(find.byKey(const Key('priceEditSave')));
      await t.pumpAndSettle();
      expect(find.text('7.00'), findsWidgets); // the new price
      // the sale payload carries the override
      await t.tap(find.byKey(const Key('payBtn')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirmPay')));
      await t.pumpAndSettle();
      expect(lastSale?['lines']?[0]?['overridePricePiasters'], 700);
    });

    testWidgets('cost toggle shows then hides the invoice cost', (t) async {
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('scan')), '111');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('التكلفة'), findsNothing);
      await t.ensureVisible(find.byKey(const Key('cartCostBtn')));
      await t.tap(find.byKey(const Key('cartCostBtn')));
      await t.pumpAndSettle();
      expect(find.text('التكلفة'), findsOneWidget);
      expect(find.text('6.00'), findsWidgets); // cost of one tea
      await t.tap(find.byKey(const Key('cartCostBtn')));
      await t.pumpAndSettle();
      expect(find.text('التكلفة'), findsNothing);
    });

    testWidgets('a cashier without the price_edit permission gets no price editing', (t) async {
      api.role = 'CASHIER'; api.perms = ['sell', 'return'];
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('scan')), '111');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await t.tap(find.text('10.00').first);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('priceEditField')), findsNothing);
      expect(find.byKey(const Key('cartCostBtn')), findsNothing); // no cost permission either
    });
  });
}
