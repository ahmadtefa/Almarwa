import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/items.dart';
import 'package:almarwa_lite/screens/stock.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:almarwa_lite/screens/users.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:almarwa_lite/screens/shift.dart';
import 'package:almarwa_lite/screens/expenses.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:almarwa_lite/scroll_area.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Object _data(String p) {
  if (p == '/settings') return {'shopName': 'محل النور للبقالة والعطارة', 'receiptFooter': 'شكرا', 'maxDiscountPct': '10', 'shopAddress': 'شارع الجمهورية - مدينة نصر - القاهرة', 'shopPhone': '01000000000', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1'};
  if (p == '/settings/logo') return {'data': null};
  if (p == '/license') return {'mode': 'trial', 'daysLeft': 10, 'machineId': 'ABCD-EFGH-IJKL-MNOP-QRST'};
  if (p.startsWith('/items')) return [for (var i = 1; i < 6; i++) {'id': i, 'name': 'صنف طويل الاسم رقم $i للتجربة', 'barcode': '622000000000$i', 'pricePiasters': 12550, 'costPiasters': 9000, 'unitType': i == 2 ? 'WEIGHT' : 'PIECE', 'stock': 40, 'minStock': 5, 'active': true, 'categoryId': 1, 'units': []}];
  if (p.startsWith('/users')) return [{'id': 1, 'username': 'admin', 'name': 'صاحب المحل', 'role': 'OWNER', 'active': true, 'job': null, 'permissions': []}, {'id': 2, 'username': 'cashier1', 'name': 'كاشير الصباح', 'role': 'CASHIER', 'active': true, 'job': 'cashier', 'permissions': []}];
  if (p.startsWith('/reports')) return {'rows': [{'day': '2026-11-30', 'count': 3, 'grossPiasters': 12500, 'cashPiasters': 10000, 'cardPiasters': 2500, 'discountPiasters': 0, 'returnsPiasters': 0, 'netPiasters': 12500, 'profitPiasters': 3000, 'expensesPiasters': 0, 'profitAfterExpensesPiasters': 3000}], 'totals': {for (final k in ['count', 'grossPiasters', 'cashPiasters', 'cardPiasters', 'discountPiasters', 'returnsPiasters', 'netPiasters', 'profitPiasters', 'expensesPiasters', 'profitAfterExpensesPiasters']) k: 0}};
  if (p == '/expenses') return {'rows': [], 'totalPiasters': 0, 'byCategory': [], 'byMonth': []};
  if (p == '/shift') return {'id': 1, 'floatPiasters': 5000, 'openedAt': '2026-11-30T08:00:00.000Z', 'status': 'OPEN'};
  if (p == '/shift/summary') return {'expectedPiasters': 15000, 'floatPiasters': 5000, 'cashSalesPiasters': 10000, 'cardSalesPiasters': 2000, 'creditSalesPiasters': 500, 'cashRefundsPiasters': 100, 'drawerExpensesPiasters': 200, 'customerSupplierCashPiasters': 300, 'salesCount': 3, 'salesTotalPiasters': 12500};
  return [];
}

void main() {
  final screens = <String, Widget Function(Api)>{
    'items': (a) => ItemsScreen(api: a),
    'stock': (a) => StockScreen(api: a),
    'reports': (a) => ReportsScreen(api: a),
    'users': (a) => UsersScreen(api: a),
    'settings': (a) => SettingsScreen(api: a),
    'shift': (a) => ShiftScreen(api: a),
    'expenses': (a) => ExpensesScreen(api: a),
    'parties': (a) => PartiesScreen(api: a),
  };
  for (final e in screens.entries) {
    testWidgets('${e.key} fits a 360 px phone with no overflow', (t) async {
      SharedPreferences.setMockInitialValues({});
      t.view.physicalSize = const Size(360, 740); t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final api = Api('http://x', client: MockClient((r) async => _j(_data(r.url.path))))..token = 't'..role = 'OWNER';
      await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: MinSizeScroll(child: e.value(api)))));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
