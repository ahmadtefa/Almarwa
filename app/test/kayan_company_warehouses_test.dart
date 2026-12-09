import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/kayan.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The company's warehouses are a read-only view, and only when the office says this device's user may see them.
/// Nothing here picks a warehouse, transfers between them or sells on one: the till sells from its own.
class _FakeApi extends Api {
  _FakeApi({required this.see}) : super('http://127.0.0.1:3210');
  final bool see;

  @override
  Future<dynamic> get(String p, {Duration? timeout}) async {
    if (p == '/kayan/status') {
      return {
        'configured': true, 'connected': true, 'needsCompanyCode': false, 'companyCode': '',
        'canSeeWarehouses': see,
        'pending': 0, 'failed': 0, 'decisions': 0, 'device': 'POS-01',
        'server': 'http://192.168.1.20:3000/api/v1', 'lastError': null,
        'queue': [], 'returns': [], 'overwrites': [],
      };
    }
    if (p == '/kayan/warehouses') {
      return [
        {'id': 'w-1', 'code': 'MAIN', 'nameAr': 'المخزن الرئيسي', 'isShop': false, 'isActive': true},
        {'id': 'w-2', 'code': 'SHOP', 'nameAr': 'مخزن المحل', 'isShop': true, 'isActive': true},
      ];
    }
    return null;
  }
}

Future<void> pump(WidgetTester t, _FakeApi api) async {
  t.view.physicalSize = const Size(1280, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: KayanScreen(api: api))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('من غير صلاحية: كارت المخازن مش بيظهر خالص', (t) async {
    await pump(t, _FakeApi(see: false));
    expect(find.text('مخازن الشركة'), findsNothing);
    expect(find.byKey(const Key('kayanWh-w-1')), findsNothing);
    expect(find.byKey(const Key('kayanConnText')), findsOneWidget);
  });

  testWidgets('بصلاحية: الكارت بيعرض المخازن للقراءة بس، ومفيش اختيار ولا تحويل', (t) async {
    await pump(t, _FakeApi(see: true));
    expect(find.text('مخازن الشركة'), findsOneWidget);
    expect(find.byKey(const Key('kayanWh-w-1')), findsOneWidget);
    expect(find.byKey(const Key('kayanWh-w-2')), findsOneWidget);
    expect(find.text('المخزن الرئيسي'), findsOneWidget);
    expect(find.text('مخزن المحل'), findsWidgets);
    // no way to pick a warehouse or move stock from the till
    expect(find.text('المخازن والتحويل'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'تحويل'), findsNothing);
    expect(find.byType(DropdownButton<dynamic>), findsNothing);
    expect(find.byType(DropdownButtonFormField<dynamic>), findsNothing);
  });
}
