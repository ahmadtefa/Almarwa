import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// أعمدة قائمة الأصناف: سعر التكلفة وسعر البيع وسعر الجملة، والتكلفة بتخضع لحارس الصلاحية.
http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final item = {'id': 7, 'name': 'شاي ليبتون', 'pricePiasters': 1500, 'costPiasters': 1000, 'wholesalePricePiasters': 1350,
    'stock': 5, 'unitType': 'PIECE', 'units': [], 'barcode': '622'};

  Future<void> open(WidgetTester t, List<String> perms, {String role = 'OWNER'}) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/categories') return _j([]);
      if (r.url.path == '/items') return _j([item]);
      return _j([]);
    }))..token = 't'..role = role..perms = perms;
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('ar')], home: Scaffold(body: ItemsScreen(api: api))));
    await t.pumpAndSettle();
  }

  testWidgets('الأعمدة التلاتة ظاهرة لمين عنده صلاحية التكلفة، والأرقام بتنسيق الشاشة', (t) async {
    await open(t, const ['items_edit', 'cost', 'stock_manage']);
    expect(find.text('سعر التكلفة'), findsOneWidget);
    expect(find.text('سعر البيع'), findsOneWidget);
    expect(find.text('سعر الجملة'), findsOneWidget);
    // 10.00 تكلفة · 15.00 بيع · 13.50 جملة
    expect(find.text('10.00'), findsOneWidget);
    expect(find.text('15.00'), findsWidgets);
    expect(find.text('13.50'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('من غير صلاحية التكلفة: عمود التكلفة مش موجود، والباقي زي ما هو', (t) async {
    await open(t, const ['items_edit', 'stock_manage'], role: 'MANAGER');
    expect(find.text('سعر التكلفة'), findsNothing);
    expect(find.text('سعر البيع'), findsOneWidget);
    expect(find.text('سعر الجملة'), findsOneWidget);
    expect(find.text('10.00'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('الضغط على الصنف بيفتح التعديل بنفس بياناته، ومن غير صلاحية التعديل مش بيفتح', (t) async {
    await open(t, const ['items_edit', 'cost', 'stock_manage']);
    await t.tap(find.text('شاي ليبتون'));
    await t.pumpAndSettle();
    expect(find.text('تعديل صنف'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const Key('wholesaleField'))).controller!.text, '13.50');
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('من غير صلاحية التعديل: الضغط على الصنف مش بيفتح حوار تعديل', (t) async {
    await open(t, const ['sell'], role: 'MANAGER');
    await t.tap(find.text('شاي ليبتون'));
    await t.pumpAndSettle();
    expect(find.text('تعديل صنف'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
