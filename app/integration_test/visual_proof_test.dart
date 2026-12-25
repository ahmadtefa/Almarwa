// Photographs the real Windows app: it signs in, walks to the four screens the owner
// asked about, and saves a window capture of each, light and dark. This is not the
// widget harness: it runs the app's own main() in a real window on Windows.
//
// Run:  flutter test integration_test/visual_proof_test.dart -d windows
//       (SHOT_OUT names the folder, SHOT_USER / SHOT_PASS the sign-in)
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/customer_statements.dart';
import 'package:almarwa_lite/main.dart' as app;
import 'package:almarwa_lite/printing_pdf.dart';
import 'package:almarwa_lite/receipts.dart';
import 'package:printing/printing.dart';

const _user = String.fromEnvironment('SHOT_USER', defaultValue: 'admin');
const _pass = String.fromEnvironment('SHOT_PASS', defaultValue: 'Shop-Pass-2026!');

String get _out => Platform.environment['SHOT_OUT'] ?? r'C:\ProgramData\AlmarwaLite\shots';

/// Saves the app window as it is now.
Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 500));
  final r = await Process.run('powershell', [
    '-NoProfile', '-ExecutionPolicy', 'Bypass',
    '-File', r'tool\capture-window.ps1',
    '-Name', name,
    '-Out', _out,
  ]);
  stdout.writeln('[shot] $name exit=${r.exitCode} ${r.stdout} ${r.stderr}');
  expect(r.exitCode, 0, reason: 'capture $name failed: ${r.stderr}');
}

/// كشف حساب العملاء على الورق: الملف بيتبني بنفس الكود اللي زرار الـPDF في شاشة العملاء بيستخدمه،
/// من نفس السيرفر المثبّت ونفس بياناته — والملف بيتحفظ في مجلد اللقطات، وكل صفحة بتتحول صورة كمان.
Future<void> _customerStatementPaper() async {
  final api = Api('http://localhost:3100');
  await api.login(_user, _pass);
  final acts = await api.get('/activities');
  final list = acts is Map ? ((acts['activities'] as List?) ?? const []) : (acts as List);
  if (list.isNotEmpty) api.activityId = ((list.first as Map)['id'] as num).toInt();
  final parties = await api.get('/parties?kind=CUSTOMER');
  final ids = [for (final p in (parties as List)) (p['id'] as num).toInt()];
  final pdf = await customersStatementPdf(api: api, ids: ids, shop: 'سوبر ماركت المروه');
  Directory(_out).createSync(recursive: true);
  File('$_out/customers-statement.pdf').writeAsBytesSync(pdf);
  stdout.writeln('[pdf] customers statement: ${ids.length} customers, ${pdf.length} bytes');
  // الصفحات صور كمان، لو المكتبة قدرت ترسمها على الويندوز؛ ولو لأ الملف نفسه موجود في نفس المجلد
  try {
    var n = 1;
    await for (final page in Printing.raster(pdf, dpi: 110)) {
      File('$_out/customer-statement-page-$n.png').writeAsBytesSync(await page.toPng());
      n++;
    }
    stdout.writeln('[pdf] rastered ${n - 1} pages');
  } catch (e) {
    stdout.writeln('[pdf] raster failed, the PDF itself is saved: $e');
  }
}


