import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/scroll_area.dart';
import 'package:almarwa_lite/screens/invoices.dart';
import 'package:almarwa_lite/screens/parties.dart';
import 'package:almarwa_lite/screens/shell.dart';

/// The statement's numbers and the invoice's status sit at the left edge of their screen.
/// If a screen asks for more width than the window has, that edge is what falls off it.
void main() {
  http.Response js(Object o, [int code = 200]) =>
      http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});

  const railWidth = 220.0;
  const windowWidth = 1044.0;
  const windowHeight = 720.0;

  Api apiOf() => Api('http://x', client: MockClient((r) async {
        final p = r.url.path;
        if (p == '/parties') {
          return js([
            {'id': 1, 'name': 'أحمد عبد الرحمن', 'kind': 'CUSTOMER', 'phone': '01001234567', 'purchasesPiasters': 8450}
          ]);
        }
        if (p == '/parties/balances') {
          return js({'rows': [{'id': 1, 'name': 'أحمد عبد الرحمن', 'kind': 'CUSTOMER', 'remainingPiasters': 6450}], 'receivablesPiasters': 6450, 'payablesPiasters': 0});
        }
        if (p == '/installments/customers') return js({'rows': [], 'lateCount': 0, 'latePiasters': 0});
        if (p == '/installments') return js([]);
        if (p.startsWith('/loyalty')) {
          return js({'totalPiasters': 8450, 'missingPhone': false, 'tier': null, 'nextTier': null, 'toNextPiasters': 0, 'hasReset': false});
        }
        if (p == '/parties/1') {
          return js({
            'party': {'id': 1, 'name': 'أحمد عبد الرحمن', 'kind': 'CUSTOMER', 'phone': '01001234567'},
            'entries': [], 'sales': [],
            'boughtPiasters': 8450, 'paidPiasters': 2000, 'remainingPiasters': 6450,
          });
        }
        if (p == '/sales') {
          return js([
            {'number': 1, 'at': '2026-12-21T22:28:00.000Z', 'totalPiasters': 8450, 'paidPiasters': 2000, 'status': 'POSTED', 'creditPiasters': 6450},
            {'number': 2, 'at': '2026-12-21T22:29:00.000Z', 'totalPiasters': 3800, 'paidPiasters': 3800, 'status': 'RETURNED', 'creditPiasters': 0},
          ]);
        }
        return js([]);
      }))
        ..token = 't'
        ..role = 'OWNER';

  /// The window as the program opens it: the menu rail, then the screen in the rest.
  Future<void> pumpInWindow(WidgetTester t, Widget screen) async {
    t.view.physicalSize = const Size(windowWidth, windowHeight);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Row(children: [
            const SizedBox(width: railWidth, child: ColoredBox(color: Colors.black)),
            Expanded(child: MinSizeScroll(minW: pageMinWidth(screen), child: screen)),
          ]),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('كشف العميل: عمود الأرقام ما بيتقصّش على عرض نافذة ١٠٤٤', (t) async {
    final api = apiOf();
    await pumpInWindow(t, PartiesScreen(api: api));
    await t.tap(find.byKey(const Key('party-1')));
    await t.pumpAndSettle();

    // الشاشة نفسها ما تطلعش بره الجزء اللي جنب القايمة
    final page = t.getRect(find.byType(PartiesScreen));
    expect(page.left, greaterThanOrEqualTo(0), reason: 'الشاشة أعرض من النافذة: ${page.left}');

    final remaining = t.getRect(find.byKey(const Key('remaining')));
    expect(remaining.left, greaterThanOrEqualTo(0),
        reason: 'المبلغ المتبقي طلع بره الشاشة من الشمال: ${remaining.left}');

    // والأرقام اللي فوقه: اشترى ودفع، أول عمود في الكشف
    for (final amount in ['84.50', '20.00']) {
      final f = find.text(amount);
      expect(f, findsWidgets, reason: 'الرقم $amount مش على الشاشة');
      final r = t.getRect(f.first);
      expect(r.left, greaterThanOrEqualTo(0), reason: 'الرقم $amount اتقصّ من الشمال: ${r.left}');
    }
  });

  testWidgets('فواتير البيع: عمود الحالة ما بيتقصّش على عرض نافذة ١٠٤٤', (t) async {
    final api = apiOf();
    await pumpInWindow(t, InvoicesScreen(api: api));

    final page = t.getRect(find.byType(InvoicesScreen));
    expect(page.left, greaterThanOrEqualTo(0), reason: 'الشاشة أعرض من النافذة: ${page.left}');

    final returned = find.text('مرتجعة كلها');
    expect(returned, findsOneWidget);
    final r = t.getRect(returned);
    expect(r.left, greaterThanOrEqualTo(0), reason: 'حالة الفاتورة اتقصّت من الشمال: ${r.left}');
  });
}
