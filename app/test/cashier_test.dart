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
  await t.testTextInput.receiveAction(TextInputAction.done); // what a USB scanner's Enter does
  await t.pumpAndSettle();
}

bool _scanHasFocus(WidgetTester t) {
  final f = t.widget<TextField>(find.byKey(const Key('scan'))).focusNode!;
  return f.hasFocus;
}

void main() {
  late Api api;
  var priceChanged = false;
  var salePosts = 0;
  Map<String, dynamic>? lastSale;
  setUp(() {
    priceChanged = false; salePosts = 0; lastSale = null;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 9});
      if (p == '/items/barcode/222') return _json({'id': 2, 'name': 'جبنة', 'pricePiasters': 20000, 'unitType': 'WEIGHT', 'stock': 5000});
      if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
      if (p == '/sales' && req.method == 'POST') {
        salePosts++;
        if (priceChanged) return _json({'message': 'سعر «شاي» اتغير من 10 لـ 12. الأسعار اتحدّثت في الفاتورة. راجع الإجمالي واضغط دفع تاني.', 'code': 'PRICE_CHANGED'}, 409);
        lastSale = jsonDecode(req.body) as Map<String, dynamic>;
        return _json({'number': 1, 'totalPiasters': 1000, 'subtotalPiasters': 1000, 'discountPiasters': 0, 'cashPiasters': 1000, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
      if (p == '/items' && priceChanged) return _json([{'id': 1, 'name': 'شاي', 'pricePiasters': 1200, 'unitType': 'PIECE', 'stock': 9}]);
      if (p == '/items') return _json([{'id': 3, 'name': 'سكر', 'pricePiasters': 500, 'unitType': 'PIECE', 'stock': 4}]);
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

  testWidgets('barcode box is focused on open; scan adds item, second scan makes qty 2, focus stays', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(_scanHasFocus(t), isTrue);
    await _scan(t, '111');
    expect(find.text('شاي'), findsOneWidget);
    expect(find.byKey(const Key('total')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '10.00');
    await _scan(t, '111');
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '20.00');
    expect(find.text('شاي'), findsOneWidget); // merged into one line
    expect(_scanHasFocus(t), isTrue);
  });

  testWidgets('weight item asks for kg, then adds; focus returns to the barcode box', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '222');
    expect(find.byKey(const Key('wKg')), findsOneWidget);
    await t.enterText(find.byKey(const Key('wG')), '250'); // kilos left empty = 0
    await t.tap(find.text('تم'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '50.00'); // 0.25 kg x 200.00
    expect(_scanHasFocus(t), isTrue);
  });

  testWidgets('weight dialog: kilos + grams, empty box is zero, bad input explained', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '222');
    await t.tap(find.byKey(const Key('wOk'))); // both empty
    await t.pump();
    expect(find.textContaining('الوزن صفر'), findsOneWidget);
    await t.enterText(find.byKey(const Key('wG')), '1500');
    await t.tap(find.byKey(const Key('wOk')));
    await t.pump();
    expect(find.textContaining('من 0 لـ 999'), findsOneWidget);
    await t.enterText(find.byKey(const Key('wKg')), '1');
    await t.enterText(find.byKey(const Key('wG')), '');
    await t.tap(find.byKey(const Key('wOk')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '200.00'); // 1 kg x 200.00
    await _scan(t, '222');
    await t.enterText(find.byKey(const Key('wKg')), '1');
    await t.enterText(find.byKey(const Key('wG')), '250');
    await t.tap(find.byKey(const Key('wOk')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '450.00'); // + 1.250 kg x 200.00 merged
  });

  testWidgets('unknown barcode shows an Arabic fix-it message, adds nothing, focus stays', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '99999999');
    expect(find.textContaining('مش مسجل'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '0.00');
    expect(_scanHasFocus(t), isTrue);
  });

  testWidgets('manual search by name still works', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, 'سكر');
    expect(find.text('سكر'), findsOneWidget);
    await t.tap(find.text('سكر'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '5.00');
    expect(_scanHasFocus(t), isTrue);
  });

  testWidgets('scanner keystrokes still reach the barcode box after a button took focus', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset); await t.pumpWidget(app());
    await t.pumpAndSettle();
    await t.tap(find.text('مرتجع بالرقم')); // opens the returns screen
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('backToSale')));
    await t.pumpAndSettle();
    expect(_scanHasFocus(t), isTrue); // focus came back after the dialog
    // drift focus away from the box on purpose
    FocusManager.instance.primaryFocus?.unfocus();
    await t.pump();
    expect(_scanHasFocus(t), isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.digit1, character: '1');
    await t.pump();
    // first scanner key is captured and focus jumps back to the box (the OS delivers the rest as text)
    expect(t.widget<TextField>(find.byKey(const Key('scan'))).controller!.text, '1');
    expect(_scanHasFocus(t), isTrue);
    await _scan(t, '111');
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '10.00');
  });

  testWidgets('price changed after scan: payment is refused, cart shows the new price, then pays at the new price', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '10.00');
    priceChanged = true;
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(find.textContaining('اتغير'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '12.00'); // refreshed from the server
    expect(salePosts, 1);
  });

  testWidgets('every sale request carries the shown prices and an idempotency key', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    expect(lastSale!['clientKey'], isA<String>());
    expect((lastSale!['lines'] as List).first['unitPricePiasters'], 1000);
  });

  testWidgets('held sale survives closing the app; price at resume is the current price', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111'); await _scan(t, '111');
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '20.00');
    await t.sendKeyEvent(LogicalKeyboardKey.f6); // hold
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '0.00');
    await t.pumpWidget(const SizedBox()); // app closed
    await t.pumpAndSettle();
    priceChanged = true; // price is now 12.00 on the server
    await t.pumpWidget(app()); // app opened again
    await t.pumpAndSettle();
    expect(find.text('استدعاء معلّقة (1)'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.f7); // resume
    await t.pumpAndSettle();
    expect(find.text('شاي'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('total'))).data, '24.00'); // 2 x 12.00
    expect(find.text('استدعاء معلّقة (0)'), findsOneWidget);
  });
}
