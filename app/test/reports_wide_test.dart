import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/reports.dart';
import 'package:almarwa_lite/scroll_area.dart';
import 'package:almarwa_lite/screens/table.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// تقارير بأعمدة كتير على 1366×768: العمود الأخير على الشمال لازم يكون موجود ومقروء.
/// قبل الإصلاح كان بيتقصّ (مفيش سحب أفقي حقيقي ولا شريط باين)، والقاعدة عند أحمد إن أي حاجة
/// مش باينة على الشاشة تعتبر عيب.
http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> _dayRow(String day) => {
      'day': day, 'count': 3, 'grossPiasters': 125000, 'vatPiasters': 0, 'wholesalePiasters': 20000,
      'cashPiasters': 90000, 'cardPiasters': 35000, 'discountPiasters': 500, 'returnsPiasters': 0,
      'netPiasters': 124500, 'profitPiasters': 24000, 'expensesPiasters': 5000, 'profitAfterExpensesPiasters': 19000,
      'collectCashPiasters': 90000, 'collectCardPiasters': 35000,
    };

Api _api() => Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/reports/by-day') {
        return _j({'from': '2026-12-01', 'to': '2026-12-21',
          // 40 يوم: تقرير أطول من الشاشة، زي اللي بيشوفه أحمد آخر الشهر
          'rows': [for (var i = 1; i <= 40; i++) _dayRow('2026-12-${i.toString().padLeft(2, '0')}')],
          'totals': {'count': 18, 'grossPiasters': 750000, 'vatPiasters': 0, 'wholesalePiasters': 120000, 'cashPiasters': 540000,
            'cardPiasters': 210000, 'discountPiasters': 3000, 'returnsPiasters': 0, 'retailPiasters': 630000, 'netPiasters': 747000,
            'profitPiasters': 144000, 'expensesPiasters': 30000, 'profitAfterExpensesPiasters': 114000,
            'collectCashPiasters': 540000, 'collectCardPiasters': 210000}});
      }
      if (r.url.path == '/settings') return _j({'shopName': 'المحل'});
      return _j([]);
    }))
  ..token = 't'
  ..role = 'OWNER';

Future<void> _pump(WidgetTester t) async {
  // نفس دقة لابتوب أحمد: 1366×768
  t.view.physicalSize = const Size(1366, 768);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: const Locale('ar'),
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('ar')],
    home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: ReportsScreen(api: _api()))),
  ));
  await t.pumpAndSettle();
}

ScrollableState _horizontal(WidgetTester t) => t.state<ScrollableState>(
    find.descendant(of: find.byType(HScroll), matching: find.byType(Scrollable)).first);

void main() {
  testWidgets('تقرير اليوم بـ15 عمود على 1366×768: سحب أفقي حقيقي والعمود الأخير بيبان', (t) async {
    await _pump(t);
    expect(t.takeException(), isNull);
    expect(find.text('محصّل كارت'), findsOneWidget); // العمود الأخير موجود في الشجرة

    final pos = _horizontal(t).position;
    // الجدول أعرض من الشاشة: فيه مساحة سحب
    expect(pos.maxScrollExtent, greaterThan(0));
    // وشريط السحب الأفقي نفسه جوه الشاشة (مش مدفون تحت آخر صف في تقرير طويل)
    final bar = t.getRect(find.byType(HScroll));
    expect(bar.bottom, lessThanOrEqualTo(768));
    // في RTL بداية السحب على اليمين: العمود الأخير على الشمال بره الشاشة في الأول
    expect(t.getRect(find.text('محصّل كارت')).left, lessThan(0));

    // آخر السحب: العمود الأخير جوه الشاشة بالكامل
    pos.jumpTo(pos.maxScrollExtent);
    await t.pumpAndSettle();
    final r = t.getRect(find.text('محصّل كارت'));
    expect(r.left, greaterThanOrEqualTo(0));
    expect(r.right, lessThanOrEqualTo(1366));
    expect(t.takeException(), isNull);
  });

  testWidgets('عجلة الماوس + شيفت بتحرّك الجدول العريض أفقي، والعجلة لوحدها بتفضل رأسي', (t) async {
    await _pump(t);
    final pos = _horizontal(t).position;
    expect(pos.pixels, 0);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    // نقطة جوه الشاشة (الجدول نفسه أعرض من الشاشة، فمركزه برّه)
    await t.sendEventToBinding(pointer.hover(const Offset(400, 300)));
    // عجلة عادية: مش بتحرّكه أفقي (التقرير الطويل بيفضل بيتسحب رأسي زي ما هو)
    await t.sendEventToBinding(pointer.scroll(const Offset(0, 300)));
    await t.pumpAndSettle();
    expect(pos.pixels, 0);
    // عجلة + شيفت: أفقي
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendEventToBinding(pointer.scroll(const Offset(0, 300)));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(pos.pixels, greaterThan(0));
  });

  testWidgets('جدول الأصناف العريض في باقي الشاشات بيسحب أفقي بدل ما يتقصّ', (t) async {
    // نفس الحكاية في جداول AlTable (الفواتير، المشتريات، المخزون...): أعمدة كتير على مساحة ضيقة
    t.view.physicalSize = const Size(900, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('ar')],
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: Center(child: SizedBox(
        width: 700, height: 400,
        child: AlTableHost(),
      )))),
    ));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(HScroll), findsOneWidget);
    final pos = t.state<ScrollableState>(find.descendant(of: find.byType(HScroll), matching: find.byType(Scrollable)).first).position;
    expect(pos.maxScrollExtent, greaterThan(0));
    pos.jumpTo(pos.maxScrollExtent);
    await t.pumpAndSettle();
    expect(find.text('آخر عمود'), findsOneWidget);
    expect(t.getRect(find.text('آخر عمود')).left, greaterThanOrEqualTo(0));
  });
}

/// جدول 12 عمود في مساحة 700 بكسل: مش ممكن يتقصّ، لازم يتسحب.
class AlTableHost extends StatelessWidget {
  const AlTableHost({super.key});
  @override
  Widget build(BuildContext context) => AlTable(
        cols: [for (var i = 1; i <= 12; i++) AlCol(i == 12 ? 'آخر عمود' : 'عمود $i', flex: 3)],
        rows: [for (var r = 0; r < 3; r++) [for (var i = 1; i <= 12; i++) Text('$i-$r')]],
      );
}
