import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The two settings the owner asked to control himself: whether the shop is
/// registered for VAT, and how far a cashier may discount. Each one has an on and
/// an off state, and the screen must show exactly the fields that state needs.

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  Map<String, dynamic> settings({String mode = 'NONE', String vatRegistered = '0', String vatPct = '0'}) => {
        'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكرا', 'shopAddress': '', 'shopPhone': '',
        'maxDiscountMode': mode, 'maxDiscountPct': '10', 'maxDiscountAmountPiasters': '0',
        'vatRegistered': vatRegistered, 'vatPct': vatPct,
        'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1',
      };

  Object data(String p, Map<String, dynamic> s) {
    if (p == '/settings') return s;
    if (p == '/settings/logo') return {'data': null};
    if (p == '/license') return {'mode': 'trial', 'daysLeft': 10, 'machineId': 'ABCD-EFGH-IJKL-MNOP-QRST'};
    if (p == '/backup/status') return {'running': false};
    return [];
  }

  Future<void> open(WidgetTester t, Map<String, dynamic> s) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1366, 1400); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async => _j(data(r.url.path, s))))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SettingsScreen(api: api))));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> show(WidgetTester t, Finder f) =>
      t.scrollUntilVisible(f, 250, scrollable: find.byType(Scrollable).first);

  testWidgets('VAT off by default: the rate field is there but closed, and says what it does', (t) async {
    await open(t, settings());
    await show(t, find.byKey(const Key('vatRegistered')));
    expect(t.widget<SwitchListTile>(find.byKey(const Key('vatRegistered'))).value, isFalse);
    expect(t.widget<TextField>(find.byKey(const Key('vatPct'))).enabled, isFalse);
    expect(find.text('مسجل في القيمة المضافة'), findsOneWidget);
    expect(find.textContaining('لو مقفول: مفيش ضريبة'), findsOneWidget);
  });

  testWidgets('VAT on: the rate field opens so the owner can type the percentage', (t) async {
    await open(t, settings(vatRegistered: '1', vatPct: '14'));
    await show(t, find.byKey(const Key('vatRegistered')));
    expect(t.widget<SwitchListTile>(find.byKey(const Key('vatRegistered'))).value, isTrue);
    expect(t.widget<TextField>(find.byKey(const Key('vatPct'))).enabled, isTrue);
    expect(find.text('14'), findsOneWidget);
  });

  testWidgets('the discount ceiling: no limit shows no number field, and each mode shows its own', (t) async {
    await open(t, settings(mode: 'NONE'));
    await show(t, find.byKey(const Key('maxDiscountMode')));
    expect(find.byKey(const Key('maxDiscountPct')), findsNothing);
    expect(find.byKey(const Key('maxDiscountAmount')), findsNothing);
    expect(find.textContaining('«بدون حد»: الكاشير يخصم'), findsOneWidget);

    await t.tap(find.text('نسبة'));
    await t.pumpAndSettle();
    await show(t, find.byKey(const Key('maxDiscountPct')));
    expect(find.byKey(const Key('maxDiscountPct')), findsOneWidget);
    expect(find.byKey(const Key('maxDiscountAmount')), findsNothing);

    await t.tap(find.text('مبلغ'));
    await t.pumpAndSettle();
    await show(t, find.byKey(const Key('maxDiscountAmount')));
    expect(find.byKey(const Key('maxDiscountPct')), findsNothing);
    expect(find.byKey(const Key('maxDiscountAmount')), findsOneWidget);
  });

  testWidgets('a shop that saved a percentage before the mode existed still opens on «نسبة»', (t) async {
    await open(t, settings(mode: 'PCT'));
    await show(t, find.byKey(const Key('maxDiscountPct')));
    expect(find.byKey(const Key('maxDiscountPct')), findsOneWidget);
  });
}
