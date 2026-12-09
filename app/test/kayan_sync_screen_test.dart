import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/kayan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The till keeps the office in step by itself; the manager's screen shows the whole reconcile button, every
/// operation that is still waiting with its date and its receipt, and the log of what was sent and what became of it.
class _FakeApi extends Api {
  _FakeApi() : super('http://127.0.0.1:3210');
  final posts = <String>[];

  @override
  Future<dynamic> get(String p, {Duration? timeout}) async {
    if (p == '/kayan/status') {
      return {
        'configured': true, 'connected': true, 'needsCompanyCode': false, 'companyCode': '',
        'canSeeWarehouses': false, 'pending': 0, 'failed': 1, 'decisions': 0,
        'device': 'POS-01', 'server': 'http://192.168.1.20:3000/api/v1', 'lastError': null,
        'lastSync': '2026-12-09T14:10:00', 'lastTryAt': '2026-12-09T14:12:00',
        'queue': [
          {'saleId': 7, 'number': 58, 'at': '2026-12-09T14:12:57', 'status': 'REFUSED', 'reason': 'STOCK_SHORT',
            'message': 'المخزون في المروه مش كافي.', 'tries': 3, 'lastTryAt': '2026-12-09T14:13:00', 'invoiceNumber': null},
        ],
        'returns': [],
        'overwrites': [],
        'log': [
          {'kind': 'sale', 'ref': '58', 'status': 'ok', 'reason': null, 'message': null, 'at': '2026-12-09T14:12:58'},
          {'kind': 'sale', 'ref': '59', 'status': 'failed', 'reason': 'STOCK_SHORT', 'message': 'المخزون في المروه مش كافي.', 'at': '2026-12-09T14:13:10'},
          {'kind': 'conn', 'ref': null, 'status': 'failed', 'reason': null, 'message': 'مفيش اتصال بالمروه: fetch failed', 'at': '2026-12-09T14:14:00'},
          {'kind': 'full', 'ref': null, 'status': 'ok', 'reason': null, 'message': 'مزامنة كاملة.', 'at': '2026-12-09T14:15:00'},
        ],
      };
    }
    if (p == '/kayan/warehouses') return <dynamic>[];
    return null;
  }

  @override
  Future<dynamic> post(String p, [Object? body, Duration? timeout]) async {
    posts.add(p);
    return {'configured': true};
  }
}

Future<void> pump(WidgetTester t, _FakeApi api) async {
  t.view.physicalSize = const Size(1280, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KayanScreen(api: api))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('زرار «مزامنة كاملة» بيطلب المزامنة الكاملة من السيرفر', (t) async {
    final api = _FakeApi();
    await pump(t, api);
    expect(find.byKey(const Key('kayanFullSync')), findsOneWidget);
    await t.tap(find.byKey(const Key('kayanFullSync')));
    await t.pumpAndSettle();
    expect(api.posts, contains('/kayan/full-sync'));
  });

  testWidgets('الصف المرفوض بيبان برقم فاتورته الثمانية وبتاريخه وسبب المروه', (t) async {
    await pump(t, _FakeApi());
    expect(find.textContaining('00000058'), findsWidgets);
    expect(find.textContaining('09/12'), findsWidgets);
    expect(find.textContaining('المخزون في المروه مش كافي'), findsWidgets);
  });

  testWidgets('سجل العمليات بيعرض نجحت واتبعتت وفشلت وسبب المروه', (t) async {
    await pump(t, _FakeApi());
    expect(find.text('سجل العمليات'), findsOneWidget);
    expect(find.textContaining('فاتورة رقم 00000058 · نجحت'), findsOneWidget);
    expect(find.textContaining('فاتورة رقم 00000059 · فشلت'), findsOneWidget);
    expect(find.textContaining('الاتصال · فشلت'), findsOneWidget);
    expect(find.textContaining('مزامنة كاملة · نجحت'), findsOneWidget);
  });
}
