// Renders screenshots of the changed screens when SHOT_DIR is set (not part of normal runs).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/alerts.dart';
import 'package:almarwa_lite/screens/printing_screen.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:almarwa_lite/screens/stock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('screenshots of the changed screens', skip: dir == null, (t) async {
    final reg = ByteData.view(File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/NotoNaskhArabic-Bold.ttf').readAsBytesSync().buffer);
    await (FontLoader('NotoAr')..addFont(Future.value(reg))..addFont(Future.value(bold))).load();
    await (FontLoader('NotoLat')
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync().buffer)))
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync().buffer)))).load();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(File('/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)))).load();

    Map<String, dynamic> alertRow(int? id, int itemId, String name, String kind, int stock, int min, String? sup) => {
      'id': id, 'kind': kind, 'item': {'id': itemId, 'name': name, 'unitType': 'PIECE', 'shelf': 'رف ٢'},
      'stock': stock, 'minStock': min, 'suggestedQty': min * 2 - stock > 0 ? min * 2 - stock : 1, 'supplierName': sup};

    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكراً لزيارتكم', 'maxDiscountPct': '10', 'shopAddress': 'شارع الجمهورية - ملوي', 'shopPhone': '01001234567',
        'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1', 'drawerAutoOpen': '0', 'minMarginPct': '10', 'drawerPrinter': '', 'vatPct': '0', 'backupExternalDir': ''});
      if (p == '/settings/logo') return _j({'data': null});
      if (p == '/license') return _j({'mode': 'licensed', 'seats': 2, 'machineId': 'ABCD-EFGH'});
      if (p == '/backup') return _j([{'file': 'almarwa-a1-auto-2026-12-04.json.gz', 'bytes': 480000, 'at': '2026-12-04T02:00:00.000Z', 'auto': true}]);
      if (p == '/backup/status') return _j({'folder': 'C:/AlmarwaLite/backups', 'keep': 7, 'daily': true, 'externalDir': 'E:/نسخ المروه', 'lastError': null, 'lastExternalError': null});
      if (p == '/alerts') return _j({'count': 5, 'counts': {'out': 2, 'low': 3}, 'rows': [
        alertRow(null, 11, 'لبن جهينة كامل الدسم ١ لتر', 'OUT', 0, 0, null),
        alertRow(5, 12, 'جبنة رومي', 'OUT', 0, 3, 'مورد الألبان'),
        alertRow(6, 13, 'سكر كيلو', 'LOW', 2, 10, 'مورد البقالة'),
        alertRow(7, 14, 'زيت عافية ٨٠٠ مل', 'LOW', 3, 12, 'مورد البقالة'),
        alertRow(8, 15, 'شاي العروسة ٤٠ كيس', 'LOW', 4, 15, null),
      ]});
      if (p == '/alerts/history') return _j([]);
      if (p == '/loyalty/events') return _j([]);
      if (p == '/items') return _j([
        {'id': 1, 'name': 'لبن جهينة كامل الدسم ١ لتر', 'unitType': 'PIECE', 'stock': 0, 'minStock': 0, 'active': true},
        {'id': 2, 'name': 'سكر كيلو', 'unitType': 'PIECE', 'stock': 2, 'minStock': 10, 'active': true},
        {'id': 3, 'name': 'زيت عافية ٨٠٠ مل', 'unitType': 'PIECE', 'stock': 3, 'minStock': 12, 'active': true},
        {'id': 4, 'name': 'شاي العروسة ٤٠ كيس', 'unitType': 'PIECE', 'stock': 4, 'minStock': 15, 'active': true},
        {'id': 5, 'name': 'جبنة رومي', 'unitType': 'PIECE', 'stock': 0, 'minStock': 3, 'active': true},
        {'id': 6, 'name': 'أرز مصري كيلو', 'unitType': 'PIECE', 'stock': 40, 'minStock': 10, 'active': true},
      ]);
      if (p == '/stock/low') return _j([
        {'id': 1, 'name': 'لبن جهينة كامل الدسم ١ لتر', 'stock': 0, 'minStock': 0, 'alertOpen': false},
        {'id': 2, 'name': 'سكر كيلو', 'stock': 2, 'minStock': 10, 'alertOpen': true},
        {'id': 3, 'name': 'زيت عافية ٨٠٠ مل', 'stock': 3, 'minStock': 12, 'alertOpen': true},
        {'id': 5, 'name': 'جبنة رومي', 'stock': 0, 'minStock': 3, 'alertOpen': true},
      ]);
      if (p == '/reports/cashier-day') return _j({'date': '2026-12-04', 'openShifts': 0, 'rows': [
        {'userId': 2, 'name': 'منى', 'shifts': 1, 'openShifts': 0, 'count': 42, 'salesPiasters': 486750, 'cashPiasters': 321000, 'cardPiasters': 120000,
          'creditPiasters': 45750, 'returnsPiasters': 12500, 'expectedPiasters': 312500, 'countedPiasters': 311900, 'differencePiasters': -600},
        {'userId': 1, 'name': 'أحمد', 'shifts': 1, 'openShifts': 0, 'count': 18, 'salesPiasters': 215300, 'cashPiasters': 155300, 'cardPiasters': 60000,
          'creditPiasters': 0, 'returnsPiasters': 0, 'expectedPiasters': 160300, 'countedPiasters': 160800, 'differencePiasters': 500},
      ], 'totals': {'shifts': 2, 'count': 60, 'salesPiasters': 702050, 'cashPiasters': 476300, 'cardPiasters': 180000, 'creditPiasters': 45750,
        'returnsPiasters': 12500, 'expectedPiasters': 472800, 'countedPiasters': 472700, 'differencePiasters': -100}});
      if (p == '/reports/by-day') return _j({'from': '2026-12-04', 'to': '2026-12-04', 'rows': [], 'totals': {'count': 0, 'grossPiasters': 0, 'cashPiasters': 0, 'cardPiasters': 0,
        'discountPiasters': 0, 'returnsPiasters': 0, 'retailPiasters': 0, 'wholesalePiasters': 0, 'netPiasters': 0, 'profitPiasters': 0, 'expensesPiasters': 0, 'profitAfterExpensesPiasters': 0}});
      return _j([]);
    }))..token = 't'..role = 'OWNER';

    final key = GlobalKey();
    t.view.physicalSize = const Size(1280, 900); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    Future<void> show(Widget child) async {
      await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF1B3A5C), useMaterial3: true, fontFamily: 'NotoAr', fontFamilyFallback: const ['NotoLat']),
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

    await show(AlertsScreen(api: api)); await shot('1-alerts-by-type');
    await show(StockScreen(api: api, onOpenAlerts: () {})); await shot('2-stock-banner');
    await show(ReportsScreen(api: api));
    await t.tap(find.byKey(const Key('tab-close'))); await t.pumpAndSettle();
    await shot('3-cashier-close');
    await show(SettingsScreen(api: api));
    await t.scrollUntilVisible(find.byKey(const Key('pickExtDir')), 300, scrollable: find.byType(Scrollable).first);
    await t.pumpAndSettle();
    await shot('4-settings-backup');
    await show(PrintingScreen(api: api)); await shot('5-printing');
  });
}
