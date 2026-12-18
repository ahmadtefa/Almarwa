import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/stock.dart';

/// جرد الصنف من شاشة المخزون بقى محضر: مسودة بتتجمع، والمخزون ما بيتغيرش غير بعد الترحيل.
void main() {
  http.Response js(Object o, [int code = 200]) =>
      http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});

  testWidgets('جرد ٧ لصنف رصيده ١٠: مسودة بدون تغيير، وبعد الترحيل الرصيد ٧', (t) async {
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    var stock = 10;
    var counted = 10;
    var posted = false;
    final calls = <String>[];
    final client = MockClient((req) async {
      final p = req.url.path;
      final m = req.method;
      if (p == '/items' && m == 'GET') return js([{'id': 1, 'name': 'شاي', 'stock': stock, 'unitType': 'PIECE', 'pricePiasters': 1000}]);
      if (p == '/stocktakes' && m == 'GET') return js([{'id': 1, 'number': 1, 'status': posted ? 'POSTED' : 'DRAFT', 'at': '2026-12-18T09:00:00.000Z', 'lines': 1, 'plus': 0, 'minus': 3, 'by': 'أحمد'}]);
      if (p == '/stocktakes' && m == 'POST') { calls.add('newDraft'); return js({'id': 1, 'number': 1, 'status': 'DRAFT'}, 201); }
      if (p == '/stocktakes/1/lines' && m == 'POST') {
        final b = jsonDecode(req.body) as Map;
        counted = (b['countedQty'] as num).toInt();
        calls.add('line:$counted');
        return js({'ok': true});
      }
      if (p == '/stocktakes/1' && m == 'GET') {
        return js({'id': 1, 'number': 1, 'status': posted ? 'POSTED' : 'DRAFT', 'at': '2026-12-18T09:00:00.000Z', 'by': 'أحمد',
          'postedBy': posted ? 'أحمد' : null,
          'lines': [{'itemId': 1, 'name': 'شاي', 'unitType': 'PIECE', 'bookQty': 10, 'countedQty': counted, 'diff': counted - 10, 'currentQty': stock, 'valuePiasters': (counted - 10) * 700}],
          'summary': {'lines': 1, 'plus': 0, 'minus': 3, 'valuePiasters': -2100}});
      }
      if (p == '/stocktakes/1/post' && m == 'POST') {
        calls.add('post');
        stock = counted; // السيرفر بيظبط بالفرق
        posted = true;
        return js({'number': 1, 'posted': 1, 'moved': []});
      }
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: StockScreen(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('count-1')));
    await t.pumpAndSettle();
    // المحضر فتح على الصنف
    expect(find.byKey(const Key('stPost')), findsOneWidget);
    expect(stock, 10); // لسه مسودة: المخزون ما اتغيرش
    await t.tap(find.byKey(const Key('stCounted-1')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, '7');
    await t.tap(find.text('تم'));
    await t.pumpAndSettle();
    expect(calls, contains('line:7'));
    expect(stock, 10); // لسه مسودة
    await t.tap(find.byKey(const Key('stPost')));
    await t.pumpAndSettle();
    expect(calls, contains('post'));
    expect(stock, 7); // بعد الترحيل
  });
}
