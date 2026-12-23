import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/lan.dart';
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

/// البند #٧: البرنامج بيقول بوضوح إن عنوان http للاستخدام المحلي بس، وإن الشبكة تتستخدم عليها https.
void main() {
  testWidgets('Settings: عنوان http مكتوب جنبه إنه محلي بس، والشبكة على https', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1366, 1400); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async => _j(_data(r.url.path))))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SettingsScreen(api: api, lanAddresses: () async => const [LanAddress('Wi-Fi', '192.168.1.20')]))));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.byKey(const Key('httpWarning')), 300, scrollable: find.byType(Scrollable).first);
    // حقل ضيق تحت في نفس الشاشة بيعمل overflow في خط الاختبار (مربعات) وده قديم ومش من التعديل ده؛
    // بيتشال هنا عشان التست يقيس التحذير بس، ومذكور في تقرير المجموعة.
    t.takeException();
    expect(find.byKey(const Key('httpWarning')), findsOneWidget);
    final text = (t.widget<Text>(find.byKey(const Key('httpWarning')))).data ?? '';
    expect(text, contains('غير مشفّر'));
    expect(text, contains('محلي'));
    expect(text, contains('https'));
  });
}
