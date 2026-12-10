// Every small grey sentence on a screen must be readable: 4.5:1 against the surface it sits on, the WCAG AA floor.
// This renders the real screens and measures the colour the text actually carries, so a lighter tone cannot slip back in.
import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/cashier.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'contrast_test.dart' show ratio;

http.Response _j(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

Color _colourOf(WidgetTester t, String text) => t.widget<Text>(find.text(text)).style!.color!;

void main() {
  for (final b in Brightness.values) {
    testWidgets('the small hints on the till are readable ($b)', (t) async {
      SharedPreferences.setMockInitialValues({});
      final api = Api('http://192.168.1.5:3100', client: MockClient((r) async {
        if (r.url.path == '/settings') return _j({'shopName': 'المحل', 'receiptFooter': 'شكرا'});
        return _j([]);
      }))..token = 't';
      final theme = buildTheme(b);
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: theme,
        home: Scaffold(body: CashierScreen(api: api)),
      ));
      await t.pumpAndSettle();
      final bg = theme.colorScheme.surface;
      for (final s in ['الفاتورة فاضية', 'امسح باركود صنف للبدء']) {
        expect(ratio(_colourOf(t, s), bg), greaterThanOrEqualTo(4.5), reason: '«$s» على الخلفية');
      }
      final hint = t.widget<Text>(find.byKey(const Key('addHint')));
      expect(ratio(hint.style!.color!, bg), greaterThanOrEqualTo(4.5), reason: 'تلميح الإضافة');
    });
  }
}
