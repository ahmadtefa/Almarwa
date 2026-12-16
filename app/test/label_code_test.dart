import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/printing_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response js(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('طباعة ملصق لصنف ملوش باركود: بيطلب الكود من السيرفر ويطبعه هو', (t) async {
    t.view.physicalSize = const Size(1280, 1000); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/items' && req.method == 'GET') {
        return js([{'id': 7, 'name': 'شاي العروسة', 'pricePiasters': 4500, 'stock': 4, 'unitType': 'PIECE', 'units': [], 'barcode': null}]);
      }
      if (req.url.path == '/items/7/label-code' && req.method == 'POST') return js({'barcode': '614203', 'created': true}, 201);
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    api.applySession({'token': 't', 'role': 'OWNER', 'name': 'صاحب المحل'});
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: ItemsScreen(api: api))));
    await t.pumpAndSettle();

    await t.tap(find.byTooltip('طباعة ملصق باركود'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('labelCopies')), findsOneWidget);
    await t.tap(find.byKey(const Key('labelPrint')));
    await t.pumpAndSettle();

    // الكود جه من السيرفر، مش مولّد في التطبيق ولا بإعادة كتابة الصنف كله
    expect(calls, contains('POST /items/7/label-code'));
    expect(calls.where((c) => c == 'PUT /items/7'), isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('طول باركود الملصق: 6 أو 8 أو 13، والاختيار بيتحفظ على السيرفر', (t) async {
    t.view.physicalSize = const Size(1200, 2200); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    Object? saved;
    final client = MockClient((req) async {
      if (req.url.path == '/settings' && req.method == 'GET') return js({'shopName': 'المروه', 'shopAddress': '', 'shopPhone': '', 'labelCodeLen': '6'});
      if (req.url.path == '/settings/logo') return js({'data': null});
      if (req.url.path == '/settings' && req.method == 'PUT') { saved = jsonDecode(req.body); return js({'ok': true}); }
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    api.applySession({'token': 't', 'role': 'OWNER', 'name': 'صاحب المحل'});
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: PrintingScreen(api: api))));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('labelCodeLen')), findsOneWidget);
    expect(find.text('6 أرقام'), findsOneWidget);
    expect(find.text('8 أرقام'), findsOneWidget);
    expect(find.text('13 رقم'), findsOneWidget);
    await t.tap(find.text('8 أرقام'));
    await t.pumpAndSettle();
    expect(saved, {'labelCodeLen': '8'});
    expect(t.takeException(), isNull);
  });
}
