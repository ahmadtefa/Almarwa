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

import 'package:almarwa_lite/main.dart' as app;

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

    Future<void> reveal(Finder f) async {
      if (f.evaluate().isNotEmpty) return;
      if (railScroll.evaluate().isEmpty) return;
      try {
        await tester.scrollUntilVisible(f, 120, scrollable: railScroll.first);
      } catch (_) {}
    }

    Future<void> openPage(String label, IconData icon) async {
      final entry = find.byKey(Key('nav-$label'));
      await reveal(entry);
      final byLabel = find.text(label);
      if (entry.evaluate().isNotEmpty) {
        await tester.tap(entry.first);
      } else if (byLabel.evaluate().isNotEmpty) {
        await tester.tap(byLabel.first);
      } else {
        await tester.tap(find.byIcon(icon).first);
      }
      await tester.pumpAndSettle(const Duration(seconds: 2));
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
      await openPage('الأصناف', Icons.inventory_2);
      final row = find.byKey(const Key('item-1'));
      if (row.evaluate().isNotEmpty) {
        await tester.tap(row.first);
        await tester.pumpAndSettle(const Duration(seconds: 2));
      }
      await _shot(tester, 'edit-item$suffix');
      await closeDialog();

      // 2. the users screen
      await openPage('المستخدمون', Icons.group);
      await _shot(tester, 'users$suffix');

      // 3. the printing list
      await openPage('الطباعة', Icons.print_outlined);
      await _shot(tester, 'printing$suffix');

      // 4. the alerts centre
      final alerts = find.textContaining('التنبيهات');
      await reveal(alerts);
      if (alerts.evaluate().isNotEmpty) {
        await tester.tap(alerts.first);
      } else {
        await tester.tap(find.byIcon(Icons.notification_important_outlined).first);
      }
      await tester.pumpAndSettle(const Duration(seconds: 2));
      await _shot(tester, 'alerts$suffix');
    }

    await fourScreens('');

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
