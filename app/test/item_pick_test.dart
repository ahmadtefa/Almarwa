import 'dart:convert';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/item_pick.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _js(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// اختيار الصنف: بحث بالاسم في اللي محمّل، وبحث في السيرفر لو مش محمّل، وباركود كامل بيجيب الصنف.
void main() {
  Future<void> open(WidgetTester t, {required List<dynamic> items, required Api api, void Function(Map<String, dynamic>)? got}) async {
    t.view.physicalSize = const Size(1000, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: Builder(builder: (c) => TextButton(
      onPressed: () async {
        final p = await showItemPicker(c, items: items, api: api);
        if (p != null) got?.call(p);
      }, child: const Text('open'))))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  testWidgets('بحث بالاسم في الأصناف المحمّلة، والاختيار بيرجع الصنف', (t) async {
    Map<String, dynamic>? picked;
    final api = Api('http://x', client: MockClient((r) async => _js([])));
    await open(t, items: [
      {'id': 7, 'name': 'شاي العروسة', 'barcode': '901', 'pricePiasters': 2000},
      {'id': 8, 'name': 'سكر', 'barcode': '902', 'pricePiasters': 500},
    ], api: api, got: (m) => picked = m);

    await t.enterText(find.byKey(const Key('itemPickQuery')), 'شاي');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('itemPick-7')), findsOneWidget);
    expect(find.byKey(const Key('itemPick-8')), findsNothing);

    await t.tap(find.byKey(const Key('itemPick-7')));
    await t.pumpAndSettle();
    expect(picked, isNotNull);
    expect(picked!['id'], 7);
    expect(picked!['name'], 'شاي العروسة');
  });

  testWidgets('الصنف اللي مش محمّل على الشاشة بيجي من بحث السيرفر', (t) async {
    Map<String, dynamic>? picked;
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/items') {
        expect(r.url.queryParameters['q'], 'شاي');
        return _js([{'id': 9, 'name': 'شاي الفيوم', 'barcode': '777', 'pricePiasters': 2500}]);
      }
      return _js([]);
    }));
    await open(t, items: [{'id': 8, 'name': 'سكر', 'barcode': '902', 'pricePiasters': 500}], api: api, got: (m) => picked = m);

    await t.enterText(find.byKey(const Key('itemPickQuery')), 'شاي');
    await t.pumpAndSettle(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('itemPick-9')), findsOneWidget);

    await t.tap(find.byKey(const Key('itemPick-9')));
    await t.pumpAndSettle();
    expect(picked!['id'], 9);
  });

  testWidgets('كود الباركود الكامل بيجيب الصنف من مسار الباركود', (t) async {
    Map<String, dynamic>? picked;
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/items/barcode/6220000001111') {
        return _js({'id': 11, 'name': 'جبنة رومي', 'barcode': '6220000001111', 'pricePiasters': 31000});
      }
      return _js([]);
    }));
    await open(t, items: const [], api: api, got: (m) => picked = m);

    await t.enterText(find.byKey(const Key('itemPickQuery')), '6220000001111');
    await t.pumpAndSettle(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('itemPick-11')), findsOneWidget);

    await t.tap(find.byKey(const Key('itemPick-11')));
    await t.pumpAndSettle();
    expect(picked!['id'], 11);
  });

  testWidgets('مفيش نتيجة: رسالة بتقول يعمل إيه', (t) async {
    final api = Api('http://x', client: MockClient((r) async => _js([])));
    await open(t, items: [{'id': 8, 'name': 'سكر', 'barcode': '902', 'pricePiasters': 500}], api: api);

    await t.enterText(find.byKey(const Key('itemPickQuery')), 'zzz');
    await t.pumpAndSettle(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('itemPickEmpty')), findsOneWidget);
  });
}
