// Renders the stores tab when SHOT_DIR is set (not part of normal runs).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/stores.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('the stores tab, with and without the company store', skip: dir == null, (t) async {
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

    Api api() => Api('http://192.168.1.5:3100', client: MockClient((r) async {
          final p = r.url.path;
          if (p == '/kayan/own-store') return _j({'id': 'w-shop', 'code': 'SHOP', 'name': 'مخزن المحل'});
          if (p == '/kayan/company-stores') return _j({
                'can': true,
                'stores': [
                  {
                    'id': 'w-main', 'code': 'MAIN', 'name': 'مخزن المروه', 'isActive': true,
                    'lines': [
                      {'code': 'T1', 'name': 'شاي العروسة', 'quantity': 40},
                      {'code': 'S2', 'name': 'سكر ناعم', 'quantity': 7.5},
                      {'code': 'R3', 'name': 'زيت عافية ١ لتر', 'quantity': 18},
                    ],
                  },
                  {
                    'id': 'w-branch', 'code': 'BR', 'name': 'فرع وسط البلد', 'isActive': true,
                    'lines': [{'code': 'T1', 'name': 'شاي العروسة', 'quantity': 6}],
                  },
                ],
              });
          if (p == '/items') return _j([
                {'id': 1, 'name': 'شاي العروسة', 'barcode': '7001', 'unitType': 'PIECE', 'stock': 12},
                {'id': 2, 'name': 'سكر ناعم', 'barcode': '7002', 'unitType': 'PIECE', 'stock': 60},
                {'id': 3, 'name': 'زيت عافية ١ لتر', 'barcode': '7003', 'unitType': 'PIECE', 'stock': 4},
              ]);
          return _j([]);
        }));

    final key = GlobalKey();
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});

    Future<void> show(Api a) async {
      await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(Brightness.light),
        home: Scaffold(appBar: AppBar(title: const Text('المروه لايت')), body: StoresScreen(key: ValueKey(a.perms.join('-')), api: a)),
      )));
      await t.pumpAndSettle();
    }

    Future<void> shot(String n) async {
      await t.runAsync(() async {
        final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await b.toImage();
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!;
        File('$dir/$n.png').writeAsBytesSync(bytes.buffer.asUint8List());
      });
    }

    await show(api());
    await shot('lite-stores-1-own-only');

    final withPerm = api()..perms = const ['sell', 'company_stores'];
    await show(withPerm);
    await shot('lite-stores-2-company-tab');
    await t.tap(find.text('مخزن المروه'));
    await t.pumpAndSettle();
    await shot('lite-stores-3-company-balances');
  });
}
