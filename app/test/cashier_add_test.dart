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

const longName = 'شاي العروسة بالتوت البري والليمون بالحجم الكبير جدا جدا';

Future<void> _scan(WidgetTester t, String code) async {
  await t.enterText(find.byKey(const Key('scan')), code);
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pumpAndSettle();
}

String? _total(WidgetTester t) => t.widget<Text>(find.byKey(const Key('total'))).data;

void main() {
  late Api api;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/quick') return _json([
        {'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 99},
        {'id': 2, 'name': 'سكر', 'pricePiasters': 500, 'unitType': 'PIECE', 'stock': 40},
      ]);
      if (p == '/auth/badge-check') {
        final code = req.url.queryParameters['code'] ?? '';
        return _json(code == '99990000' ? {'isBadge': true, 'name': 'محمود الكاشير', 'active': true} : {'isBadge': false});
      }
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 99});
      if (p == '/items/barcode/333') return _json({'id': 3, 'name': longName, 'pricePiasters': 2500, 'unitType': 'PIECE', 'stock': 7});
      if (p.startsWith('/items/barcode/')) return _json({'message': 'x'}, 404);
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

  Future<void> open(WidgetTester t, {Size size = const Size(1280, 800)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
  }

  testWidgets('the item box lives in a bar that stays under the table, and Enter adds then clears it', (t) async {
    await open(t);
    expect(find.byKey(const Key('addBar')), findsOneWidget);
    // the box is inside the sticky bar, not up in the header
    expect(find.descendant(of: find.byKey(const Key('addBar')), matching: find.byKey(const Key('scan'))), findsOneWidget);
    // twenty lines later the bar is still on screen, in the same place
    final before = t.getRect(find.byKey(const Key('addBar')));
    for (var i = 0; i < 6; i++) { await _scan(t, '111'); }
    // نفس المكان: قاع الشريط ما اتحركش، والجدول هو اللي اتحرك فوقه
    expect(t.getRect(find.byKey(const Key('addBar'))).bottom, before.bottom);
    expect(_total(t), '60.00');
    // the button adds whatever is typed, and the box is ready for the next one
    await t.enterText(find.byKey(const Key('scan')), '111');
    await t.tap(find.byKey(const Key('addItemBtn')));
    await t.pumpAndSettle();
    expect(_total(t), '70.00');
    expect(t.widget<TextField>(find.byKey(const Key('scan'))).controller!.text, '');
    expect(t.widget<TextField>(find.byKey(const Key('scan'))).focusNode!.hasFocus, isTrue);
  });

  testWidgets('the quick strip shows what sells most, and Ctrl+1..9 add it', (t) async {
    await open(t);
    expect(find.byKey(const Key('quickBar')), findsOneWidget);
    expect(find.byKey(const Key('quick0')), findsOneWidget);
    expect(find.byKey(const Key('quick1')), findsOneWidget);
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.digit1);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(_total(t), '10.00');
    // tapping works the same
    await t.tap(find.byKey(const Key('quick1')));
    await t.pumpAndSettle();
    expect(_total(t), '15.00');
  });

  testWidgets('Ctrl+= and Ctrl+- change the current line, Ctrl+Del removes it', (t) async {
    await open(t);
    await _scan(t, '111');
    await _scan(t, '333');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.equal);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(_total(t), '60.00'); // 10 + 2 x 25: the current line is the one just added
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.minus);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(_total(t), '35.00');
    // tapping the first line makes it the current one
    await t.tap(find.byKey(const Key('line0')));
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.delete);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(_total(t), '25.00');
    // الشاي اتشال، والصنف الطويل فضل في الجدول
    expect(find.descendant(of: find.byKey(const Key('line0')), matching: find.textContaining('شاي العروسة')), findsOneWidget);
  });

  testWidgets('a long item name wraps to two lines and keeps the whole name in a tooltip', (t) async {
    await open(t);
    await _scan(t, '333');
    final name = t.widget<Text>(find.text(longName));
    expect(name.maxLines, 2);
    expect(name.overflow, TextOverflow.ellipsis);
    final tip = t.widget<Tooltip>(find.ancestor(of: find.text(longName), matching: find.byType(Tooltip)).first);
    expect(tip.message, longName);
  });

  testWidgets('rows alternate colour and the current row is marked with a border', (t) async {
    await open(t);
    await _scan(t, '111');
    await _scan(t, '333');
    Color? bg(String k) {
      final c = t.widget<Container>(find.descendant(of: find.byKey(Key(k)), matching: find.byType(Container)).first);
      return (c.decoration as BoxDecoration?)?.color;
    }
    BoxBorder? border(String k) {
      final c = t.widget<Container>(find.descendant(of: find.byKey(Key(k)), matching: find.byType(Container)).first);
      return (c.decoration as BoxDecoration?)?.border;
    }
    expect(bg('line0'), isNotNull);
    expect(bg('line1'), isNotNull);
    expect(bg('line0'), isNot(bg('line1'))); // two different tones, not the same row twice
    expect(border('line1'), isNotNull); // the one just added is the current one
    expect(border('line0'), isNull);
  });

  testWidgets('a staff card on the reader is not treated as an item', (t) async {
    await open(t);
    await _scan(t, '99990000');
    expect(find.textContaining('كارت دخول'), findsOneWidget);
    expect(find.textContaining('محمود الكاشير'), findsOneWidget);
    expect(_total(t), '0.00'); // مفيش صنف اتضاف
    expect(find.byKey(const Key('scanOk')), findsNothing);
  });

  testWidgets('every scan confirms itself with the item and the amount in the add bar', (t) async {
    await open(t);
    await _scan(t, '111');
    expect(find.byKey(const Key('scanOk')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('scanOk'))).data, contains('شاي'));
    expect(t.widget<Text>(find.byKey(const Key('scanOk'))).data, contains('10.00'));
    expect(find.byKey(const Key('addHint')), findsNothing); // السطر حل محل التلميح
  });

  testWidgets('on a phone the bar is still there and the buttons are icon-sized, nothing overflows', (t) async {
    await open(t, size: const Size(360, 740));
    expect(find.byKey(const Key('addBar')), findsOneWidget);
    expect(find.byKey(const Key('addItemBtn')), findsOneWidget);
    await _scan(t, '111');
    expect(_total(t), '10.00');
    expect(t.takeException(), isNull);
  });
}
