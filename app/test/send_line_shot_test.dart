// Renders the till's send line for review when SHOT_DIR is set (not part of normal runs).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/shell.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

/// The office is paired and reachable, with three invoices still waiting.
Future<http.Response> _handle(http.Request r) async {
  final p = r.url.path;
  if (p == '/kayan/state') {
    return _j({
      'configured': true,
      'connected': false,
      'pending': 3,
      'failed': 0,
      'decisions': 0,
      'lastSync': '2026-12-10T08:40:00',
      'serverVersion': '1.4.0',
      'minClientVersion': '1.4.0',
    });
  }
  // The office is paired but not answering the send: the line has to say so.
  // The office does not answer at all: no connection, the reason the cashier sees.
  if (p == '/kayan/sync') throw const SocketException('connection refused');
  if (p == '/data-version') return _j({'version': 42});
  if (p == '/activities') return _j({'activities': [{'id': 1, 'name': 'المحل'}], 'current': 1, 'multiple': false});
  if (p == '/license') return _j({'mode': 'licensed'});
  if (p == '/profile/photo') return _j({'data': null});
  if (p == '/settings') {
    return _j({
      'shopName': 'سوبر ماركت المروه',
      'receiptFooter': 'شكراً لزيارتكم',
      'maxDiscountPct': '10',
      'shopAddress': 'شارع الجمهورية - ملوي',
      'shopPhone': '01001234567',
      'cashierReturnMaxPiasters': '50000',
      'returnWindowHours': '24',
      'cashierSeesDrawer': '1',
      'drawerAutoOpen': '0',
      'minMarginPct': '10',
      'drawerPrinter': '',
      'vatPct': '0',
    });
  }
  if (p == '/settings/logo') return _j({'data': null});
  if (p == '/alerts') return _j({'count': 0});
  return _j([]);
}

Future<void> _shoot(WidgetTester t, GlobalKey key, String name) async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('${Platform.environment['SHOT_DIR']}/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  final dir = Platform.environment['SHOT_DIR'];

  testWidgets('send line: a send the office did not answer', skip: dir == null, (t) async {
    final loader = FontLoader('IBMPlexSansArabic');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final f = File('assets/fonts/IBMPlexSansArabic-$w.ttf');
      if (f.existsSync()) loader.addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
    }
    await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'] ?? '';
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.view(
            File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer,
          ))))
        .load();

    // The attempt a previous run left on this till: the office refused it.
    SharedPreferences.setMockInitialValues({
      'lastSendAttempt': jsonEncode({
        'at': '2026-12-10T09:05:00.000',
        'ok': false,
        'reason': 'المكتب رفض الفاتورة: الصنف مش في مخزن الفرع',
      }),
    });

    final api = Api('http://192.168.1.5:3100', client: MockClient(_handle));
    final old = FlutterError.onError;
    FlutterError.onError = (d) {
      if (!'${d.exception}'.contains('overflowed')) old?.call(d);
    };
    addTearDown(() => FlutterError.onError = old);

    // A phone-shaped window: the send line runs the full width under the header.
    t.view.physicalSize = const Size(900, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    final key = GlobalKey();
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: RepaintBoundary(key: key, child: Shell(api: api, onLogout: () {})),
    ));
    await t.pumpAndSettle();

    final line = t.widget<Text>(find.byKey(const Key('lastSendAttempt')).first).data!;
    expect(line, contains('فشلت'));
    expect(line, isNot(contains('لسه ماحصلتش')));

    // and it is written down on this till, so reopening the program keeps it
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('lastSendAttempt');
    expect(saved, isNotNull);
    expect(jsonDecode(saved!), containsPair('ok', false));

    await _shoot(t, key, 'lite-last-send-attempt-refused-ar');
  });
}
