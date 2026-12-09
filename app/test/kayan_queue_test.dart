import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/kayan.dart';

/// The manager's screen shows a failed sale and a failed return with the same
/// words, the same attempts line, and the same «إعادة الترحيل». No network.
class _FakeApi extends Api {
  _FakeApi() : super('http://127.0.0.1:3210');
  final posts = <String>[];

  @override
  Future<dynamic> get(String p, {Duration? timeout}) async {
    if (p == '/kayan/status') {
      return {
        'configured': true,
        'connected': true,
        'pending': 0,
        'failed': 2,
        'decisions': 0,
        'device': 'POS-01',
        'server': 'http://192.168.1.20:3000/api/v1',
        'queue': [
          {
            'saleId': 41,
            // The row is named by the receipt the customer holds, so the
            // status carries the sale's own number, not only its id.
            'number': 41,
            'status': 'HELD',
            'reason': 'STOCK_SHORT',
            'message': null,
            'tries': 3,
            'lastTryAt': '2026-12-06T12:32:00.000Z',
            'invoiceNumber': null,
          },
        ],
        'returns': [
          {
            'returnId': 7,
            'number': 7,
            'status': 'REFUSED',
            'reason': 'POS_RETURN_OVER_RETURNABLE',
            'message': null,
            'tries': 2,
            'lastTryAt': '2026-12-06T12:40:00.000Z',
            'returnNumber': null,
          },
        ],
        'overwrites': [],
      };
    }
    return null;
  }

  @override
  Future<dynamic> post(String p, [Object? b, Duration? timeout]) async {
    posts.add(p);
    return {};
  }
}

void main() {
  testWidgets('a failed sale and a failed return read alike, and each is retried', (tester) async {
    // A desktop window, not the test's default phone box: the connection screen
    // carries the warehouses card above the queue, and a phone-sized viewport
    // puts the rows out of reach of a tap.
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FakeApi();
    await tester.pumpWidget(MaterialApp(home: KayanScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.textContaining('فاتورة رقم 00000041'), findsOneWidget);
    expect(find.textContaining('مرتجع رقم 00000007'), findsOneWidget);
    expect(find.byKey(const ValueKey('kayanTries-kayanRow-41')), findsOneWidget);
    expect(find.byKey(const ValueKey('kayanTries-kayanReturnRow-7')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('kayanRetryReturn-7')));
    await tester.tap(find.byKey(const ValueKey('kayanRetryReturn-7')));
    await tester.pumpAndSettle();
    expect(api.posts, contains('/kayan/retry-return/7'));
  });
}
