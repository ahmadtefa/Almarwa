import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/lan.dart';
import 'package:almarwa_lite/qr_view.dart';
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
  late Api api;
  late MockClient client;
  final pushes = <Map<String, dynamic>>[];
  setUp(() {
    pushes.clear();
    SharedPreferences.setMockInitialValues({});
    client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 99});
      if (p == '/display/live' && req.method == 'POST') {
        pushes.add(jsonDecode(req.body) as Map<String, dynamic>);
        return _json({'key': 'abc12345', 'url': '/display?k=abc12345'}, 201);
      }
      return _json([]);
    });
    api = Api('http://192.168.1.5:3100', client: client)..token = 't';
  });

  Widget app({Future<List<LanAddress>> Function()? lan}) => MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: CashierScreen(api: api, lanAddresses: lan)),
      );

  testWidgets('شاشة العرض: بتشغّل من الزرار، بتاخد رابط للمفتاح، وبتنبعت مع كل تغيير', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(pushes, isEmpty); // مش شغالة: مفيش أي إرسال

    await _scan(t, '111');
    await t.tap(find.byKey(const Key('tvBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tvEnable')));
    await t.pumpAndSettle();

    // الرابط اللي يتفتح على التلفزيون
    expect(find.byKey(const Key('tvUrl')), findsOneWidget);
    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrl'))).data, 'http://192.168.1.5:3100/display?k=abc12345');
    // أول إرسال فيه الفاتورة اللي على الشاشة
    expect(pushes.length, 1);
    expect(pushes.first['totalPiasters'], 1000);
    expect((pushes.first['items'] as List).first['name'], 'شاي');
    await t.tap(find.text('تمام'));
    await t.pumpAndSettle();

    // صنف تاني: الشاشة بتتحدث في الثانية اللي بعدها
    await _scan(t, '111');
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(pushes.length, 2);
    expect(pushes.last['totalPiasters'], 2000);
    expect((pushes.last['items'] as List).first['qty'], '2');

    // مفيش تغيير: مفيش إرسال جديد
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(pushes.length, 2);

    // نقفلها: الزرار يرجع يقول «شغالة» وبعدين «للعميل»
    await t.tap(find.byKey(const Key('tvBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tvDisable')));
    await t.pumpAndSettle();
    expect(find.text('شاشة العرض للعميل'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('الاختيار بيتحفظ: شاشة العرض ترجع شغالة لوحدها بعد إعادة التشغيل', (t) async {
    SharedPreferences.setMockInitialValues({'tvDisplayOn': true});
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(pushes, isNotEmpty);
    expect(pushes.last['totalPiasters'], 1000);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('شاشة العرض على جهاز السيرفر: الرابط بيطلع بعنوان الشبكة مش localhost، ومعه QR', (t) async {
    // السيرفر شغال على الجهاز ده: العنوان اللي التطبيق بيعرفه هو localhost
    api = Api('http://localhost:3100', client: client)..token = 't';
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(lan: () async => const [LanAddress('Wi-Fi', '192.168.1.7')]));
    await t.pumpAndSettle();
    await _scan(t, '111');
    await t.tap(find.byKey(const Key('tvBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tvEnable')));
    await t.pumpAndSettle();

    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrl'))).data, 'http://192.168.1.7:3100/display?k=abc12345');
    expect(find.byType(QrView), findsOneWidget);
    expect(t.widget<QrView>(find.byType(QrView)).data, 'http://192.168.1.7:3100/display?k=abc12345');
    // اللينك المحلي بيتعرض تحت كمرجع لجهاز السيرفر نفسه
    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrlLocal'))).data, 'http://localhost:3100/display?k=abc12345');
    await t.tap(find.text('تمام'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('من غير شبكة: الرابط بيرجع localhost بدل ما يفضل فاضي', (t) async {
    api = Api('http://localhost:3100', client: client)..token = 't';
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(lan: () async => const []));
    await t.pumpAndSettle();
    await _scan(t, '111');
    await t.tap(find.byKey(const Key('tvBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tvEnable')));
    await t.pumpAndSettle();
    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrl'))).data, 'http://localhost:3100/display?k=abc12345');
    expect(find.byKey(const Key('tvUrlLocal')), findsNothing);
    await t.tap(find.text('تمام'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });
  // أحمد طلب عنوان قصير يتكتب على التلفزيون. السيرفر بيبعت `/tv/<6 حروف>`، والشاشة بتعرضه هو
  // الأساسي، واللينك الكامل بالمفتاح بيفضل تحت كمرجع للينكات القديمة.
  testWidgets('شاشة العرض: العنوان القصير هو اللي بيتعرض، والكامل بيفضل تحت', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final shortClient = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 99});
      if (p == '/display/live' && req.method == 'POST') {
        return _json({'key': 'abc12345', 'url': '/display?k=abc12345', 'short': '/tv/7k3m9q'}, 201);
      }
      return _json([]);
    });
    api = Api('http://192.168.1.5:3100', client: shortClient)..token = 't';
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');
    await t.tap(find.byKey(const Key('tvBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tvEnable')));
    await t.pumpAndSettle();

    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrl'))).data, 'http://192.168.1.5:3100/tv/7k3m9q');
    expect(t.widget<QrView>(find.byType(QrView)).data, 'http://192.168.1.5:3100/tv/7k3m9q');
    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrlFull'))).data, 'http://192.168.1.5:3100/display?k=abc12345');
  });

  // المفتاح بيتحفظ على التلفزيون، فلازم يبقى فيه زرار يغيّره. المفتاح والكود القديم يموتوا مع بعض.
  testWidgets('شاشة العرض: «مفتاح جديد» بيجيب مفتاح وكود جديدين من السيرفر ويعرضهم', (t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var rotations = 0;
    final rotateClient = MockClient((req) async {
      final p = req.url.path;
      if (p == '/settings') return _json({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
      if (p == '/items/barcode/111') return _json({'id': 1, 'name': 'شاي', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 99});
      if (p == '/display/live' && req.method == 'POST') {
        return _json({'key': 'abc12345', 'url': '/display?k=abc12345', 'short': '/tv/7k3m9q'}, 201);
      }
      if (p == '/display/rotate' && req.method == 'POST') {
        rotations++;
        return _json({'key': 'ffeeddccbbaa99887766554433221100', 'url': '/display?k=ffeeddccbbaa99887766554433221100', 'short': '/tv/p4w8nz'}, 201);
      }
      return _json([]);
    });
    api = Api('http://192.168.1.5:3100', client: rotateClient)..token = 't';
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await _scan(t, '111');
    await t.tap(find.byKey(const Key('tvBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tvEnable')));
    await t.pumpAndSettle();
    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrl'))).data, 'http://192.168.1.5:3100/tv/7k3m9q');

    await t.tap(find.byKey(const Key('tvRotate')));
    await t.pumpAndSettle();
    expect(rotations, 1);
    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrl'))).data, 'http://192.168.1.5:3100/tv/p4w8nz');
    expect(t.widget<SelectableText>(find.byKey(const Key('tvUrlFull'))).data,
        'http://192.168.1.5:3100/display?k=ffeeddccbbaa99887766554433221100');
  });
}
