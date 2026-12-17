import 'dart:io';
import 'dart:ui' as ui;
import 'package:almarwa_lite/camera_scan_api.dart';
import 'package:almarwa_lite/camera_scan_page.dart';
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// لقطات شكل كاميرا البيع: شاشة كاملة، رقم واحد كبير، إغلاق وزرار السلة.
class _Cam implements CameraEngine {
  void Function(String code)? emit;
  @override
  Future<String?> start(void Function(String code) onCode) async { emit = onCode; return null; }
  @override
  Future<void> stop() async {}
  @override
  Widget preview() => Container(decoration: const BoxDecoration(gradient: LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3A3F44), Color(0xFF1B1F24)])));
}

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('camera shots', (t) async {
    if (dir == null) return;
    final reg = ByteData.view(File('assets/fonts/IBMPlexSansArabic-Regular.ttf').readAsBytesSync().buffer);
    final bold = ByteData.view(File('assets/fonts/IBMPlexSansArabic-Bold.ttf').readAsBytesSync().buffer);
    await (FontLoader('IBMPlexSansArabic')..addFont(Future.value(reg))..addFont(Future.value(bold))).load();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(File('/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)))).load();

    t.view.physicalSize = const Size(420, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final cam = _Cam();
    var count = 0;
    final key = GlobalKey();
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false, theme: buildTheme(Brightness.light),
      locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: RepaintBoundary(key: key, child: CameraScanPage(
        makeEngine: () async => cam,
        onCode: (code) async { count++; return null; },
        itemCount: () => count,
        lines: () => const [],
        onQty: (l, q) {},
        onRemove: (l) {},
        money: (p) => '${p ~/ 100}',
      )),
    ));
    await t.pumpAndSettle();
    Future<void> shoot(String name) async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await t.runAsync(() async {
        final img = await b.toImage();
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        img.dispose();
      });
    }
    await shoot('camera-empty');
    // سطر التشخيص: الكاميرا فتحت بس مفيش قراءة، والسبب ظاهر في الركن
    scanDiagnostics.value = const ScanDiagnostics(formats: 'ean_13, ean_8, code_128', attempts: 26, notReady: 4, lastError: 'NotSupportedError');
    await t.pump(const Duration(seconds: 5));
    await shoot('camera-diagnostics');
    // أول قراءة: سطر «اتقرأ بواسطة» بيقول المسار اللي قرا
    scanDiagnostics.value = const ScanDiagnostics(formats: 'ean_13, ean_8, code_128', attempts: 31, reads: 31, reader: 'ZXing (JS)', found: true);
    await t.pump();
    await shoot('camera-read-by-js');
    scanDiagnostics.value = null;
    await t.pump();
    cam.emit!('6223001234567'); await t.pump(const Duration(milliseconds: 60)); await t.pump();
    await shoot('camera-flash');
    cam.emit!('7001234567890'); await t.pump(const Duration(milliseconds: 60)); await t.pump();
    cam.emit!('1112223334445'); await t.pump(const Duration(milliseconds: 60)); await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await shoot('camera-three');
  });
}
