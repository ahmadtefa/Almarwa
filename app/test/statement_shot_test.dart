// Renders the account-statement screenshots (customer and supplier, light and phone) when SHOT_DIR is set.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:almarwa_lite/api.dart';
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

    // حساب عميل حقيقي الشكل: رصيد قديم، فاتورة آجلة، دفعة، مرتجع، ودفعة اتسجلت غلط واتعكست
    final customer = {
      'party': {'id': 1, 'name': 'أحمد عبد الرحمن', 'kind': 'CUSTOMER', 'phone': '01001234567', 'discountPct': 0},
      'boughtPiasters': 812550, 'paidPiasters': 402550, 'remainingPiasters': 410000,
      'openingBalancePiasters': 0, 'closingBalancePiasters': 410000,
      'periodDebitPiasters': 812550, 'periodCreditPiasters': 402550, 'from': null, 'to': null,
      'entries': [
        {'id': 3, 'kind': 'PAYMENT', 'amountPiasters': 100000, 'at': '2026-12-05T09:00:00.000Z', 'note': '', 'drawerPiasters': 100000, 'reversed': false, 'manual': false},
        {'id': 5, 'kind': 'PAYMENT', 'amountPiasters': 50000, 'at': '2026-12-09T09:00:00.000Z', 'note': '', 'drawerPiasters': 0, 'reversed': true, 'manual': false},
        {'id': 6, 'kind': 'PAYMENT_REVERSAL', 'amountPiasters': 50000, 'at': '2026-12-09T09:20:00.000Z', 'note': 'عكس دفعة 2026-12-09: اتسجلت على الحساب الغلط', 'drawerPiasters': 0, 'reversed': false, 'manual': false},
      ],
      'ledger': [
        {'at': '2026-12-01T08:10:00.000Z', 'source': 'ENTRY', 'kind': 'OPENING', 'refId': 1, 'label': 'رصيد افتتاحي', 'note': 'رصيد من البرنامج القديم', 'debitPiasters': 150000, 'creditPiasters': 0, 'reversed': false, 'entryId': 1, 'balancePiasters': 150000},
        {'at': '2026-12-02T11:35:00.000Z', 'source': 'INVOICE', 'kind': 'SALE_CREDIT', 'refId': 11, 'label': 'فاتورة آجلة', 'note': 'فاتورة 00000118 من إجمالي 512.55، آجل 362.55', 'debitPiasters': 36255, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 186255},
        {'at': '2026-12-05T09:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 3, 'label': 'دفعة', 'note': '', 'debitPiasters': 0, 'creditPiasters': 100000, 'reversed': false, 'entryId': 3, 'balancePiasters': 86255},
        {'at': '2026-12-07T18:40:00.000Z', 'source': 'INVOICE', 'kind': 'SALE_CREDIT', 'refId': 14, 'label': 'فاتورة آجلة', 'note': 'فاتورة 00000124 من إجمالي 450.00، آجل 300.00', 'debitPiasters': 30000, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 116255},
        {'at': '2026-12-08T12:15:00.000Z', 'source': 'RETURN', 'kind': 'SALE_RETURN', 'refId': 4, 'label': 'مرتجع', 'note': 'مرتجع 00000009 على فاتورة 00000124', 'debitPiasters': 0, 'creditPiasters': 20255, 'reversed': false, 'balancePiasters': 96000},
        {'at': '2026-12-09T09:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 5, 'label': 'دفعة', 'note': '', 'debitPiasters': 0, 'creditPiasters': 50000, 'reversed': true, 'entryId': 5, 'balancePiasters': 46000},
        {'at': '2026-12-09T09:20:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT_REVERSAL', 'refId': 6, 'label': 'عكس دفعة', 'note': 'عكس دفعة 2026-12-09: اتسجلت على الحساب الغلط', 'debitPiasters': 50000, 'creditPiasters': 0, 'reversed': false, 'entryId': 6, 'balancePiasters': 96000},
        {'at': '2026-12-11T17:05:00.000Z', 'source': 'INVOICE', 'kind': 'SALE_CREDIT', 'refId': 19, 'label': 'فاتورة آجلة', 'note': 'فاتورة 00000131 من إجمالي 414.00، آجل 414.00', 'debitPiasters': 41400, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 137400},
        {'at': '2026-12-14T13:30:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 8, 'label': 'دفعة', 'note': '', 'debitPiasters': 0, 'creditPiasters': 46400, 'reversed': false, 'entryId': 8, 'balancePiasters': 91000},
        {'at': '2026-12-16T20:10:00.000Z', 'source': 'INVOICE', 'kind': 'SALE_CREDIT', 'refId': 24, 'label': 'فاتورة آجلة', 'note': 'فاتورة 00000142 من إجمالي 319.00، آجل 319.00', 'debitPiasters': 31900, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 122900},
      ],
      'sales': [],
    };
    // حساب مورد: فاتورة شراء مدفوع جزء منها، مرتجع شراء، دفعة، وفلوس رجعت من المورّد
    final supplier = {
      'party': {'id': 21, 'name': 'مورد الألبان - جهينة', 'kind': 'SUPPLIER', 'phone': '01000011111'},
      'boughtPiasters': 984000, 'paidPiasters': 431000, 'remainingPiasters': 431000,
      'openingBalancePiasters': 0, 'closingBalancePiasters': 431000,
      'periodDebitPiasters': 984000, 'periodCreditPiasters': 553000, 'from': null, 'to': null,
      'entries': [
        {'id': 31, 'kind': 'PAYMENT', 'amountPiasters': 200000, 'at': '2026-12-06T10:00:00.000Z', 'note': '', 'drawerPiasters': -200000, 'reversed': false, 'manual': false},
        {'id': 32, 'kind': 'SUPPLIER_REFUND', 'amountPiasters': 53000, 'at': '2026-12-12T10:00:00.000Z', 'note': 'رجّع فرق الأسعار', 'drawerPiasters': 53000, 'reversed': false, 'manual': false},
      ],
      'ledger': [
        {'at': '2026-12-02T09:30:00.000Z', 'source': 'INVOICE', 'kind': 'PURCHASE_INVOICE', 'refId': 41, 'label': 'فاتورة شراء (آجل)', 'note': 'فاتورة شراء 00000021 من إجمالي 6,840.00، مدفوع عند الاستلام 3,000.00', 'debitPiasters': 384000, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 384000},
        {'at': '2026-12-06T10:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 31, 'label': 'دفعة', 'note': '', 'debitPiasters': 0, 'creditPiasters': 200000, 'reversed': false, 'entryId': 31, 'balancePiasters': 184000},
        {'at': '2026-12-09T11:15:00.000Z', 'source': 'INVOICE', 'kind': 'PURCHASE_INVOICE', 'refId': 44, 'label': 'فاتورة شراء (آجل)', 'note': 'فاتورة شراء 00000023 من إجمالي 3,000.00، مدفوع عند الاستلام 0.00', 'debitPiasters': 300000, 'creditPiasters': 0, 'reversed': false, 'balancePiasters': 484000},
        {'at': '2026-12-10T16:45:00.000Z', 'source': 'RETURN', 'kind': 'PURCHASE_RETURN', 'refId': 7, 'label': 'مرتجع شراء', 'note': 'مرتجع شراء 00000004 على فاتورة 00000023', 'debitPiasters': 0, 'creditPiasters': 100000, 'reversed': false, 'balancePiasters': 384000},
        {'at': '2026-12-12T10:00:00.000Z', 'source': 'ENTRY', 'kind': 'SUPPLIER_REFUND_UNPAY', 'refId': 32, 'label': 'مبلغ رجع من المورّد (بيلغي اللي دفعناه)', 'note': 'رجّع فرق الأسعار', 'debitPiasters': 53000, 'creditPiasters': 0, 'reversed': false, 'entryId': 32, 'balancePiasters': 437000},
        {'at': '2026-12-15T12:00:00.000Z', 'source': 'ENTRY', 'kind': 'PAYMENT', 'refId': 35, 'label': 'دفعة', 'note': '', 'debitPiasters': 0, 'creditPiasters': 6000, 'reversed': false, 'entryId': 35, 'balancePiasters': 431000},
      ],
      'sales': [],
    };

    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/settings') return _j({'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكراً لزيارتكم'});
      if (p == '/settings/logo') return _j({'data': null});
      if (p == '/parties') {
        final kind = r.url.queryParameters['kind'];
        return _j(kind == 'SUPPLIER'
            ? [{'id': 21, 'name': 'مورد الألبان - جهينة', 'phone': '01000011111', 'kind': 'SUPPLIER', 'purchasesPiasters': 984000}]
            : [{'id': 1, 'name': 'أحمد عبد الرحمن', 'phone': '01001234567', 'kind': 'CUSTOMER', 'purchasesPiasters': 812550, 'discountPct': 0}]);
      }
      if (p == '/parties/balances') return _j({'rows': [
        {'id': 1, 'name': 'أحمد عبد الرحمن', 'kind': 'CUSTOMER', 'remainingPiasters': 410000},
        {'id': 21, 'name': 'مورد الألبان - جهينة', 'kind': 'SUPPLIER', 'remainingPiasters': 431000}], 'receivablesPiasters': 410000, 'payablesPiasters': 431000});
      if (p.startsWith('/loyalty/phone/')) return _j({'totalPiasters': 812550, 'tier': {'name': 'فضي'}, 'nextTier': {'name': 'ذهبي'}, 'toNextPiasters': 187450, 'hasReset': false});
      if (p == '/parties/1') return _j(customer);
      if (p == '/parties/21') return _j(supplier);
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
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();
    await shot('1-customer-statement');

    await show(PartiesScreen(key: UniqueKey(), api: api, kind: 'SUPPLIER'));
    await t.tap(find.byKey(const Key('party-21')));
    await t.pumpAndSettle();
    await shot('2-supplier-statement');

    await show(PartiesScreen(key: UniqueKey(), api: api, kind: 'CUSTOMER'), size: const Size(430, 900));
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();
    await shot('3-customer-statement-phone');
  });
}
