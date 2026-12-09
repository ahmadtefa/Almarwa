import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/receipts.dart';
import 'package:almarwa_lite/screens/returns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response js(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> saleRow(int number, {String at = '2026-12-09T12:00:00.000Z', int total = 3000, bool returned = false, bool fullyReturned = false, int remaining = 3}) =>
    {'number': number, 'at': at, 'totalPiasters': total, 'creditPiasters': 0, 'lineCount': 1, 'returned': returned,
      'remainingQty': fullyReturned ? 0 : remaining, 'fullyReturned': fullyReturned};

Map<String, dynamic> sale(int number) => {
      'id': number, 'number': number, 'at': '2026-12-09T12:00:00.000Z', 'status': 'POSTED', 'totalPiasters': 3000,
      'subtotalPiasters': 3000, 'discountPiasters': 0, 'cashPiasters': 3000, 'cardPiasters': 0, 'changePiasters': 0,
      'user': {'fullName': 'منى'},
      'lines': [
        {'id': 1, 'itemId': 1, 'qty': 3, 'returnedQty': 0, 'unitPricePiasters': 1000, 'lineDiscountPiasters': 0, 'item': {'name': 'شاي', 'unitType': 'PIECE'}},
      ],
    };

Api apiWith(List<Map<String, dynamic>> rows) {
  final client = MockClient((req) async {
    if (req.url.path == '/sales/for-return') return js(rows);
    final m = RegExp(r'^/sales/(\d+)$').firstMatch(req.url.path);
    if (m != null && req.method == 'GET') {
      final n = int.parse(m.group(1)!);
      return rows.any((r) => r['number'] == n) ? js(sale(n)) : js({'message': 'مش موجودة'}, 404);
    }
    return js([]);
  });
  return Api('http://x', client: client)..token = 't';
}

Future<void> pump(WidgetTester t, Api api) async {
  t.view.physicalSize = const Size(1280, 1200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: ReturnsScreen(api: api, shop: ShopInfo(name: 'المروه'), print: (r) async {})));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('فواتير اليوم بتظهر في القائمة بالأحدث الأول، والضغط عليها يفتح الفاتورة', (t) async {
    final api = apiWith([saleRow(43, returned: true), saleRow(42), saleRow(41)]);
    await pump(t, api);
    expect(find.byKey(const Key('retSale-43')), findsOneWidget);
    expect(find.byKey(const Key('retSale-42')), findsOneWidget);
    expect(find.byKey(const Key('retSale-41')), findsOneWidget);
    // the newest sale is the top row: the list keeps the order the server sent
    final y43 = t.getTopLeft(find.byKey(const Key('retSale-43'))).dy;
    final y42 = t.getTopLeft(find.byKey(const Key('retSale-42'))).dy;
    final y41 = t.getTopLeft(find.byKey(const Key('retSale-41'))).dy;
    expect(y43, lessThan(y42));
    expect(y42, lessThan(y41));
    // a receipt that already has a return says so on its row
    final firstTile = t.widget<ListTile>(find.byKey(const Key('retSale-43')));
    expect((firstTile.subtitle as Text).data, contains('جزء'));

    await t.tap(find.byKey(const Key('retSale-43')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('rl-1')), findsOneWidget);
    expect(find.text('شاي'), findsOneWidget);
  });

  testWidgets('لو فيه فاتورة واحدة في اليوم بتتفتح لوحدها من غير ما يدوس', (t) async {
    final api = apiWith([saleRow(7)]);
    await pump(t, api);
    expect(find.byKey(const Key('retSale-7')), findsNothing);
    expect(find.byKey(const Key('rl-1')), findsOneWidget);
  });

  testWidgets('يوم مفيهوش فواتير بيقول كده بهدوء وبيسيب خانة الرقم', (t) async {
    final api = apiWith([]);
    await pump(t, api);
    expect(find.byKey(const Key('retNoSales')), findsOneWidget);
    expect(find.byKey(const Key('invoiceNo')), findsOneWidget);
  });

  testWidgets('فاتورة اليوم الوحيدة لو اترجعت بالكامل ما تتفتحش لوحدها', (t) async {
    // One receipt on the day used to open itself. If the customer already brought all of it back there is nothing to
    // return, and the screen would open on an empty receipt with no line to pick.
    final api = apiWith([saleRow(7, fullyReturned: true, returned: true)]);
    await pump(t, api);
    expect(find.byKey(const Key('rl-1')), findsNothing);
    expect(find.byKey(const Key('retSale-7')), findsOneWidget);
    final tile = t.widget<ListTile>(find.byKey(const Key('retSale-7')));
    expect((tile.subtitle as Text).data, contains('بالكامل'));
  });

  testWidgets('الضغط على فاتورة اترجعت بالكامل ما بيفتحهاش، وبيقوله مفيش حاجة تترجع', (t) async {
    final api = apiWith([saleRow(43, fullyReturned: true, returned: true), saleRow(42)]);
    await pump(t, api);
    await t.tap(find.byKey(const Key('retSale-43')));
    await t.pumpAndSettle();
    // no line list: the receipt was not opened
    expect(find.byKey(const Key('rl-1')), findsNothing);
    expect(find.textContaining('اترجعت بالكامل'), findsWidgets);
    // the other receipt still opens
    await t.tap(find.byKey(const Key('retSale-42')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('rl-1')), findsOneWidget);
  });
}