/// فاتورة في قسمين مختلفين: كل قسم بيطبع اسمه ولوجوه هو، من نفس السيرفر المثبّت ونفس بياناته.
/// الفاتورة بتاخد براندها من نسختها وقت الإصدار، مش من القسم المفتوح وقت الطباعة.
Future<void> _invoiceBrandsPaper() async {
  final api = Api('http://localhost:3100');
  await api.login(_user, _pass);
  final acts = await api.get('/activities');
  final list = acts is Map ? ((acts['activities'] as List?) ?? const []) : (acts as List);
  Directory(_out).createSync(recursive: true);
  for (final a in list.take(2)) {
    final id = ((a as Map)['id'] as num).toInt();
    api.activityId = id;
    final settings = await api.get('/settings');
    final shop = ShopInfo.fromSettings(settings is Map ? Map<String, dynamic>.from(settings) : null);
    final sales = await api.get('/sales?limit=1');
    if (sales is! List || sales.isEmpty) { stdout.writeln('[invoice] no sale in activity $id'); continue; }
    final number = ((sales.first as Map)['number'] as num).toInt();
    final full = await api.get('/sales/$number');
    if (full is! Map) continue;
    final r = receiptFromSale(Map<String, dynamic>.from(full), shop);
    // ورقة A5: الرأس باين فيها (الاسم واللوجو) زي ما بيطلع على الفاتورة المطبوعة
    final paper = ReceiptData(shopName: r.shopName, footer: r.footer, address: r.address, phone: r.phone, logo: r.logo,
      number: r.number, at: r.at, lines: r.lines, subtotal: r.subtotal, discount: r.discount, total: r.total,
      cash: r.cash, card: r.card, change: r.change, cashier: r.cashier, vatPct: r.vatPct, vatPiasters: r.vatPiasters,
      paperKind: 'A5');
    final pdf = await buildReceiptPdf(paper);
    File('$_out/invoice-activity-$id.pdf').writeAsBytesSync(pdf);
    stdout.writeln('[invoice] activity $id, sale $number, brand «${paper.shopName}», logo ${paper.logo == null ? 'none' : '${paper.logo!.length} bytes'}');
    try {
      var n = 1;
      await for (final page in Printing.raster(pdf, dpi: 110)) {
        File('$_out/invoice-activity-$id-$n.png').writeAsBytesSync(await page.toPng());
        n++;
      }
    } catch (e) {
      stdout.writeln('[invoice] raster failed for activity $id, the PDF is saved: $e');
    }
  }
}

