import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:almarwa_lite/whatsapp_receipt.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// إيصال واتساب: نص الرسالة بياخد نفس رقم الفاتورة وإجماليها وطرق الدفع اللي على الورق،
/// والزرار موجود جنب الطباعة بعد البيع.
void main() {
  test('الرسالة فيها رقم الفاتورة ٨ أرقام والإجمالي وطرق الدفع واسم العميل', () {
    final msg = whatsappReceiptMessage({
      'number': 1234, 'totalPiasters': 15000, 'cashPiasters': 10000, 'cardPiasters': 5000,
      'walletPiasters': 0, 'instapayPiasters': 0, 'creditPiasters': 0, 'party': {'name': 'أحمد'},
    }, 'سوبر ماركت المروه');
    expect(msg, contains('00001234'));
    expect(msg, contains('150.00'));
    expect(msg, contains('نقدي 100.00'));
    expect(msg, contains('كارت 50.00'));
    expect(msg, contains('أحمد'));
    expect(msg, contains('سوبر ماركت المروه'));
    expect(msg, isNot(contains('محفظة'))); // الطرق اللي مادفعتش مابتتكتبش
  });

  test('الآجل والمحفظة بيتكتبوا في الرسالة لما يتستخدموا', () {
    final msg = whatsappReceiptMessage({
      'number': 77, 'totalPiasters': 10000, 'cashPiasters': 2000, 'cardPiasters': 0,
      'walletPiasters': 5000, 'instapayPiasters': 0, 'creditPiasters': 3000,
    }, 'المحل');
    expect(msg, contains('00000077'));
    expect(msg, contains('محفظة 50.00'));
    expect(msg, contains('آجل 30.00'));
    expect(msg, isNot(contains('كارت')));
  });

  testWidgets('بعد البيع: زرار واتساب جنب طباعة الإيصال', (t) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 9});
      if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
      if (p == '/items') return _json([]);
      if (p == '/sales' && req.method == 'POST') {
        return _json({'number': 1, 'totalPiasters': 1000, 'subtotalPiasters': 1000, 'discountPiasters': 0,
          'cashPiasters': 1000, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
      return _json([]);
    }))..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: CashierScreen(api: api))));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('waReceipt')), findsOneWidget);
    expect(find.byKey(const Key('printReceipt')), findsOneWidget);
  });
}
