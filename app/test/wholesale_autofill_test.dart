import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// سعر الجملة في شاشة الصنف: بيتحسب لوحده من التكلفة × نسبة الجملة، وبيتحدّث مع كل تغيير،
/// وبيقف بس لما المستخدم يكتب في الخانة بإيده.
///
/// العيب اللي الملف ده بيقفله: التعبئة البرمجية كانت بتتقرا كأنها كتابة من المستخدم (الخانة بقت
/// مليانة)، فالسعر كان بيتجمد على أول رقم في التكلفة — تكلفة 500 (بتتكتب 5 ثم 0 ثم 0) كانت
/// بتسيب 5.75، وهو 5 × 1.15، ويتخزن كده ويتباع بيه بالجملة.
http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Api _itemsApi({void Function(Map<String, dynamic> body)? onPost}) => Api('http://x', client: MockClient((r) async {
      if (r.method == 'POST') { onPost?.call(jsonDecode(r.body) as Map<String, dynamic>); return _j({'id': 9}); }
      if (r.url.path == '/settings') return _j({'marginSalePct': '25', 'marginWholesalePct': '15', 'marginInstMonthlyPct': '5', 'instDefaultMonths': '6'});
      if (r.url.path == '/categories') return _j([]);
      return _j([]);
    }))
  ..token = 't'
  ..role = 'OWNER'
  ..perms = const ['items_edit', 'cost'];

Finder _field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);
String _text(WidgetTester t, Finder f) => t.widget<TextField>(f).controller!.text;

Future<void> _openNewItem(WidgetTester t, Api api) async {
  t.view.physicalSize = const Size(1280, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: const Locale('ar'),
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('ar')],
    home: Scaffold(body: ItemsScreen(api: api)),
  ));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('addItem')));
  await t.pumpAndSettle();
  await t.enterText(_field('الاسم'), 'شاشة');
}

