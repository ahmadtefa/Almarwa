import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/kayan_alerts.dart';

/// The till's alert centre: what the office is sending to its warehouse, and
/// nothing to press. The receipt is approved in the office by a manager
/// (owner decision, 1068 v5 3.2 and 3.4).
class _FakeApi extends Api {
  _FakeApi({this.offline = false, this.localNotes = const {}}) : super('http://unused');
  final bool offline;
  /// What /kayan/state carries in `notices`: the till's own notes (5.7, 5.8).
  final Map<String, dynamic> localNotes;
  @override
  Future<dynamic> get(String p, {Duration? timeout}) async {
    if (p == '/kayan/state') {
      return {'configured': true, 'connected': true, 'notices': localNotes};
    }
    if (p == '/kayan/notices') {
      return {
        'warehouseId': 'w-shop',
        'stale': offline,
        'notices': [
          {
            'id': 'n1', 'state': 'WAITING', 'documentNumber': 'ST-0001',
            'bodyAr': 'تحويل ST-0001 من مخزن الفرع لمخزن المحل، مستني اعتماد الاستلام.',
            'lines': [{'code': 'B', 'nameAr': 'شاي معلب 250 جم', 'quantity': '10.0000'}],
          },
          {
            'id': 'n2', 'state': 'CANCELLED', 'documentNumber': 'ST-0002',
            'messageAr': 'المشكلة: التحويل ST-0002 اتلغى في المروه قبل الاعتماد، ومفيش حاجة تتعتمد.',
            'lines': [],
          },
        ],
      };
    }
    return null;
  }
}

void main() {
  testWidgets('the alert centre shows each transfer state and its lines, with nothing to approve', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FakeApi();
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => Scaffold(
      body: Center(child: ElevatedButton(onPressed: () => showKayanAlerts(ctx, api), child: const Text('افتح'))),
    ))));
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();

    expect(find.text('مستني استلام'), findsOneWidget);
    expect(find.text('ملغي'), findsOneWidget);
    expect(find.textContaining('شاي معلب 250 جم'), findsOneWidget);
    expect(find.textContaining('اتلغى في المروه قبل الاعتماد'), findsOneWidget);
    // Read only: no door to approve or reject from the till.
    expect(find.widgetWithText(FilledButton, 'اعتماد'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'رفض'), findsNothing);
    expect(find.textContaining('الاعتماد بيتم في المروه'), findsOneWidget);
  });

  testWidgets('an unreachable office shows the last copy and says so', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FakeApi(offline: true);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => Scaffold(
      body: Center(child: ElevatedButton(onPressed: () => showKayanAlerts(ctx, api), child: const Text('افتح'))),
    ))));
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
    expect(find.textContaining('آخر نسخة من المروه'), findsOneWidget);
  });

  testWidgets('the customer copy being older than 24 hours is a note here, not a lock (5.8)', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _FakeApi(localNotes: {'customersStale': true, 'refreshFailed': true});
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => Scaffold(
      body: Center(child: ElevatedButton(onPressed: () => showKayanAlerts(ctx, api), child: const Text('افتح'))),
    ))));
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
    // 409 row 165's own words, and the read failing is said plainly
    expect(find.textContaining('بيانات العملاء قديمة.'), findsOneWidget);
    expect(find.textContaining('المزامنة عند الاتصال.'), findsOneWidget);
    expect(find.textContaining('النسخة المحلية هي اللي شغالة'), findsOneWidget);
    // still no door to approve anything from the till
    expect(find.widgetWithText(FilledButton, 'اعتماد'), findsNothing);
  });
}
