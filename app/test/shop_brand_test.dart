import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/shop_brand.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// 1x1 PNG
const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

Widget host(Api a) => Directionality(textDirection: TextDirection.rtl, child: Center(child: ShopBrand(api: a, fallback: const Text('FALLBACK'))));

void main() {
  testWidgets('shows shop logo and name when set', (t) async {
    final api = Api('http://x', client: MockClient((r) async => http.Response.bytes(utf8.encode(jsonEncode({'shopName': 'محل النور', 'logo': png})), 200)));
    await t.pumpWidget(host(api)); await t.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('محل النور'), findsOneWidget);
    expect(find.text('FALLBACK'), findsNothing);
  });
  testWidgets('falls back when nothing is set', (t) async {
    final api = Api('http://x', client: MockClient((r) async => http.Response.bytes(utf8.encode(jsonEncode({'shopName': 'المحل', 'logo': null})), 200)));
    await t.pumpWidget(host(api)); await t.pumpAndSettle();
    expect(find.text('FALLBACK'), findsOneWidget);
  });
}
