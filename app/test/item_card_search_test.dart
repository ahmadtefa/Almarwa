import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('item card: search filters its sale and movement rows', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/items' && req.method == 'GET') return js([{'id': 1, 'name': 'شاي', 'pricePiasters': 1500, 'stock': 5, 'unitType': 'PIECE', 'units': []}]);
      if (p == '/categories') return js([]);
      if (p == '/items/1/card') return js({
        'item': {'name': 'شاي', 'unitType': 'PIECE', 'stock': 5, 'shelf': null, 'costPiasters': 1000},
        'from': '2026-11-01', 'to': '2026-12-02',
        'totals': {'soldQty': 3, 'salesPiasters': 4500, 'purchasedQty': 10, 'profitPiasters': 1500},
        'salesLines': [
          {'saleNumber': 13, 'qty': 1, 'amountPiasters': 1500, 'at': '2026-12-01T10:00:00.000Z', 'seller': 'منى', 'customer': 'أستاذة سامية'},
          {'saleNumber': 21, 'qty': 2, 'amountPiasters': 3000, 'at': '2026-12-02T10:00:00.000Z', 'seller': 'حسن'},
        ],
        'moves': [
          {'type': 'PURCHASE', 'qty': 10, 'balance': 10, 'at': '2026-11-20T10:00:00.000Z', 'note': 'فاتورة شراء 00000005', 'party': 'مورد الشاي'},
          {'type': 'ADJUST', 'qty': -1, 'balance': 5, 'at': '2026-11-25T10:00:00.000Z', 'note': 'عجز جرد'},
        ],
      });
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    api.role = 'OWNER'; api.perms = const ['items_edit', 'stock_manage', 'cost'];
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), localizationsDelegates: GlobalMaterialLocalizations.delegates, supportedLocales: const [Locale('ar')], home: Scaffold(body: ItemsScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('card-1')));
    await t.pumpAndSettle();
    // كل الصفوف ظاهرة قبل البحث
    expect(find.byKey(const Key('cardSale-13')), findsOneWidget);
    expect(find.byKey(const Key('cardSale-21')), findsOneWidget);
    expect(find.textContaining('عجز جرد'), findsOneWidget);
    // البحث باسم البائع يفلتر الباقي
    await t.enterText(find.byKey(const Key('cardSearch')), 'منى');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cardSale-13')), findsOneWidget);
    expect(find.byKey(const Key('cardSale-21')), findsNothing);
    expect(find.textContaining('عجز جرد'), findsNothing);
    // البحث باسم العميل يفلتر على سطر البيع
    await t.enterText(find.byKey(const Key('cardSearch')), 'سامية');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cardSale-13')), findsOneWidget);
    expect(find.byKey(const Key('cardSale-21')), findsNothing);
    // البحث باسم المورد يفلتر على حركة الشراء
    await t.enterText(find.byKey(const Key('cardSearch')), 'مورد الشاي');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cardSale-13')), findsNothing);
    expect(find.textContaining('فاتورة شراء'), findsOneWidget);
    // بحث بلا نتيجة يقول كده بوضوح
    await t.enterText(find.byKey(const Key('cardSearch')), 'كلام مش موجود');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cardNoResults')), findsOneWidget);
    // مسح البحث يرجع كل الصفوف
    await t.enterText(find.byKey(const Key('cardSearch')), '');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cardSale-21')), findsOneWidget);
    expect(find.textContaining('عجز جرد'), findsOneWidget);
    // زرارا التصدير موجودين
    expect(find.byKey(const Key('cardExportExcel')), findsOneWidget);
    expect(find.byKey(const Key('cardExportPdf')), findsOneWidget);
  });

  test('cardExportRows: same rows as the screen, filtered by the search text', () {
    final c = {
      'item': {'name': 'شاي', 'unitType': 'PIECE', 'stock': 5},
      'from': '2026-11-01', 'to': '2026-12-02',
      'totals': {'soldQty': 3, 'salesPiasters': 4500, 'purchasedQty': 10, 'profitPiasters': 1500},
      'salesLines': [
        {'saleNumber': 13, 'qty': 1, 'amountPiasters': 1500, 'at': '2026-12-01T10:00:00.000Z', 'seller': 'منى', 'customer': 'أستاذة سامية'},
        {'saleNumber': 21, 'qty': 2, 'amountPiasters': 3000, 'at': '2026-12-02T10:00:00.000Z', 'seller': 'حسن'},
      ],
      'moves': [
        {'type': 'PURCHASE', 'qty': 10, 'balance': 10, 'at': '2026-11-20T10:00:00.000Z', 'note': 'فاتورة شراء 00000005', 'party': 'مورد الشاي'},
      ],
    };
    final all = cardExportRows(c);
    expect(all.length, 3);
    expect(all[0][1], 'بيع');
    expect(all[0][2], contains('00000013'));
    expect(all[0][2], contains('منى'));
    expect(all[0][4], '15.00');
    expect(all[2][1], 'شراء');
    // البحث باسم البائع يسيب سطره بس
    final filtered = cardExportRows(c, q: 'حسن');
    expect(filtered.length, 1);
    expect(filtered[0][2], contains('00000021'));
    // والبحث باسم العميل أو المورد كمان
    final byCustomer = cardExportRows(c, q: 'سامية');
    expect(byCustomer.length, 1);
    expect(byCustomer[0][2], contains('00000013'));
    final bySupplier = cardExportRows(c, q: 'مورد الشاي');
    expect(bySupplier.length, 1);
    expect(bySupplier[0][1], 'شراء');
  });
}
