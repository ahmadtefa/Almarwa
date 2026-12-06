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

String? _total(WidgetTester t) => t.widget<Text>(find.byKey(const Key('total'))).data;

void main() {
  late Api api;
  var salePosts = 0;
  setUp(() {
    salePosts = 0;
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 99});
      if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
      if (p == '/sales' && req.method == 'POST') {
        salePosts++;
        return _json({'number': salePosts, 'totalPiasters': 2000, 'subtotalPiasters': 2000, 'discountPiasters': 0, 'cashPiasters': 2000, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
      if (p == '/items') return _json([]);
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

  Future<void> payActive(WidgetTester t) async {
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    await t.tap(find.text('تمام')); // the sale is done, the dialog closes
    await t.pumpAndSettle();
  }

  testWidgets('F9 opens a second bill and keeps the first one whole', (t) async {
    await open(t);
    await _scan(t, '111');
    expect(_total(t), '10.00');
    expect(find.byKey(const Key('tab1')), findsNothing);

    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tab1')), findsOneWidget);
    expect(_total(t), '0.00'); // the new bill is the one in hand

    await _scan(t, '111');
    await _scan(t, '111');
    expect(_total(t), '20.00');

    // back to the first bill: still one tea, not three
    await t.tap(find.byKey(const Key('tab0')));
    await t.pumpAndSettle();
    expect(_total(t), '10.00');
    expect(find.text('شاي'), findsOneWidget);

    // and the second is where it was left
    await t.tap(find.byKey(const Key('tab1')));
    await t.pumpAndSettle();
    expect(_total(t), '20.00');
  });

  testWidgets('a third bill is refused with a plain reason, the two stay', (t) async {
    await open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    expect(find.textContaining('فاتورتين'), findsOneWidget);
    expect(find.byKey(const Key('tab1')), findsOneWidget);
    expect(find.byKey(const Key('tab2')), findsNothing);
  });

  testWidgets('paying one bill closes only its tab', (t) async {
    await open(t);
    await _scan(t, '111');
    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    await _scan(t, '111');
    await _scan(t, '111');
    expect(_total(t), '20.00');

    await payActive(t);
    expect(salePosts, 1);
    expect(find.byKey(const Key('tab1')), findsNothing);
    expect(find.byKey(const Key('tab0')), findsOneWidget);
    expect(_total(t), '10.00'); // the bill that was waiting behind it
  });

  testWidgets('F6 holds the bill in hand and leaves the other open', (t) async {
    await open(t);
    await _scan(t, '111');
    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    await _scan(t, '111');
    await _scan(t, '111');
    await t.sendKeyEvent(LogicalKeyboardKey.f6);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tab1')), findsNothing);
    expect(_total(t), '10.00');
    expect(find.text('استدعاء معلّقة (1)'), findsOneWidget);
    // the held one comes back through F7, and it is a bill of its own
    await t.sendKeyEvent(LogicalKeyboardKey.f7);
    await t.pumpAndSettle();
    expect(_total(t), '20.00');
  });

  testWidgets('closing a filled bill asks first; an empty one goes quietly', (t) async {
    await open(t);
    await _scan(t, '111');
    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    // empty second bill: close without a question
    await t.sendKeyEvent(LogicalKeyboardKey.f1);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('closeTabConfirm')), findsNothing);
    expect(find.byKey(const Key('tab1')), findsNothing);
    expect(_total(t), '10.00');

    // the only bill, with an item: F1 asks before wiping it
    await t.sendKeyEvent(LogicalKeyboardKey.f1);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('newInvoiceConfirm')), findsOneWidget);
    await t.tap(find.byKey(const Key('newInvoiceConfirm')));
    await t.pumpAndSettle();
    expect(_total(t), '0.00');
  });
}
