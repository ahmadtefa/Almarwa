import 'dart:io';
import 'dart:ui' as ui;
import 'package:almarwa_lite/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'old_theme.dart';

Widget form() => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
  title: const Text('تعديل صنف'),
  content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
    const SizedBox(height: 6),
    const TextField(decoration: InputDecoration(labelText: 'الاسم')),
    const SizedBox(height: 14),
    const TextField(decoration: InputDecoration(labelText: 'الباركود', helperText: '(اختياري - أي طول، حتى 4 أرقام)')),
    const SizedBox(height: 14),
    const TextField(decoration: InputDecoration(labelText: 'سعر الجملة', hintText: '(اختياري)')),
    const SizedBox(height: 14),
    const TextField(decoration: InputDecoration(labelText: 'سعر البيع')),
    CheckboxListTile(value: true, onChanged: (_) {}, title: const Text('بيع بالوزن (السعر للكيلو)'), subtitle: const Text('بيتغيرش بعد الإضافة'), controlAffinity: ListTileControlAffinity.leading),
    CheckboxListTile(value: false, onChanged: (_) {}, title: const Text('له تاريخ صلاحية'), subtitle: const Text('الاستلام هيتطلب التاريخ، والبيع هيتطلب الأقرب انتهاء الأول.'), controlAffinity: ListTileControlAffinity.leading),
  ]))),
  actions: [TextButton(onPressed: () {}, child: const Text('إلغاء')), FilledButton(onPressed: () {}, child: const Text('حفظ'))],
));

void main() {
  final dir = Platform.environment['SHOT_DIR'];
  testWidgets('contrast before/after', skip: dir == null, (t) async {
    for (final f in ['NotoNaskhArabic-Regular', 'NotoNaskhArabic-Bold']) {}
    // the app's own font files (assets/fonts/IBMPlexSansArabic-*.ttf, the family pubspec.yaml declares), not a stand-in
    final plex = FontLoader('IBMPlexSansArabic');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) { plex.addFont(Future.value(ByteData.view(File('assets/fonts/IBMPlexSansArabic-$w.ttf').readAsBytesSync().buffer))); }
    await plex.load();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(File('/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf').readAsBytesSync().buffer)))).load();
    t.view.physicalSize = const Size(560, 760); t.view.devicePixelRatio = 1;
    final key = GlobalKey();
    for (final c in [('before', buildOldTheme(Brightness.light)), ('after', buildTheme(Brightness.light)), ('after-dark', buildTheme(Brightness.dark))]) {
      await t.pumpWidget(const SizedBox()); await t.pumpAndSettle();
      await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(theme: c.$2, debugShowCheckedModeBanner: false, home: Scaffold(body: Builder(builder: (_) => form())))));
      await t.pumpAndSettle(const Duration(seconds: 1));
      await t.runAsync(() async {
        final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await b.toImage(pixelRatio: 1.5);
        final d = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/c-${c.$1}.png').writeAsBytesSync(d!.buffer.asUint8List());
      });
    }
  });
}
