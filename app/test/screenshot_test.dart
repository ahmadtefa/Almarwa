// Renders cashier screenshots when SHOT_DIR is set (not part of normal runs).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('screenshots', skip: dir == null, (t) async {
    final reg = ByteData.view(File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/NotoNaskhArabic-Bold.ttf').readAsBytesSync().buffer);
    final fl = FontLoader('NotoAr')..addFont(Future.value(reg))..addFont(Future.value(bold));
    await fl.load();
    final lat = FontLoader('NotoLat')
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync().buffer)))
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync().buffer)));
    await lat.load();
    final ic = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(File('/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)));
    await ic.load();
    final items = {
      '1001': {'id': 1, 'name': 'شاي العروسة 40 كيس', 'pricePiasters': 4250, 'unitType': 'PIECE', 'stock': 20},
      '1002': {'id': 2, 'name': 'سكر كيلو', 'pricePiasters': 3800, 'unitType': 'PIECE', 'stock': 50},
      '1003': {'id': 3, 'name': 'زيت عافية 800 مل', 'pricePiasters': 6500, 'unitType': 'PIECE', 'stock': 12},
      '2001': {'id': 4, 'name': 'جبنة رومي', 'pricePiasters': 32000, 'unitType': 'WEIGHT', 'stock': 8000},
    };
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'المروه', 'receiptFooter': 'شكرا'});
      if (p.startsWith('/items/barcode/')) { final i = items[p.split('/').last]; return i == null ? _j({'message': 'x'}) : _j(i); }
      return _j([]);
    }))..token = 't';
    final key = GlobalKey();
    t.view.physicalSize = const Size(1280, 760); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1B3A5C), useMaterial3: true, fontFamily: 'NotoAr', fontFamilyFallback: const ['NotoLat']),
      home: Scaffold(appBar: AppBar(title: const Text('المروه - الكاشير')), body: CashierScreen(api: api)),
    )));
    await t.pumpAndSettle();
    Future<void> shot(String n) async {
      await t.runAsync(() async {
        final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1.0);
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
        File('$dir/$n.png').writeAsBytesSync(bytes.buffer.asUint8List());
      });
    }
    Future<void> scan(String c) async {
      await t.enterText(find.byKey(const Key('scan')), c);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
    }
    await shot('1-empty');
    await scan('1001'); await scan('1001'); await scan('1002'); await scan('1003');
    await scan('2001');
    await t.enterText(find.byType(TextField).last, '0.35');
    await t.tap(find.text('تم')); await t.pumpAndSettle();
    await shot('2-cart');
    await t.tap(find.byKey(const Key('payBtn'))); await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cashField')), '500'); await t.pumpAndSettle();
    await shot('3-pay');
  });
}
