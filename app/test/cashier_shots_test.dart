// Renders the cashier screenshots for review when SHOT_DIR is set (not part of normal runs).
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
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('cashier screenshots: tabs, quick pad, big buttons, pending queue', skip: dir == null, (t) async {
    final reg = ByteData.view(File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/NotoNaskhArabic-Bold.ttf').readAsBytesSync().buffer);
    await (FontLoader('NotoAr')..addFont(Future.value(reg))..addFont(Future.value(bold))).load();
    await (FontLoader('NotoLat')
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync().buffer)))
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync().buffer)))).load();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(File('/tmp/f350/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)))).load();

    var online = true;
    final api = Api('http://192.168.1.5:3100', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكراً لزيارتكم', 'maxDiscountPct': '10', 'vatPct': '0', 'cashierSeesDrawer': '1', 'drawerAutoOpen': '0', 'minMarginPct': '10', 'backupExternalDir': '', 'shopAddress': 'شارع الجمهورية - ملوي', 'shopPhone': '01001234567', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'drawerPrinter': ''});
      if (p == '/items/quick') return _j([
        {'id': 1, 'name': 'شاي العروسة', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 40},
        {'id': 2, 'name': 'سكر ناعم', 'pricePiasters': 500, 'unitType': 'PIECE', 'stock': 60},
        {'id': 3, 'name': 'زيت عافية ١ لتر', 'pricePiasters': 7000, 'unitType': 'PIECE', 'stock': 12},
        {'id': 4, 'name': 'جبنة رومي', 'pricePiasters': 20000, 'unitType': 'WEIGHT', 'stock': 5000},
        {'id': 5, 'name': 'لبن جهينة', 'pricePiasters': 1800, 'unitType': 'PIECE', 'stock': 25},
      ]);
      if (p.startsWith('/items/barcode/')) {
        final code = p.split('/').last;
        if (code == '111') return _j({'id': 1, 'name': 'شاي العروسة', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': 40});
        if (code == '222') return _j({'id': 6, 'name': 'مكرونة إيطالية بالصلصة الجاهزة ٤٠٠ جرام', 'pricePiasters': 2250, 'unitType': 'PIECE', 'stock': 9});
        return _j({'message': 'x'}, 404);
      }
      if (p == '/sales' && r.method == 'POST') {
        if (!online) throw http.ClientException('no connection');
        return _j({'number': 12, 'totalPiasters': 1000, 'subtotalPiasters': 1000, 'discountPiasters': 0, 'cashPiasters': 1000, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
      return _j([]);
    }));
    api.token = 't';

    final key = GlobalKey();
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1B3A5C), useMaterial3: true, fontFamily: 'NotoAr', fontFamilyFallback: const ['NotoLat']),
      home: Scaffold(appBar: AppBar(title: const Text('المروه لايت')), body: CashierScreen(api: api)),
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
    Future<void> scan(String code) async {
      await t.enterText(find.byKey(const Key('scan')), code);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
    }

    // 1) فاتورتين مفتوحتين: التانية فيها صنف طويل الاسم، والتأكيد الأخضر ظاهر
    await scan('111');
    await t.sendKeyEvent(LogicalKeyboardKey.f9);
    await t.pumpAndSettle();
    await scan('222');
    await shot('1-two-tabs');

    // 2) الطابور: السيرفر قطع، فاتورتين مستنيين، والبيع شغال
    online = false;
    await scan('111');
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    await scan('222');
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    await shot('2-pending-bar');

    // 3) شاشة المستني
    await t.tap(find.byKey(const Key('openPending')));
    await t.pumpAndSettle();
    await shot('3-pending-screen');
  });
}
