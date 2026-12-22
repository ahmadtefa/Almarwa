// لقطات إثبات عيب سعر الجملة والسحب الأفقي في التقارير. بتشتغل لما SHOT_DIR يبقى متظبط.
// flutter test test/wholesale_shots_test.dart   (وSHOT_DIR=/downloads)
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:almarwa_lite/scroll_area.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

const _settings = {
  'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكراً لزيارتكم', 'shopAddress': 'ملوي - المنيا', 'shopPhone': '0100',
  'maxDiscountMode': 'NONE', 'maxDiscountPct': '10', 'maxDiscountAmountPiasters': '0', 'vatRegistered': '0', 'vatPct': '0',
  'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1',
  'marginSalePct': '25', 'marginWholesalePct': '15', 'marginInstMonthlyPct': '5', 'instDefaultMonths': '6',
};

Map<String, dynamic> _dayRow(int i) => {
      'day': '2026-12-${i.toString().padLeft(2, '0')}', 'count': 12, 'grossPiasters': 125000, 'vatPiasters': 0, 'wholesalePiasters': 20000,
      'cashPiasters': 90000, 'cardPiasters': 35000, 'discountPiasters': 500, 'returnsPiasters': 0, 'netPiasters': 124500,
      'profitPiasters': 24000, 'expensesPiasters': 5000, 'profitAfterExpensesPiasters': 19000,
      'collectCashPiasters': 90000, 'collectCardPiasters': 35000,
    };

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  final fonts = '${Platform.environment['FLUTTER_ROOT'] ?? '/tmp/sdk/flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';

  Future<void> loadFonts() async {
    final reg = ByteData.view(File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/NotoNaskhArabic-Bold.ttf').readAsBytesSync().buffer);
    await (FontLoader('NotoAr')..addFont(Future.value(reg))..addFont(Future.value(bold))).load();
    await (FontLoader('NotoLat')
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync().buffer)))
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync().buffer)))).load();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(File(fonts).readAsBytesSync().buffer)))).load();
  }

  Future<void> shot(WidgetTester t, GlobalKey key, String name) async {
    await t.runAsync(() async {
      final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 1.0);
      final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
      File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    });
  }

  Widget wrap(GlobalKey key, Widget child) {
    final th = buildTheme(Brightness.light);
    return RepaintBoundary(key: key, child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: th.copyWith(textTheme: th.textTheme.apply(fontFamily: 'NotoAr', fontFamilyFallback: const ['NotoLat'])),
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(appBar: AppBar(title: const Text('المروه لايت')), body: child)),
    ));
  }

  testWidgets('لقطة: شاشة الصنف — تكلفة 500 وسعر الجملة 575.00', skip: dir == null, (t) async {
    await loadFonts();
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async {
      if (r.method == 'POST') return _j({'id': 9});
      if (r.url.path == '/settings') return _j(_settings);
      return _j([]);
    }))
      ..token = 't'
      ..role = 'OWNER'
      ..perms = const ['items_edit', 'cost'];
    t.view.physicalSize = const Size(1100, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    await t.pumpWidget(wrap(key, ItemsScreen(api: api)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('addItem')));
    await t.pumpAndSettle();
    await t.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'الاسم'), 'جزمه رجالي');
    final cost = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'سعر التكلفة');
    for (final v in ['5', '50', '500']) {
      await t.enterText(cost, v);
      await t.pumpAndSettle();
    }
    await shot(t, key, '01-item-dialog-wholesale-575');
  });

  testWidgets('لقطة: أداة إصلاح أسعار الجملة — قبل وبعد', skip: dir == null, (t) async {
    await loadFonts();
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/items/wholesale-auto') {
        return _j({'applied': false, 'count': 3, 'items': [
          {'id': 1, 'name': 'جزمه رجالي', 'costPiasters': 50000, 'wholesalePiasters': 575, 'suggestedPiasters': 57500, 'from': 'partial'},
          {'id': 2, 'name': 'شنطة مدرسة', 'costPiasters': 12000, 'wholesalePiasters': 115, 'suggestedPiasters': 13800, 'from': 'partial'},
          {'id': 3, 'name': 'شاي ليبتون', 'costPiasters': 10000, 'wholesalePiasters': 11500, 'suggestedPiasters': 11500, 'from': 'full'},
        ]});
      }
      if (r.url.path == '/settings') return _j(_settings);
      if (r.url.path == '/license') return _j({'mode': 'licensed', 'seats': 1});
      if (r.url.path == '/settings/logo') return _j({'data': null});
      if (r.url.path == '/backup/status') return _j({'running': false});
      return _j([]);
    }))
      ..token = 't'
      ..role = 'OWNER'
      ..perms = const ['items_edit', 'cost'];
    // شاشة عالية عشان زرار الأداة يبان من غير سكرول، وبعد ما الحوار يتفتح نرجّع المقاس العادي
    t.view.physicalSize = const Size(1366, 2200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    await t.pumpWidget(wrap(key, SettingsScreen(api: api)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('reviewAutoWholesale')));
    await t.pumpAndSettle();
    t.view.physicalSize = const Size(1366, 1000);
    await t.pumpAndSettle();
    await shot(t, key, '02-wholesale-repair-dialog');
  });

  testWidgets('لقطة: تقرير اليوم 15 عمود على 1366×768 بعد السحب لآخر عمود', skip: dir == null, (t) async {
    await loadFonts();
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/reports/by-day') {
        return _j({'from': '2026-12-01', 'to': '2026-12-21',
          'rows': [for (var i = 1; i <= 40; i++) _dayRow(i)],
          'totals': {'count': 480, 'grossPiasters': 5000000, 'vatPiasters': 0, 'wholesalePiasters': 800000, 'cashPiasters': 3600000,
            'cardPiasters': 1400000, 'discountPiasters': 20000, 'returnsPiasters': 0, 'retailPiasters': 4200000, 'netPiasters': 4980000,
            'profitPiasters': 960000, 'expensesPiasters': 200000, 'profitAfterExpensesPiasters': 760000,
            'collectCashPiasters': 3600000, 'collectCardPiasters': 1400000}});
      }
      if (r.url.path == '/settings') return _j(_settings);
      return _j([]);
    }))
      ..token = 't'
      ..role = 'OWNER';
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    await t.pumpWidget(wrap(key, ReportsScreen(api: api)));
    await t.pumpAndSettle();
    final pos = t.state<ScrollableState>(find.descendant(of: find.byType(HScroll), matching: find.byType(Scrollable)).first).position;
    pos.jumpTo(pos.maxScrollExtent);
    await t.pumpAndSettle();
    await shot(t, key, '03-report-15-columns-last-column');
  });
}
