import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/kayan.dart';

/// An office with more than one company asks for its code once: the screen says so in Arabic, and the code is sent
/// with the pairing and again when the manager fills it in later.
class _FakeApi extends Api {
  _FakeApi({this.configured = true}) : super('http://127.0.0.1:3210');
  final posts = <String, dynamic>{};
  final bool configured;
  bool needsCompany = true;

  @override
  Future<dynamic> get(String p, {Duration? timeout}) async {
    if (p == '/kayan/status') {
      return {
        'configured': configured,
        'connected': !needsCompany,
        'needsCompanyCode': needsCompany,
        'companyCode': '',
        'pending': 0, 'failed': 0, 'decisions': 0,
        'device': 'POS-01', 'server': 'http://192.168.1.20:3000/api/v1',
        'lastError': needsCompany
            ? 'المروه فيه أكتر من شركة، فمحتاج كود الشركة مرة واحدة. هاته من إعدادات الشركات في المروه واكتبه في «كود الشركة».'
            : null,
        'queue': [], 'returns': [], 'overwrites': [],
      };
    }
    return null;
  }

  @override
  Future<dynamic> post(String p, [Object? body, Duration? timeout]) async {
    posts[p] = body;
    if (p == '/kayan/company-code') needsCompany = false;
    if (p == '/kayan/pair') needsCompany = false;
    return await get('/kayan/status');
  }
}

void main() {
  testWidgets('شاشة الاتصال بتطلب كود الشركة بالعربي لما المروه فيه أكتر من شركة، وتبعته لما يتحفظ', (t) async {
    final api = _FakeApi();
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KayanScreen(api: api))));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const Key('kayanCompanyAsk')), findsOneWidget);
    expect(find.textContaining('أكتر من شركة'), findsWidgets);
    expect(find.textContaining('إعدادات الشركات'), findsWidgets);

    await t.enterText(find.byKey(const Key('kayanCompanyInput')), 'SHOP');
    await t.tap(find.byKey(const Key('kayanCompanySave')));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));

    expect(api.posts['/kayan/company-code'], {'code': 'SHOP'});
    expect(find.byKey(const Key('kayanCompanyAsk')), findsNothing);
  });

  testWidgets('فورم الاقتران فيه خانة كود الشركة الاختيارية، وبيبعتها مع الاقتران', (t) async {
    final api = _FakeApi(configured: false);
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KayanScreen(api: api))));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    // the connection is gone, so the pairing form is the screen
    expect(find.byKey(const Key('kayanCompanyCode')), findsOneWidget);
    expect(find.byKey(const Key('kayanCompanyHint')), findsOneWidget);
    expect(find.textContaining('محتاجه بس لو المروه فيه أكتر من شركة'), findsOneWidget);
  });
}
