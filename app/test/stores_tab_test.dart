import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/stores.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _j(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

/// A till paired with an office that has one more store, «مخزن المروه».
Api _api({required bool officeAllows}) => Api('http://192.168.1.5:3100', client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/kayan/own-store') return _j({'id': 'w-shop', 'code': 'SHOP', 'name': 'مخزن المحل'});
      if (p == '/kayan/company-stores') {
        if (!officeAllows) return _j({'can': false, 'stores': []});
        return _j({
          'can': true,
          'stores': [
            {
              'id': 'w-main', 'code': 'MAIN', 'name': 'مخزن المروه', 'isActive': true,
              'lines': [
                {'code': 'T1', 'name': 'شاي العروسة', 'quantity': 40},
                {'code': 'S2', 'name': 'سكر ناعم', 'quantity': 7.5},
              ],
            },
          ],
        });
      }
      if (p == '/items') return _j([
        {'id': 1, 'name': 'شاي العروسة', 'barcode': '7001', 'unitType': 'PIECE', 'stock': 12},
      ]);
      return _j([]);
    }));

Future<void> pump(WidgetTester t, Api api) async {
  await t.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildTheme(Brightness.light),
    home: Scaffold(body: StoresScreen(api: api)),
  ));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('من غير الصلاحية: تاب واحد بس، مخزن الجهاز، وأرصدته', (t) async {
    final api = _api(officeAllows: true);
    await pump(t, api);
    expect(find.byKey(const Key('storeTabs')), findsOneWidget);
    expect(find.text('مخزن المحل (مخزني)'), findsOneWidget);
    expect(find.text('مخزن المروه'), findsNothing);
    expect(find.byKey(const Key('storeNote-w-shop')), findsOneWidget);
    expect(find.text('شاي العروسة'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('بصلاحية والمروه سماح: تاب تاني لمخزن المروه، للعرض بس', (t) async {
    final api = _api(officeAllows: true)..perms = const ['sell', 'company_stores'];
    await pump(t, api);
    expect(find.text('مخزن المحل (مخزني)'), findsOneWidget);
    expect(find.text('مخزن المروه'), findsOneWidget);
    await t.tap(find.text('مخزن المروه'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('storeNote-w-main')), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    expect(find.text('7.5'), findsOneWidget);
    // no selling, no picking a store for a sale, no transfer
    expect(find.widgetWithText(FilledButton, 'تحويل'), findsNothing);
    expect(find.byType(DropdownButtonFormField<dynamic>), findsNothing);
  });

  testWidgets('بصلاحية والمروه مش سماح: رسالة بتقول كده، ومفيش تاب زيادة', (t) async {
    final api = _api(officeAllows: false)..perms = const ['sell', 'company_stores'];
    await pump(t, api);
    expect(find.byKey(const Key('storesOfficeNo')), findsOneWidget);
    expect(find.text('مخزن المروه'), findsNothing);
    expect(find.byKey(const Key('storeNote-w-shop')), findsOneWidget);
  });
}
