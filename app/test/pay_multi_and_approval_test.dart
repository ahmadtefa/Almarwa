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

/// الفاتورة الواحدة بأكتر من طريقة دفع + موافقة المدير لما حد الائتمان يتعدّى.
void main() {
  late Api api;
  late List<Map<String, dynamic>> posts;
  var needApproval = false;

  setUp(() {
    posts = [];
    needApproval = false;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 10000, 'unitType': 'PIECE', 'stock': 9});
      if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
      if (p == '/items') return _json([{'id': 1, 'name': 'شاي', 'pricePiasters': 10000, 'unitType': 'PIECE', 'stock': 9}]);
      if (p == '/sales' && req.method == 'POST') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        posts.add(body);
        if (needApproval && body['approver'] == null) {
          return _json({'message': 'العميل «عميل» عدّى حد الائتمان: الحد 100.00، المستخدم 60.00. حصّل من العميل الأول أو خلي المدير يوافق.',
            'code': 'NEEDS_APPROVAL'}, 403);
        }
        return _json({'number': 1, 'totalPiasters': 10000, 'subtotalPiasters': 10000, 'discountPiasters': 0,
          'cashPiasters': body['cashPiasters'] ?? 0, 'cardPiasters': body['cardPiasters'] ?? 0,
          'walletPiasters': body['walletPiasters'] ?? 0, 'instapayPiasters': body['instapayPiasters'] ?? 0, 'changePiasters': 0}, 201);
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

  testWidgets('أربع طرق دفع في فاتورة واحدة: كل مبلغ بيوصل للسيرفر في خانته', (t) async {
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');

    // دفع: كاش ٤٠ + كارت ٢٠ + محفظة ٢٠ + إنستاباي ٢٠ = ١٠٠
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cashField')), '40');
    await t.enterText(find.byKey(const Key('cardField')), '20');
    await t.enterText(find.byKey(const Key('walletField')), '20');
    await t.enterText(find.byKey(const Key('instapayField')), '20');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();

    expect(posts.length, 1);
    expect(posts.first['cashPiasters'], 4000);
    expect(posts.first['cardPiasters'], 2000);
    expect(posts.first['walletPiasters'], 2000);
    expect(posts.first['instapayPiasters'], 2000);
  });

  testWidgets('حد الائتمان: حوار موافقة المدير بيطلع، والبيع بيعيد بنفس البيانات ومعاه الموافقة', (t) async {
    needApproval = true;
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');

    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    // السيرفر بيرفض أي فاتورة محتاجة موافقة (حد الائتمان مثلًا): الشاشة لازم تطلب المدير وتعيد بنفس البيانات
    await t.enterText(find.byKey(const Key('cashField')), '0');
    await t.enterText(find.byKey(const Key('cardField')), '100');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();

    // الحوار ظهر برسالة السيرفر
    expect(find.textContaining('حد الائتمان'), findsWidgets);
    await t.enterText(find.byKey(const Key('apUser')), 'admin');
    await t.enterText(find.byKey(const Key('apPass')), 'newpass123');
    await t.tap(find.byKey(const Key('apOk')));
    await t.pumpAndSettle();

    // محاولتين: واحدة اترفضت، وواحدة بالموافقة
    expect(posts.length, 2);
    expect(posts.last['approver'], {'username': 'admin', 'password': 'newpass123'});
    expect(posts.last['cardPiasters'], 10000);
  });
}