Future<bool> _waitFor(WidgetTester tester, Finder f, {int seconds = 40}) async {
  for (var i = 0; i < seconds * 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
    if (f.evaluate().isNotEmpty) return true;
  }
  return false;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('edit item, users, printing and alerts, light and dark', (tester) async {
    app.main();
    await tester.pumpAndSettle(const Duration(seconds: 1));

    // ---- sign in
    expect(await _waitFor(tester, find.byKey(const Key('user'))), isTrue, reason: 'the login screen never appeared');
    await tester.enterText(find.byKey(const Key('user')), _user);
    await tester.enterText(find.byKey(const Key('pass')), _pass);
    await tester.tap(find.byKey(const Key('loginBtn')));
    await tester.pumpAndSettle(const Duration(seconds: 3));

    // a first sign-in asks for a new password before anything else
    if (find.byKey(const Key('newpass')).evaluate().isNotEmpty) {
      await tester.enterText(find.byKey(const Key('newpass')), 'Shop-Pass-2026!');
      await tester.enterText(find.byKey(const Key('newpass2')), 'Shop-Pass-2026!');
      await tester.tap(find.byKey(const Key('changeBtn')));
      await tester.pumpAndSettle(const Duration(seconds: 3));
    }
    expect(await _waitFor(tester, find.byIcon(Icons.inventory_2)), isTrue, reason: 'the shell never appeared after sign-in');

    // the side rail is a lazy list: an entry below the fold is not built until it is scrolled to
    final railScroll = find.descendant(of: find.byKey(const Key('sideRail')), matching: find.byType(Scrollable));
    Finder navEntry(String label) => find.byWidgetPredicate((w) {
          final k = w.key;
          return k is ValueKey<String> && k.value.startsWith('nav-$label');
        });

    Future<void> reveal(Finder f) async {
      if (f.evaluate().isNotEmpty) return;
      if (railScroll.evaluate().isEmpty) return;
      try {
        await tester.scrollUntilVisible(f, 100, scrollable: railScroll.first);
      } catch (_) {}
    }

    // A tap on a half-visible entry lands on the wrong widget and leaves the old page up, so the
    // page's own widget decides whether it opened: three tries, then the test fails honestly.
    Future<void> openPage(String label, IconData icon, Finder onPage) async {
      for (var attempt = 0; attempt < 3; attempt++) {
        if (railScroll.evaluate().isNotEmpty) {
          await tester.drag(railScroll.first, const Offset(0, 600)); // top first, then down in steps
          await tester.pumpAndSettle();
        }
        final entry = navEntry(label);
        await reveal(entry);
        if (entry.evaluate().isNotEmpty) {
          await tester.ensureVisible(entry.first);
          await tester.pumpAndSettle();
          await tester.tap(entry.first, warnIfMissed: false);
        } else if (find.text(label).evaluate().isNotEmpty) {
          await tester.tap(find.text(label).first);
        } else if (find.byIcon(icon).evaluate().isNotEmpty) {
          await tester.tap(find.byIcon(icon).first);
        }
        await tester.pumpAndSettle(const Duration(seconds: 2));
        if (await _waitFor(tester, onPage, seconds: 8)) return;
      }
      expect(await _waitFor(tester, onPage, seconds: 3), isTrue, reason: 'the $label screen did not open');
    }

    Future<void> closeDialog() async {
      final cancel = find.text('إلغاء');
      if (cancel.evaluate().isNotEmpty) {
        await tester.tap(cancel.first);
        await tester.pumpAndSettle(const Duration(seconds: 1));
      }
    }

    Future<void> fourScreens(String suffix) async {
      // 1. the edit-item form, opened from the items table
      await openPage('الأصناف', Icons.inventory_2, find.byKey(const Key('addItem')));
      final row = find.byKey(const Key('item-1'));
      if (row.evaluate().isNotEmpty) {
        await tester.tap(row.first);
        await tester.pumpAndSettle(const Duration(seconds: 2));
      }
      await _shot(tester, 'edit-item$suffix');
      await closeDialog();

      // 2. the users screen
      await openPage('المستخدمون', Icons.group, find.byKey(const Key('user-admin')));
      await _shot(tester, 'users$suffix');

      // 3. the printing list
      await openPage('الطباعة', Icons.print_outlined, find.byKey(const Key('testPreview')));
      await _shot(tester, 'printing$suffix');

      // 4. the alerts centre
      await openPage('التنبيهات', Icons.notification_important_outlined, find.byKey(const Key('alertsCounts')));
      await _shot(tester, 'alerts$suffix');
    }

    await fourScreens('');

    // ---- الخزنة والبنك: الحسابات برصيدها وأزرارها، وكشف واحد منهم مفتوح تحت الكروت
    await openPage('الخزنة والبنك', Icons.savings_outlined, find.byKey(const Key('accAdd')));
    await _shot(tester, 'accounts');
    final accCard = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('acc-');
    });
    if (accCard.evaluate().isNotEmpty) {
      final k = tester.widget(accCard.first).key as ValueKey<String>;
      final accId = k.value.substring('acc-'.length);
      final stmtBtn = find.byKey(Key('accStatement-$accId'));
      if (stmtBtn.evaluate().isNotEmpty) {
        await tester.ensureVisible(stmtBtn.first);
        await tester.pumpAndSettle(const Duration(seconds: 1));
        await tester.tap(stmtBtn.first, warnIfMissed: false);
        final shown = await _waitFor(tester, find.byKey(const Key('accStatement')), seconds: 20);
        await _shot(tester, 'account-statement');
        stdout.writeln('[shot] account statement opened = $shown');
      } else {
        stdout.writeln('[shot] no statement button on account $accId');
      }
    } else {
      stdout.writeln('[shot] no account cards on the screen');
    }

    // ---- كشف حساب العملاء على الورق، من نفس البيانات اللي على الشاشة
    await _customerStatementPaper();
    // ---- فاتورة في قسمين ببراندين مختلفين
    await _invoiceBrandsPaper();

    // ---- the two screens the owner asked to see with data on them: a customer
    // paying by instalments, and a sale that came back.
    await openPage('العملاء', Icons.people_alt_outlined, find.byKey(const Key('addParty')));
    final installmentTab = find.byKey(const Key('tabInstallment'));
    if (installmentTab.evaluate().isNotEmpty) {
      await tester.tap(installmentTab.first);
      await tester.pumpAndSettle(const Duration(seconds: 2));
    }
    final customerRow = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('party-');
    });
    if (customerRow.evaluate().isNotEmpty) {
      await tester.tap(customerRow.first);
      await tester.pumpAndSettle(const Duration(seconds: 2));
    }
    // The schedule sits below the customer's header: scroll the statement itself so the
    // instalments are on the shot, not only the plan's summary line. Moving the statement's
    // own scroll position is exact, where a drag over the block could land on a chip.
    final block = find.byKey(const Key('instalmentsBlock'));
    if (block.evaluate().isNotEmpty) {
      final scrollable = find.ancestor(of: block, matching: find.byType(Scrollable));
      if (scrollable.evaluate().isNotEmpty) {
        final position = tester.state<ScrollableState>(scrollable.first).position;
        // Enough to bring the schedule up under the numbers, not so much that the
        // numbers scroll away: the shot has to show what he owes and the instalments.
        position.jumpTo((position.pixels + 70).clamp(0, position.maxScrollExtent));
        await tester.pumpAndSettle(const Duration(seconds: 1));
      }
    }
    await _shot(tester, 'customer-instalments');
    await closeDialog();

    await openPage('فواتير البيع', Icons.receipt_long, find.byKey(const Key('qNumber')));
    // The sale that came back says so on the invoice itself: open it, so the shot
    // shows the return against the invoice and not only the list row.
    // The seed writes the instalment sale first and the sale that comes back second,
    // so the returned invoice is 2.
    final saleRow = find.byKey(const Key('sale-2'));
    if (await _waitFor(tester, saleRow, seconds: 10)) {
      await tester.tap(saleRow.first);
      await tester.pumpAndSettle(const Duration(seconds: 2));
      await _waitFor(tester, find.textContaining('فاتورة بيع'), seconds: 5);
    }
    await _shot(tester, 'sale-with-return');
    final saleDone = find.text('تم');
    if (saleDone.evaluate().isNotEmpty) {
      await tester.tap(saleDone.last);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    // ---- كشف الحساب من جوه الفاتورة: الفاتورة اللي على عميل (صاحبة الأقساط) فيها الزرار
    final custRow = find.byKey(const Key('sale-1'));
    if (await _waitFor(tester, custRow, seconds: 10)) {
      await tester.tap(custRow.first);
      await tester.pumpAndSettle(const Duration(seconds: 2));
      final stmtBtn = find.byKey(const Key('invoiceStatement'));
      if (await _waitFor(tester, stmtBtn, seconds: 10)) {
        await tester.tap(stmtBtn.first);
        await tester.pumpAndSettle(const Duration(seconds: 3));
        final table = find.byKey(const Key('statementInvoices'));
        final shown = await _waitFor(tester, table, seconds: 25);
        await _shot(tester, 'statement-from-invoice');
        stdout.writeln('[shot] statement from invoice: table on screen = $shown');
        final back = find.byTooltip('Back');
        if (back.evaluate().isNotEmpty) { await tester.tap(back.first); await tester.pumpAndSettle(const Duration(seconds: 2)); }
        final close = find.text('تم');
        if (close.evaluate().isNotEmpty) { await tester.tap(close.last); await tester.pumpAndSettle(const Duration(seconds: 1)); }
      } else {
        stdout.writeln('[shot] no statement button on the invoice');
      }
    }

    // ---- the same four in the dark theme
    final themeBtn = find.byKey(const Key('themeBtn'));
    expect(themeBtn.evaluate().isNotEmpty, isTrue, reason: 'the theme switch is not on screen');
    await tester.tap(themeBtn.first);
    await tester.pumpAndSettle(const Duration(seconds: 2));
    await fourScreens('-dark');

    // leave the app as it was found
    if (themeBtn.evaluate().isNotEmpty) {
      await tester.tap(themeBtn.first);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }
  });
}
