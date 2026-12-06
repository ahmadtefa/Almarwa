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

Future<void> _pay(WidgetTester t) async {
  await t.tap(find.byKey(const Key('payBtn')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('confirmPay')));
  await t.pumpAndSettle();
}

void main() {
  var online = false;
  var refuse = false;
  var numbers = 0;
  final keys = <String>[];
  late Api api;
  setUp(() {
    online = false; refuse = false; numbers = 0; keys.clear();
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 99});
      if (p == '/items/barcode/222') return _json({'id': 2, 'name': 'سكر', 'pricePiasters': 500, 'unitType': 'PIECE', 'stock': 99});
      if (p == '/sales' && req.method == 'POST') {
        keys.add('${jsonDecode(req.body)['clientKey']}');
        if (!online) throw http.ClientException('no connection'); // السيرفر مش واصل
        if (refuse) return _json({'message': 'سعر «شاي» اتغير. راجع الإجمالي.', 'code': 'PRICE_CHANGED'}, 409);
        numbers++;
        return _json({'number': numbers, 'totalPiasters': 1000, 'subtotalPiasters': 1000, 'discountPiasters': 0, 'cashPiasters': 1000, 'cardPiasters': 0, 'changePiasters': 0}, 201);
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

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
  }

  testWidgets('السيرفر قطع: الفاتورة تدخل الطابور، البيع يكمل، وإعادة المحاولة بنفس المفتاح بتسجلها', (t) async {
    await open(t);
    expect(find.text('السيرفر: 192.168.1.5:3100'), findsOneWidget);
    await _scan(t, '111');
    await _pay(t);
    // الفاتورة اتحفظت في الطابور وخرجت من الشاشة
    expect(find.byKey(const Key('offlineBar')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('pendingCount'))).data, 'فيه فاتورة واحدة مستنية الترحيل');
    // أول مرة: لسه مفيش مزامنة خالص
    expect(t.widget<Text>(find.byKey(const Key('lastSync'))).data, 'غير متصل · لسه مفيش مزامنة');
    expect(find.text('الفاتورة فاضية'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pendingSales'), isNotNull);
    // البيع شغال عادي: صنف تاني بيتضاف والفاتورة الجديدة بتتدفع
    await _scan(t, '222');
    expect(find.text('سكر'), findsOneWidget);
    // السيرفر رجع: «حاول دلوقتي» بيبعت نفس المفتاح، فالفاتورة ما تتكررش
    online = true;
    await t.tap(find.byKey(const Key('retryNow')));
    await t.pumpAndSettle();
    expect(keys.length, 2); // محاولة وقت الدفع (فشلت) ومحاولة تانية لما رجع
    expect(keys.first, keys[1]);
    expect(numbers, 1); // اتسجلت مرة واحدة بس
    expect(find.byKey(const Key('offlineBar')), findsNothing);
    expect(prefs.getString('pendingSales'), '[]');
  });

  testWidgets('طابور مش فاتورة واحدة: فاتورتين مستنيين بترجعوا بعد إعادة التشغيل وتتسجلوا بالترتيب', (t) async {
    await open(t);
    await _scan(t, '111');
    await _pay(t);
    await _scan(t, '222');
    await _pay(t);
    expect(t.widget<Text>(find.byKey(const Key('pendingCount'))).data, 'فيه فاتورتين مستنية الترحيل');
    final keysBefore = [...keys];
    expect(keysBefore.toSet().length, 2); // كل فاتورة بمفتاحها
    // «قفلنا وفتحنا تاني»
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('pendingCount'))).data, 'فيه فاتورتين مستنية الترحيل');
    online = true;
    await t.tap(find.byKey(const Key('retryNow')));
    await t.pumpAndSettle();
    // الاتنين اتسجلوا، بالترتيب، بنفس مفاتيحهم
    expect(keys.sublist(2), keysBefore);
    expect(find.byKey(const Key('offlineBar')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('شاشة المستني بتعرض كل فاتورة بإجماليها وحالتها', (t) async {
    await open(t);
    await _scan(t, '111');
    await _pay(t);
    await _scan(t, '222');
    await _pay(t);
    await t.tap(find.byKey(const Key('openPending')));
    await t.pumpAndSettle();
    expect(find.text('فواتير مستنية الترحيل (2)'), findsOneWidget);
    expect(find.byKey(const Key('pending0')), findsOneWidget);
    expect(find.byKey(const Key('pending1')), findsOneWidget);
    expect(find.text('الإجمالي المستني: 15.00'), findsOneWidget);
    expect(find.text('مستنية السيرفر'), findsNWidgets(2));
    // حاول الكل: الاتنين بيتسجلوا والشاشة بتفضى
    online = true;
    await t.tap(find.byKey(const Key('retryAll')));
    await t.pumpAndSettle();
    expect(find.text('مفيش فواتير مستنية. كله متسجل.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('فاتورة السيرفر رفضها بتتعلّم «محتاجة مراجعة» ومش بتتعاد لوحدها', (t) async {
    await open(t);
    await _scan(t, '111');
    await _pay(t);
    online = true;
    refuse = true;
    await t.tap(find.byKey(const Key('retryNow')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('openPending')));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('pending0')), matching: find.textContaining('محتاجة مراجعة: ')), findsOneWidget);
    // المحاولة الدورية مش بتبعت المرفوضة تاني
    final before = keys.length;
    refuse = false;
    await t.pump(const Duration(seconds: 16));
    await t.pumpAndSettle();
    expect(keys.length, before);
    expect(find.byKey(const Key('pending0')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
