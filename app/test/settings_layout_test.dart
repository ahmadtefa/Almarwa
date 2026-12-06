import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Object _data(String p) {
  if (p == '/settings') return {'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكرا', 'maxDiscountMode': 'PCT', 'maxDiscountPct': '10', 'maxDiscountAmountPiasters': '0', 'vatRegistered': '0', 'vatPct': '0', 'shopAddress': 'شارع الجمهورية', 'shopPhone': '01001234567', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24', 'cashierSeesDrawer': '1'};
  if (p == '/settings/logo') return {'data': null};
  if (p == '/license') return {'mode': 'trial', 'daysLeft': 10, 'machineId': 'ABCD-EFGH-IJKL-MNOP-QRST'};
  return [];
}

void main() {
  testWidgets('Settings: each label is written above its field, with room between fields', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1366, 1400); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async => _j(_data(r.url.path))))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SettingsScreen(api: api))));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);

    for (final label in ['اسم المحل (يظهر على الإيصال)', 'العنوان (يظهر على الإيصال)', 'نسبة أقصى خصم %']) {
      final text = find.text(label);
      expect(text, findsOneWidget, reason: label);
    }
    final labelBox = t.getRect(find.text('اسم المحل (يظهر على الإيصال)'));
    final fieldBox = t.getRect(find.byKey(const Key('shopName')));
    expect(labelBox.bottom, lessThanOrEqualTo(fieldBox.top), reason: 'the label sits above the field, not on its border');
    final next = t.getRect(find.text('العنوان (يظهر على الإيصال)'));
    expect(next.top - fieldBox.bottom, greaterThanOrEqualTo(8), reason: 'fields have space between them');
  });

  testWidgets('Settings: الطباعة اتنقلت لقايمة «الطباعة»، مفيش اختيار طابعة هنا', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1366, 1400); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async => _j(_data(r.url.path))))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SettingsScreen(api: api))));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('printingMoved')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('printingMoved')), findsOneWidget);
    expect(find.textContaining('قايمة «الطباعة»'), findsOneWidget);
    expect(find.byKey(const Key('printerPick')), findsNothing);
    expect(find.byKey(const Key('labelPrinterPick')), findsNothing);
    expect(t.takeException(), isNull);
  });
}
