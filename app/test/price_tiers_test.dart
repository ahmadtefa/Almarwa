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

Future<void> _scan(WidgetTester t, String code) async {
  await t.enterText(find.byKey(const Key('scan')), code);
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pumpAndSettle();
}

/// سعر شريحة الكمية على الشاشة: الكمية اللي توصل الشريحة بتتسعّر بسعرها، والشاشة بتعرض نفس
/// اللي السيرفر هيحاسب بيه — مفيش فرق بين اللي الكاشير شايفه واللي الفاتورة بتقوله.
void main() {
  late Api api;
  Map<String, dynamic>? lastSale;
  setUp(() {
    lastSale = null;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 500,
        'priceTiers': [{'minQty': 12, 'pricePiasters': 900}, {'minQty': 24, 'pricePiasters': 800}]});
      if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
      if (p == '/items') return _json([]);
      if (p == '/sales' && req.method == 'POST') {
        lastSale = jsonDecode(req.body) as Map<String, dynamic>;
        return _json({'number': 1, 'totalPiasters': 10800, 'subtotalPiasters': 10800, 'discountPiasters': 0,
          'cashPiasters': 10800, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
      return _json([]);
    });
    api = Api('http://x', client: client)..token = 't';
  });

  Widget app() => MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: CashierScreen(api: api)));

  testWidgets('١٢ قطعة بتتسعّر بسعر الشريحة (٩.٠٠) والسيرفر بياخد نفس السعر', (t) async {
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111'); // قطعة واحدة بسعر الرف ١٠.٠٠
    for (var n = 1; n < 12; n++) { await _scan(t, '111'); }
    await t.pumpAndSettle();
    expect(find.textContaining('108.00'), findsWidgets); // ١٢ × ٩.٠٠

    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(lastSale, isNotNull);
    final line = (lastSale!['lines'] as List).first as Map<String, dynamic>;
    expect(line['qty'], 12);
    expect(line['unitPricePiasters'], 900);
  });

  testWidgets('٢٤ قطعة بتتسعّر بسعر الشريحة التانية (٨.٠٠)', (t) async {
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    for (var n = 0; n < 24; n++) { await _scan(t, '111'); }
    await t.pumpAndSettle();
    expect(find.textContaining('192.00'), findsWidgets); // ٢٤ × ٨.٠٠
  });
}
