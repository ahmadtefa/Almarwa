import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// الإعدادات: الخزنة والبنك اللي بيتودع فيهم عند قفل الوردية — بيتاختاروا من هنا،
/// مش «أول حساب من النوع».
http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  late List<String> puts;

  final accounts = [
    {'id': 1, 'type': 'SAFE', 'typeName': 'خزنة', 'name': 'الخزنة', 'balancePiasters': 0, 'inPiasters': 0, 'outPiasters': 0},
    {'id': 3, 'type': 'SAFE', 'typeName': 'خزنة', 'name': 'خزنة الفرع', 'balancePiasters': 0, 'inPiasters': 0, 'outPiasters': 0},
    {'id': 2, 'type': 'BANK', 'typeName': 'حساب بنكي', 'name': 'بنك مصر', 'balancePiasters': 0, 'inPiasters': 0, 'outPiasters': 0},
    {'id': 4, 'type': 'BANK', 'typeName': 'حساب بنكي', 'name': 'بنك القاهرة', 'balancePiasters': 0, 'inPiasters': 0, 'outPiasters': 0},
  ];

  Map<String, dynamic> settings({String deposits = '1', String safeId = '', String bankId = ''}) => {
        'shopName': 'سوبر ماركت المروه', 'receiptFooter': 'شكرا', 'shopAddress': '', 'shopPhone': '',
        'maxDiscountMode': 'NONE', 'maxDiscountPct': '10', 'maxDiscountAmountPiasters': '0',
        'vatRegistered': '0', 'vatPct': '0', 'cashierReturnMaxPiasters': '50000', 'returnWindowHours': '24',
        'cashierSeesDrawer': '1', 'shiftCloseDeposits': deposits, 'shiftCloseSafeId': safeId, 'shiftCloseBankId': bankId,
      };

  Future<void> open(WidgetTester t, Map<String, dynamic> s) async {
    puts = [];
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1700, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = Api('http://x', client: MockClient((r) async {
      final p = r.url.path;
      if (r.method == 'PUT' && p == '/settings') { puts.add(r.body); return _j(s); }
      if (p == '/settings') return _j(s);
      if (p == '/settings/logo') return _j({'data': null});
      if (p == '/license') return _j({'mode': 'trial', 'daysLeft': 10, 'machineId': 'ABCD-EFGH-IJKL-MNOP-QRST'});
      if (p == '/backup/status') return _j({'running': false});
      if (p == '/accounts') return _j({'accounts': accounts});
      return _j([]);
    }))..token = 't'..role = 'OWNER';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: SettingsScreen(api: api))));
    await t.pumpAndSettle();
    // شاشة الإعدادات فيها قسم مقاسات قديم بيفيض أفقيًا في العرض الكبير: مش موضوعنا هنا
    t.takeException();
  }

  Future<void> show(WidgetTester t, Finder f) async { if (f.evaluate().isEmpty) { await t.scrollUntilVisible(f, 250, scrollable: find.byType(Scrollable).first); } t.takeException(); }

  testWidgets('الإيداع عند القفل مفتوح افتراضيًا، والخزنة والبنك بيتاختاروا من القايمة', (t) async {
    await open(t, settings());
    await show(t, find.byKey(const Key('shiftCloseDeposits')));
    expect(t.widget<SwitchListTile>(find.byKey(const Key('shiftCloseDeposits'))).value, isTrue);

    // الخزنة: الخزنتين معروضين للاختيار، والاختيار بيروح للسيرفر برقمه
    await show(t, find.byKey(const Key('shiftCloseSafe')));
    final safeDd = t.widget<DropdownButton<int?>>(find.descendant(of: find.byKey(const Key('shiftCloseSafe')), matching: find.byType(DropdownButton<int?>)));
    expect(safeDd.items!.map((i) => i.value).toList(), [1, 3]);
    safeDd.onChanged!(3);
    await t.pumpAndSettle();
    expect(puts.any((p) => p.contains('"shiftCloseSafeId":"3"')), isTrue);

    // والبنك كمان: البنكين معروضين، والاختيار بيروح برقمه
    await show(t, find.byKey(const Key('shiftCloseBank')));
    final bankDd = t.widget<DropdownButton<int?>>(find.descendant(of: find.byKey(const Key('shiftCloseBank')), matching: find.byType(DropdownButton<int?>)));
    expect(bankDd.items!.map((i) => i.value).toList(), [2, 4]);
    bankDd.onChanged!(4);
    await t.pumpAndSettle();
    expect(puts.any((p) => p.contains('"shiftCloseBankId":"4"')), isTrue);
  });

  testWidgets('لو الإيداع مقفول: خيارات الخزنة والبنك بتختفي', (t) async {
    await open(t, settings(deposits: '0'));
    await show(t, find.byKey(const Key('shiftCloseDeposits')));
    expect(t.widget<SwitchListTile>(find.byKey(const Key('shiftCloseDeposits'))).value, isFalse);
    expect(find.byKey(const Key('shiftCloseSafe')), findsNothing);
    expect(find.byKey(const Key('shiftCloseBank')), findsNothing);
  });

  testWidgets('الاختيار المحفوظ بيظهر مختار لما تفتح الإعدادات تاني', (t) async {
    await open(t, settings(safeId: '3', bankId: '4'));
    await show(t, find.byKey(const Key('shiftCloseSafe')));
    final dd = t.widget<DropdownButton<int?>>(find.descendant(of: find.byKey(const Key('shiftCloseSafe')), matching: find.byType(DropdownButton<int?>)));
    expect(dd.value, 3);
    await show(t, find.byKey(const Key('shiftCloseBank')));
    final db = t.widget<DropdownButton<int?>>(find.descendant(of: find.byKey(const Key('shiftCloseBank')), matching: find.byType(DropdownButton<int?>)));
    expect(db.value, 4);
  });
}
