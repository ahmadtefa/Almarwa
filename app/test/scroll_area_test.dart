import 'package:almarwa_lite/scroll_area.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(Widget child) => MaterialApp(scrollBehavior: const AllDragScroll(), home: Scaffold(body: child));

  testWidgets('small window: screen keeps its size and scrolls both ways, nothing cut off or overflowing', (t) async {
    t.view.physicalSize = const Size(600, 400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(const MinSizeScroll(child: Stack(children: [
      Positioned(left: 0, top: 0, child: Text('top-left', key: Key('tl'))),
      Positioned(right: 0, bottom: 0, child: Text('bottom-right', key: Key('br'))),
    ]))));
    // bottom-right is outside the window until scrolled
    expect(t.getBottomRight(find.byKey(const Key('br'))).dx > 600, isTrue);
    await t.dragFrom(const Offset(300, 200), const Offset(-400, 0), kind: PointerDeviceKind.mouse); // mouse drag works
    await t.pumpAndSettle();
    await t.dragFrom(const Offset(300, 200), const Offset(0, -300), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(t.getBottomRight(find.byKey(const Key('br'))).dx <= 600, isTrue);
    expect(t.getBottomRight(find.byKey(const Key('br'))).dy <= 400, isTrue);
  });

  testWidgets('big window: no wrapper at all (screen unchanged)', (t) async {
    t.view.physicalSize = const Size(1280, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(const MinSizeScroll(child: Text('x'))));
    expect(find.byType(SingleChildScrollView), findsNothing);
  });

  testWidgets('wide table: sideways bar, last column reachable by mouse drag', (t) async {
    t.view.physicalSize = const Size(500, 400); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(HScroll(child: Row(children: [for (var i = 0; i < 12; i++) SizedBox(width: 120, child: Text('c$i', key: Key('c$i')))]))));
    expect(find.byType(Scrollbar), findsOneWidget);
    final far = t.getTopRight(find.byKey(const Key('c11'))).dx;
    expect(far > 500, isTrue);
    await t.drag(find.byKey(const Key('c0')), const Offset(-1200, 0), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(t.getTopRight(find.byKey(const Key('c11'))).dx <= 500, isTrue);
  });

  testWidgets('dialog with long content scrolls instead of overflowing', (t) async {
    t.view.physicalSize = const Size(600, 300); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
    await t.pumpWidget(host(Builder(builder: (c) => TextButton(onPressed: () => showDialog(context: c, builder: (_) => AlertDialog(scrollable: true, content: Column(children: [for (var i = 0; i < 30; i++) Text('line $i')]))), child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
