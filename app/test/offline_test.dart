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

void main() {
  var online = false;
  final keys = <String>[];
  late Api api;
  setUp(() {
    online = false; keys.clear();
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 9});
      if (p == '/items/barcode/222') return _json({'id': 2, 'name': 'سكر', 'pricePiasters': 500, 'unitType': 'PIECE', 'stock': 9});
      if (p == '/sales' && req.method == 'POST') {
        keys.add('${jsonDecode(req.body)['clientKey']}');
        if (!online) throw http.ClientException('no connection'); // السيرفر مش واصل
        return _json({'number': 7, 'totalPiasters': 1000, 'subtotalPiasters': 1000, 'discountPiasters': 0, 'cashPiasters': 1000, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
      return _json([]);
    });
    api = Api('http://192.168.1.5:3100', client: client)..token = 't';
  });

  Widget app() => MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: CashierScreen(api: api)),
      );

  testWidgets('لو السيرفر قطع: الفاتورة بتفضل، التعديل بيتقفل، وإعادة المحاولة بنفس المفتاح بتكمل البيع', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    // اسم السيرفر ظاهر في الهيدر
    expect(find.byKey(const Key('serverLabel')), findsOneWidget);
    expect(find.text('السيرفر: 192.168.1.5:3100'), findsOneWidget);
    await _scan(t, '111');
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    // الفاتورة ما ضاعتش: الشريط ظاهر والصنف لسه في الفاتورة
    expect(find.byKey(const Key('offlineBar')), findsOneWidget);
    expect(find.text('السيرفر مش متصل. الفاتورة محفوظة على الجهاز، هنكمل أول ما يرجع'), findsOneWidget);
    expect(find.text('شاي'), findsOneWidget);
    // اتخزنت على الجهاز
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pendingSale'), isNotNull);
    // التعديل متقفل
    await _scan(t, '222');
    expect(find.text('سكر'), findsNothing);
    // السيرفر رجع: «حاول دلوقتي» بيبعت نفس المفتاح، فالفاتورة ما تتكررش
    online = true;
    await t.tap(find.byKey(const Key('retryNow')));
    await t.pumpAndSettle();
    expect(keys.length, 2);
    expect(keys[0], keys[1]);
    expect(find.text('فاتورة رقم 00000007'), findsOneWidget);
    await t.tap(find.text('تمام'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('offlineBar')), findsNothing);
    expect(find.text('الفاتورة فاضية'), findsOneWidget);
    expect(prefs.getString('pendingSale'), isNull);
  });

  testWidgets('فاتورة مستنية من قبل ما البرنامج يتقفل بترجع لوحدها وتكمل المحاولة', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    // الأول: فاتورة اتعلقت
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('offlineBar')), findsOneWidget);
    // «قفلنا وفتحنا تاني»: شاشة جديدة، نفس الجهاز
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(find.byKey(const Key('offlineBar')), findsOneWidget);
    expect(find.text('شاي'), findsOneWidget);
    online = true;
    await t.tap(find.byKey(const Key('retryNow')));
    await t.pumpAndSettle();
    expect(find.text('فاتورة رقم 00000007'), findsOneWidget);
    expect(keys.toSet().length, 1); // كل المحاولات بنفس المفتاح
  });
}
