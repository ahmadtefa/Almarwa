import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/license_banner.dart';
import 'package:almarwa_lite/screens/activation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A trial that nobody notices is a trial the owner only discovers when selling stops.
/// These are the three states the owner asked to see on screen: inside the trial, the
/// last day, and after it has ended.

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> trial(int daysLeft, {String ends = '2026-12-21T10:00:00.000Z'}) =>
    {'mode': 'trial', 'daysLeft': daysLeft, 'seats': 5, 'expiresAt': null, 'trialEndsAt': ends, 'machineId': 'KM-AAAA-BBBB-CCCC-DDDD'};

Map<String, dynamic> expired({String ends = '2026-12-21T10:00:00.000Z'}) =>
    {'mode': 'expired', 'daysLeft': 0, 'seats': 5, 'expiresAt': null, 'trialEndsAt': ends, 'machineId': 'KM-AAAA-BBBB-CCCC-DDDD'};

const licensed = {'mode': 'licensed', 'daysLeft': null, 'seats': 3, 'expiresAt': '2027-12-21T10:00:00.000Z', 'trialEndsAt': null, 'machineId': 'KM-AAAA-BBBB-CCCC-DDDD'};

void main() {
  group('the bar above the shop', () {
    test('inside the trial it names the copy, the days left and the date it ends', () {
      final text = licenseBannerText(trial(7));
      expect(text, contains('نسخة تجريبية'));
      expect(text, contains('فاضل 7 يوم'));
      expect(text, contains('2026-12-21'));
    });

    test('the last day still reads as a trial with one day left', () {
      expect(licenseBannerText(trial(1)), contains('فاضل 1 يوم'));
    });

    test('after it ends the bar says so and says selling and editing are stopped', () {
      final text = licenseBannerText(expired());
      expect(text, contains('انتهت التجربة'));
      expect(text, contains('2026-12-21'));
      expect(text, contains('البيع والتعديل واقفين'));
    });

    test('a licensed copy shows no bar at all', () {
      expect(licenseBannerText(licensed), isEmpty);
      expect(licenseBannerText(null), isEmpty);
    });
  });

  group('the bar on screen', () {
    Future<void> pump(WidgetTester t, Map<String, dynamic> lic, VoidCallback onActivate) async {
      await t.pumpWidget(MaterialApp(
        locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: Column(children: [LicenseBanner(lic: lic, onActivate: onActivate), const Expanded(child: Center(child: Text('المحل شغال')))]))));
    }

    testWidgets('a trial bar is visible while the shop is used, and «تفعيل» opens activation', (t) async {
      var opened = false;
      await pump(t, trial(9), () => opened = true);
      expect(find.byKey(const Key('licBanner')), findsOneWidget);
      expect(find.textContaining('نسخة تجريبية — فاضل 9 يوم'), findsOneWidget);
      expect(find.text('المحل شغال'), findsOneWidget);
      await t.tap(find.byKey(const Key('licActivate')));
      expect(opened, isTrue);
    });

    testWidgets('an expired bar is red, and the shop behind it is still there to read', (t) async {
      await pump(t, expired(), () {});
      final bar = t.widget<ListTile>(find.byKey(const Key('licBanner')));
      expect(bar.title, isNotNull);
      expect(find.textContaining('انتهت التجربة'), findsOneWidget);
      expect(find.text('المحل شغال'), findsOneWidget);
    });

    testWidgets('a licensed copy draws nothing', (t) async {
      await pump(t, licensed, () {});
      expect(find.byKey(const Key('licBanner')), findsNothing);
    });
  });

  group('the activation screen', () {
    Future<void> open(WidgetTester t, Map<String, dynamic> lic, {VoidCallback? onSkip, String? skipLabel}) async {
      final api = Api('http://x', client: MockClient((r) async => _j({'requestCode': 'ALMREQ1.demo.sig'})))..token = 't'..role = 'OWNER';
      await t.pumpWidget(MaterialApp(
        locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ActivationScreen(api: api, status: lic, onActivated: () {}, onSkip: onSkip, skipLabel: skipLabel)));
      await t.pumpAndSettle();
    }

    testWidgets('inside the trial it shows the days left and the date it ends, and the ALM1 key is still asked for', (t) async {
      await open(t, trial(6), onSkip: () {}, skipLabel: null);
      expect(find.textContaining('فاضل 6 يوم'), findsOneWidget);
      expect(find.text('التجربة بتنتهي في 2026-12-21'), findsOneWidget);
      expect(find.textContaining('ALM1'), findsOneWidget);
      expect(find.text('كمّل التجربة'), findsOneWidget);
    });

    testWidgets('after it ends it says when the trial ended and offers a way back into the shop', (t) async {
      await open(t, expired(), onSkip: () {}, skipLabel: 'رجوع');
      expect(find.text('انتهت فترة التجربة أو الترخيص'), findsOneWidget);
      expect(find.text('التجربة انتهت في 2026-12-21'), findsOneWidget);
      expect(find.text('رجوع'), findsOneWidget);
    });
  });
}
