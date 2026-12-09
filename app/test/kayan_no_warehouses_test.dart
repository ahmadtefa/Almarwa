import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/kayan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The till sells from its own warehouse, which KAYAN gives it at pairing. Nothing on the connection screen lists or
/// picks KAYAN's warehouses, so the two stocks can never be mixed on the till.
class _FakeApi extends Api {
  _FakeApi() : super('http://127.0.0.1:3210');

  @override
  Future<dynamic> get(String p, {Duration? timeout}) async {
    if (p == '/kayan/status') {
      return {
        'configured': true, 'connected': true, 'needsCompanyCode': false, 'companyCode': '',
        'pending': 0, 'failed': 0, 'decisions': 0, 'device': 'POS-01',
        'server': 'http://192.168.1.20:3000/api/v1', 'lastError': null,
        'queue': [], 'returns': [], 'overwrites': [],
      };
    }
    return null;
  }
}

void main() {
  testWidgets('شاشة الاتصال بالمروه مفيهاش قايمة مخازن ولا تحويل بين مخازن', (t) async {
    t.view.physicalSize = const Size(1280, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KayanScreen(api: _FakeApi()))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('kayanWarehouses')), findsNothing);
    expect(find.text('المخازن والتحويل'), findsNothing);
    expect(find.textContaining('مخازن المروه'), findsNothing);
    // the connection and the queue are still there
    expect(find.byKey(const Key('kayanConnText')), findsOneWidget);
    expect(find.byKey(const Key('kayanSyncNow')), findsOneWidget);
  });
}
