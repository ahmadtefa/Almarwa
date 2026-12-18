// Renders the account-statement screenshots (customer and supplier, light and phone) when SHOT_DIR is set.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/printing_pdf.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('statement screenshots', skip: dir == null, (t) async {
    final reg = ByteData.view(File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/NotoNaskhArabic-Bold.ttf').readAsBytesSync().buffer);
    await (FontLoader('NotoAr')..addFont(Future.value(reg))..addFont(Future.value(bold))).load();
    await (FontLoader('NotoLat')
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync().buffer)))
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync().buffer)))).load();
    await (FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(File('/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)))).load();

    // الحسابين جايين من السيرفر نفسه (backend/test/gen-statement-fixtures.spec.ts بيكتبهم)، مش أرقام مكتوبة بإيد
    final jsonDir = Platform.environment['SHOT_JSON'] ?? '/tmp/shots';
    final customer = jsonDecode(File('$jsonDir/customer.json').readAsStringSync()) as Map<String, dynamic>;
    final supplier = jsonDecode(File('$jsonDir/supplier.json').readAsStringSync()) as Map<String, dynamic>;

    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكراً لزيارتكم'});
      if (p == '/settings/logo') return _j({'data': null});
      if (p == '/parties') {
        // نفس اللي السيرفر بيرجعه في القايمة: المشتريات بعد المرتجعات، مش الإجمالي
        final b = r.url.queryParameters['kind'] == 'SUPPLIER' ? supplier : customer;
        return _j([{'id': b['party']['id'], 'name': b['party']['name'], 'phone': b['party']['phone'],
          'kind': b['party']['kind'], 'purchasesPiasters': b['boughtPiasters'], 'discountPct': 0}]);
      }
      if (p == '/parties/balances') return _j({'rows': [
        {'id': customer['party']['id'], 'name': customer['party']['name'], 'kind': 'CUSTOMER', 'remainingPiasters': customer['remainingPiasters']},
        {'id': supplier['party']['id'], 'name': supplier['party']['name'], 'kind': 'SUPPLIER', 'remainingPiasters': supplier['remainingPiasters']}],
        'receivablesPiasters': customer['remainingPiasters'], 'payablesPiasters': supplier['remainingPiasters']});
      if (p.startsWith('/loyalty/phone/')) return _j({'totalPiasters': customer['boughtPiasters'], 'tier': {'name': 'فضي'}, 'nextTier': {'name': 'ذهبي'}, 'toNextPiasters': 100000, 'hasReset': false});
      if (p == '/parties/${customer['party']['id']}') return _j(customer);
      if (p == '/parties/${supplier['party']['id']}') return _j(supplier);
      if (p == '/purchases') return _j([]);
      return _j([]);
    }))..token = 't'..role = 'OWNER'..perms = ['reports', 'sell'];

    final key = GlobalKey();
    SharedPreferences.setMockInitialValues({});
    Future<void> show(Widget child, {bool dark = false, Size size = const Size(1440, 980)}) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      final th = buildTheme(dark ? Brightness.dark : Brightness.light);
      await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: th.copyWith(textTheme: th.textTheme.apply(fontFamily: 'NotoAr', fontFamilyFallback: const ['NotoLat'])),
        home: Scaffold(appBar: AppBar(title: const Text('المروه لايت')), body: child),
      )));
      await t.pumpAndSettle();
    }

    Future<void> shot(String n) async {
      await t.runAsync(() async {
        final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1.0);
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
        File('$dir/$n.png').writeAsBytesSync(bytes.buffer.asUint8List());
      });
    }

    addTearDown(t.view.reset);

    await show(PartiesScreen(key: UniqueKey(), api: api, kind: 'CUSTOMER'));
    await t.tap(find.byKey(Key('party-${customer['party']['id']}')));
    await t.pumpAndSettle();
    await shot('1-customer-statement');

    await show(PartiesScreen(key: UniqueKey(), api: api, kind: 'SUPPLIER'));
    await t.tap(find.byKey(Key('party-${supplier['party']['id']}')));
    await t.pumpAndSettle();
    await shot('2-supplier-statement');

    await show(PartiesScreen(key: UniqueKey(), api: api, kind: 'CUSTOMER'), size: const Size(430, 900));
    await t.tap(find.byKey(Key('party-${customer['party']['id']}')));
    await t.pumpAndSettle();
    await shot('3-customer-statement-phone');

    // الورقة نفسها، من نفس الحركات اللي على الشاشة: آخر رصيد فيها لازم يساوي «المتبقي»
    final ledger = (customer['ledger'] as List);
    final pdf = await buildStatementPdf(shop: 'سوبر ماركت المروه', title: 'كشف حساب عميل',
      partyName: '${customer['party']['name']}', phone: '${customer['party']['phone'] ?? ''}',
      period: 'من أول الحركات إلى النهارده',
      openingPiasters: (customer['openingBalancePiasters'] as num).toInt(),
      rows: statementPdfRows(ledger), closingPiasters: (customer['closingBalancePiasters'] as num).toInt());
    File('$dir/statement.pdf').writeAsBytesSync(pdf);
  });
}
