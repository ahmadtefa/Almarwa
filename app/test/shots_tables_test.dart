// Renders the table screenshots (home, summary cards, dark mode) when SHOT_DIR is set.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/invoices.dart';
import 'package:almarwa_lite/screens/purchases.dart';
import 'package:almarwa_lite/screens/expenses.dart';
import 'package:almarwa_lite/screens/users.dart';
import 'package:almarwa_lite/screens/items.dart';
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
  testWidgets('table screenshots', skip: dir == null, (t) async {
    final reg = ByteData.view(File('assets/fonts/NotoNaskhArabic-Regular.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/NotoNaskhArabic-Bold.ttf').readAsBytesSync().buffer);
    await (FontLoader('NotoAr')..addFont(Future.value(reg))..addFont(Future.value(bold))).load();
    await (FontLoader('NotoLat')
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync().buffer)))
      ..addFont(Future.value(ByteData.view(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync().buffer)))).load();
    await (FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(File('/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)))).load();

    // بيانات حقيقية الشكل: أسماء وأرقام مصرية وأسعار السوق
    final customers = [
      {'id': 1, 'name': 'أحمد عبد الرحمن', 'phone': '01001234567', 'kind': 'CUSTOMER', 'purchasesPiasters': 12845000, 'discountPct': 0},
      {'id': 2, 'name': 'منى السيد إبراهيم', 'phone': '01122334455', 'kind': 'CUSTOMER', 'purchasesPiasters': 8723000, 'discountPct': 5},
      {'id': 3, 'name': 'محمود القليتي', 'phone': '01233445566', 'kind': 'CUSTOMER', 'purchasesPiasters': 4390500, 'discountPct': 0},
      {'id': 4, 'name': 'سمير بقالة النور', 'phone': '01099887766', 'kind': 'CUSTOMER', 'purchasesPiasters': 3120000, 'discountPct': 3},
      {'id': 5, 'name': 'هدى محمد', 'phone': '01555667788', 'kind': 'CUSTOMER', 'purchasesPiasters': 1780000, 'discountPct': 0},
      {'id': 6, 'name': 'كريم مصطفى', 'phone': '01066554433', 'kind': 'CUSTOMER', 'purchasesPiasters': 940000, 'discountPct': 0},
    ];
    final balances = [
      {'id': 1, 'name': 'أحمد عبد الرحمن', 'kind': 'CUSTOMER', 'remainingPiasters': 184500},
      {'id': 2, 'name': 'منى السيد إبراهيم', 'kind': 'CUSTOMER', 'remainingPiasters': 92300},
      {'id': 3, 'name': 'محمود القليتي', 'kind': 'CUSTOMER', 'remainingPiasters': 45000},
      {'id': 6, 'name': 'كريم مصطفى', 'kind': 'CUSTOMER', 'remainingPiasters': 12800},
    ];
    final suppliers = [
      {'id': 21, 'name': 'مورد الألبان - جهينة', 'phone': '01000011111', 'kind': 'SUPPLIER', 'purchasesPiasters': 9840000},
      {'id': 22, 'name': 'شركة النيل للبقالة', 'phone': '01111222233', 'kind': 'SUPPLIER', 'purchasesPiasters': 6540000},
      {'id': 23, 'name': 'توزيع العروسة', 'phone': '01222333444', 'kind': 'SUPPLIER', 'purchasesPiasters': 3210000},
    ];
    final supplierBalances = [
      {'id': 21, 'name': 'مورد الألبان - جهينة', 'kind': 'SUPPLIER', 'remainingPiasters': 431000},
      {'id': 22, 'name': 'شركة النيل للبقالة', 'kind': 'SUPPLIER', 'remainingPiasters': 128500},
    ];
    final items = [
      {'id': 1, 'name': 'لبن جهينة كامل الدسم ١ لتر', 'unitType': 'PIECE', 'stock': 0, 'minStock': 6, 'active': true, 'barcode': '6221001001234', 'shelf': 'رف ١'},
      {'id': 2, 'name': 'سكر كيلو', 'unitType': 'PIECE', 'stock': 2, 'minStock': 10, 'active': true, 'barcode': '6222002002345', 'shelf': 'رف ٢'},
      {'id': 3, 'name': 'زيت عافية ٨٠٠ مل', 'unitType': 'PIECE', 'stock': 3, 'minStock': 12, 'active': true, 'barcode': '6223003003456', 'shelf': 'رف ٢'},
      {'id': 4, 'name': 'شاي العروسة ٤٠ كيس', 'unitType': 'PIECE', 'stock': 4, 'minStock': 15, 'active': true, 'barcode': '6224004004567', 'shelf': 'رف ٣'},
      {'id': 5, 'name': 'جبنة رومي', 'unitType': 'WEIGHT', 'stock': 0, 'minStock': 3, 'active': true, 'barcode': '', 'shelf': 'ثلاجة ١'},
      {'id': 6, 'name': 'أرز مصري كيلو', 'unitType': 'PIECE', 'stock': 40, 'minStock': 10, 'active': true, 'barcode': '6225005005678', 'shelf': 'رف ٤'},
      {'id': 7, 'name': 'مكرونة إيتاليانو ٤٠٠ جم', 'unitType': 'PIECE', 'stock': 26, 'minStock': 12, 'active': true, 'barcode': '6226006006789', 'shelf': 'رف ٤'},
    ];

    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه'});
      if (p == '/sales') return _j([
        {'number': 10482, 'at': '2026-12-04T09:12:00.000Z', 'totalPiasters': 38550, 'creditPiasters': 0, 'status': 'POSTED', 'customer': null},
        {'number': 10481, 'at': '2026-12-04T09:05:00.000Z', 'totalPiasters': 125000, 'creditPiasters': 45000, 'status': 'POSTED', 'customer': {'name': 'سمير بقالة النور'}},
        {'number': 10480, 'at': '2026-12-04T08:40:00.000Z', 'totalPiasters': 9200, 'creditPiasters': 0, 'status': 'PARTIALLY_RETURNED', 'customer': null},
        {'number': 10479, 'at': '2026-12-04T08:31:00.000Z', 'totalPiasters': 15750, 'creditPiasters': 0, 'status': 'VOID', 'customer': null},
      ]);
      if (p == '/purchases') return _j([
        {'number': 3021, 'at': '2026-12-03T10:00:00.000Z', 'totalPiasters': 984000, 'creditPiasters': 431000, 'status': 'POSTED', 'supplier': {'name': 'مورد الألبان - جهينة'}, 'itemNames': 'لبن، زبادي'},
        {'number': 3020, 'at': '2026-12-02T10:00:00.000Z', 'totalPiasters': 654000, 'creditPiasters': 0, 'status': 'POSTED', 'supplier': {'name': 'شركة النيل للبقالة'}, 'itemNames': 'سكر، أرز'},
        {'number': 3019, 'at': '2026-12-01T10:00:00.000Z', 'totalPiasters': 120000, 'creditPiasters': 0, 'status': 'VOID', 'supplier': null, 'itemNames': 'شاي'},
      ]);
      if (p == '/expenses/categories') return _j([{'id': 1, 'name': 'إيجار'}, {'id': 2, 'name': 'كهرباء'}]);
      if (p == '/expenses') return _j({'rows': [
        {'id': 1, 'at': '2026-12-03T10:00:00.000Z', 'amountPiasters': 500000, 'category': {'name': 'إيجار'}, 'note': 'إيجار ديسمبر', 'fromDrawer': false},
        {'id': 2, 'at': '2026-12-02T10:00:00.000Z', 'amountPiasters': 42000, 'category': {'name': 'كهرباء'}, 'note': '', 'fromDrawer': true},
      ], 'totalPiasters': 542000, 'byCategory': [], 'byMonth': []});
      if (p == '/users') return _j([
        {'id': 1, 'username': 'admin', 'fullName': 'أحمد القليتي', 'role': 'OWNER', 'active': true, 'perms': []},
        {'id': 2, 'username': 'mona', 'fullName': 'منى السيد', 'role': 'CASHIER', 'active': true, 'hasBadge': true, 'perms': ['sell']},
        {'id': 3, 'username': 'khaled', 'fullName': 'خالد عمر', 'role': 'CASHIER', 'active': false, 'hasBadge': false, 'perms': ['sell']},
      ]);
      if (p == '/categories') return _j([]);
      if (p == '/items') return _j([
        {'id': 1, 'name': 'لبن جهينة كامل الدسم ١ لتر', 'unitType': 'PIECE', 'stock': 0, 'minStock': 6, 'active': true, 'barcode': '6221001001234', 'shelf': 'رف ١', 'pricePiasters': 4250},
        {'id': 2, 'name': 'سكر كيلو', 'unitType': 'PIECE', 'stock': 2, 'minStock': 10, 'active': true, 'barcode': '6222002002345', 'shelf': 'رف ٢', 'pricePiasters': 3800},
        {'id': 3, 'name': 'جبنة رومي', 'unitType': 'WEIGHT', 'stock': 8000, 'minStock': 3000, 'active': true, 'barcode': '', 'shelf': 'ثلاجة', 'pricePiasters': 32000},
        {'id': 4, 'name': 'أرز مصري كيلو', 'unitType': 'PIECE', 'stock': 40, 'minStock': 10, 'active': true, 'barcode': '6225005005678', 'pricePiasters': 3300},
      ]);
      return _j([]);
    }))..token = 't'..role = 'OWNER';
    final old = FlutterError.onError;
    FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
    addTearDown(() => FlutterError.onError = old);
    final key = GlobalKey();
    SharedPreferences.setMockInitialValues({});
    Future<void> show(Widget child, {bool dark = false, Size size = const Size(1280, 900)}) async {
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
    await show(InvoicesScreen(api: api)); await shot('b1-invoices');
    await show(PurchasesScreen(api: api)); await shot('b2-purchases');
    await show(ExpensesScreen(api: api)); await shot('b3-expenses');
    await show(UsersScreen(api: api)); await shot('b4-users');
    await show(ItemsScreen(api: api)); await shot('b5-items');
    await show(ItemsScreen(api: api), dark: true); await shot('b6-items-dark');
    await show(ItemsScreen(api: api), size: const Size(360, 740)); await shot('b7-items-phone');
    await show(InvoicesScreen(api: api), dark: true); await shot('b8-invoices-dark');
  });
}
