// Renders the shelf balance before and after a sale when SHOT_DIR is set (not part of normal runs).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:almarwa_lite/theme.dart';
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
  testWidgets('shelf balance drops after a sale', skip: dir == null, (t) async {
    final loader = FontLoader('IBMPlexSansArabic');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final f = File('assets/fonts/IBMPlexSansArabic-$w.ttf');
      if (f.existsSync()) loader.addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
    }
    await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'] ?? '';
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.view(
            File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer,
          ))))
        .load();

    var tea = 12; // the office's balance for the item
    List<Map<String, dynamic>> items() => [
          {'id': 1, 'name': 'شاي العروسة', 'pricePiasters': 1000, 'unitType': 'PIECE', 'stock': tea},
          {'id': 2, 'name': 'سكر ناعم', 'pricePiasters': 500, 'unitType': 'PIECE', 'stock': 60},
        ];
    final api = Api('http://192.168.1.5:3100', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه', 'maxDiscountPct': '10', 'vatPct': '0', 'cashierSeesDrawer': '1', 'drawerAutoOpen': '0', 'minMarginPct': '10', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'drawerPrinter': ''});
      if (p == '/categories') return _j([{'id': 5, 'name': 'بقالة'}]);
      if (p == '/items/quick') return _j(items());
      if (p == '/items') return _j(items());
      if (p.startsWith('/items/barcode/')) return _j(items().first);
      if (p == '/sales' && r.method == 'POST') {
        tea -= 1;
        return _j({'number': 12, 'totalPiasters': 1000, 'subtotalPiasters': 1000, 'discountPiasters': 0, 'cashPiasters': 1000, 'cardPiasters': 0, 'changePiasters': 0}, 201);
      }
      return _j([]);
    }));
    api.token = 't';

    final key = GlobalKey();
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(Brightness.light),
      home: Scaffold(appBar: AppBar(title: const Text('المروه لايت')), body: CashierScreen(api: api)),
    )));
    await t.pumpAndSettle();
    Future<void> shot(String n) async {
      await t.runAsync(() async {
        final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await b.toImage();
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
        File('$dir/$n.png').writeAsBytesSync(bytes.buffer.asUint8List());
      });
    }

    await t.tap(find.byKey(const Key('cat-5')));
    await t.pumpAndSettle();
    expect(find.text('رصيد 12'), findsOneWidget);
    await shot('lite-shelf-balance-1-before');

    await t.tap(find.text('شاي العروسة').first);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('payBtn')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirmPay')));
    await t.pumpAndSettle();
    await t.tap(find.text('تمام'));
    await t.pumpAndSettle();
    expect(find.text('رصيد 11'), findsOneWidget);
    await shot('lite-shelf-balance-2-after-sale');
  });
}