void main() {
  final ws = find.byKey(const Key('wholesaleField'));

  testWidgets('التكلفة رقم رقم: الخانة بتوصل للرقم الصح (500 → 575.00) مش بتتجمد على أول رقم', (t) async {
    SharedPreferences.setMockInitialValues({});
    await _openNewItem(t, _itemsApi());
    final cost = _field('سعر التكلفة');
    await t.enterText(cost, '5');
    await t.pumpAndSettle();
    expect(_text(t, ws), '5.75'); // 5 × 1.15
    await t.enterText(cost, '50');
    await t.pumpAndSettle();
    expect(_text(t, ws), '57.50'); // كانت بتتجمد على 5.75
    await t.enterText(cost, '500');
    await t.pumpAndSettle();
    expect(_text(t, ws), '575.00');
    expect(_text(t, _field('سعر البيع')), '625.00');
    expect(t.widget<Text>(find.byKey(const Key('autoWholesalePrice'))).data, contains('575.00'));
  });

  testWidgets('الحفظ بيسجّل 57500 قرش لسعر الجملة و62500 لسعر البيع', (t) async {
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? sent;
    await _openNewItem(t, _itemsApi(onPost: (b) => sent = b));
    final cost = _field('سعر التكلفة');
    for (final v in ['5', '50', '500']) {
      await t.enterText(cost, v);
      await t.pumpAndSettle();
    }
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(sent, isNotNull);
    expect(sent!['wholesalePricePiasters'], 57500);
    expect(sent!['pricePiasters'], 62500);
  });

  testWidgets('تغيير نسبة الجملة بعد التكلفة بيحدّث الخانة', (t) async {
    SharedPreferences.setMockInitialValues({});
    await _openNewItem(t, _itemsApi());
    await t.enterText(_field('سعر التكلفة'), '100');
    await t.pumpAndSettle();
    expect(_text(t, ws), '115.00');
    await t.enterText(find.byKey(const Key('marginWholesale')), '20');
    await t.pumpAndSettle();
    expect(_text(t, ws), '120.00');
  });

  testWidgets('كتابة المستخدم بإيده في الخانة بتوقف الحساب التلقائي', (t) async {
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? sent;
    await _openNewItem(t, _itemsApi(onPost: (b) => sent = b));
    await t.enterText(_field('سعر التكلفة'), '100');
    await t.pumpAndSettle();
    expect(_text(t, ws), '115.00');
    await t.enterText(ws, '90'); // المستخدم كتب سعره
    await t.pumpAndSettle();
    await t.enterText(_field('سعر التكلفة'), '200'); // تغيير التكلفة بعدها
    await t.pumpAndSettle();
    expect(_text(t, ws), '90'); // ما اتغيّرش
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(sent!['wholesalePricePiasters'], 9000);
  });

  testWidgets('المستخدم مسح الخانة: تفضل فاضية حتى بعد تغيير التكلفة، وتتحفظ صفر', (t) async {
    SharedPreferences.setMockInitialValues({});
    Map<String, dynamic>? sent;
    await _openNewItem(t, _itemsApi(onPost: (b) => sent = b));
    await t.enterText(_field('سعر التكلفة'), '100');
    await t.pumpAndSettle();
    await t.enterText(ws, ''); // مسحها بقرار منه
    await t.pumpAndSettle();
    await t.enterText(_field('سعر التكلفة'), '150');
    await t.pumpAndSettle();
    expect(_text(t, ws), '');
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(sent!['wholesalePricePiasters'], 0);
  });

  testWidgets('أداة الإصلاح: بتعرض القايمة قبل/بعد، والافتراضي «اكتب السعر الصح»', (t) async {
    SharedPreferences.setMockInitialValues({});
    final calls = <Map<String, dynamic>>[];
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/items/wholesale-auto') {
        calls.add(jsonDecode(r.body) as Map<String, dynamic>);
        if (calls.length == 1) {
          return _j({'applied': false, 'count': 2, 'items': [
            {'id': 1, 'name': 'جزمه', 'costPiasters': 50000, 'wholesalePiasters': 575, 'suggestedPiasters': 57500, 'from': 'partial'},
            {'id': 2, 'name': 'شنطة', 'costPiasters': 10000, 'wholesalePiasters': 11500, 'suggestedPiasters': 11500, 'from': 'full'},
          ]});
        }
        return _j({'applied': true, 'action': 'fix', 'count': 2, 'changed': 2, 'items': []});
      }
      if (r.url.path == '/settings') return _j({'shopName': 'المحل', 'receiptFooter': '', 'shopAddress': '', 'shopPhone': '',
        'maxDiscountMode': 'NONE', 'maxDiscountPct': '10', 'maxDiscountAmountPiasters': '0', 'vatRegistered': '0', 'vatPct': '0',
        'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1',
        'marginSalePct': '25', 'marginWholesalePct': '15', 'marginInstMonthlyPct': '5', 'instDefaultMonths': '6'});
      if (r.url.path == '/license') return _j({'mode': 'trial', 'daysLeft': 10});
      if (r.url.path == '/settings/logo') return _j({'data': null});
      if (r.url.path == '/backup/status') return _j({'running': false});
      return _j([]);
    }))
      ..token = 't'
      ..role = 'OWNER'
      ..perms = const ['items_edit', 'cost'];
    t.view.physicalSize = const Size(1366, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('ar')],
      home: Scaffold(body: SettingsScreen(api: api)),
    ));
    await t.pumpAndSettle();
    final btn = find.byKey(const Key('reviewAutoWholesale'));
    await t.scrollUntilVisible(btn, 250, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await t.tap(btn);
    await t.pumpAndSettle();
    // القايمة بالقديم والصح
    expect(find.text('جزمه'), findsOneWidget);
    expect(find.text('5.75'), findsOneWidget); // المتخزن الغلط
    expect(find.text('575.00'), findsWidgets); // الصح
    await t.tap(find.byKey(const Key('fixAutoWholesale')));
    await t.pumpAndSettle();
    expect(calls.length, 2);
    expect(calls.first['apply'], isNull); // الأول مراجعة بس
    expect(calls.last['apply'], 'fix');
    expect(t.takeException(), isNull);
  });
}
