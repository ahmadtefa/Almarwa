import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/kayan.dart';

/// The words the till uses about the connection, and the short state every screen reads. No network here.
void main() {
  test('counts read like Arabic, not like a robot', () {
    expect(queuePhrase(0), 'مفيش فواتير في الانتظار');
    expect(queuePhrase(1), 'فاتورة واحدة في الانتظار');
    expect(queuePhrase(2), 'فاتورتين في الانتظار');
    expect(queuePhrase(3), '3 فواتير في الانتظار');
    expect(queuePhrase(10), '10 فواتير في الانتظار');
    expect(queuePhrase(11), '11 فاتورة في الانتظار');
    expect(decisionPhrase(1), 'فاتورة محتاجة قرار من المكتب');
    expect(decisionPhrase(5), '5 فواتير محتاجة قرار من المكتب');
  });

  test('an unpaired till is silent and changes nothing', () {
    final s = KayanState.fromJson({'configured': false});
    expect(s.configured, isFalse);
    expect(s.shortLine, '');
    expect(KayanState.fromJson(null).configured, isFalse);
  });

  test('the short line says what is happening without a code', () {
    expect(KayanState.fromJson({'configured': true, 'connected': true, 'pending': 0}).shortLine, 'متصل بالمروه. الفواتير بتترحّل أول بأول.');
    expect(KayanState.fromJson({'configured': true, 'connected': false, 'pending': 2}).shortLine, contains('مفيش اتصال بالمروه'));
    expect(KayanState.fromJson({'configured': true, 'connected': true, 'pending': 3, 'failed': 0}).shortLine, '3 فواتير في الانتظار');
    final s = KayanState.fromJson({'configured': true, 'connected': true, 'pending': 1, 'failed': 2, 'decisions': 1});
    expect(s.waiting, 4);
  });

  test('a refusal is explained in words, never by its code', () {
    expect(reasonText('KAYAN_ITEM_MISSING', null), 'الصنف ده مش موجود في المروه.');
    expect(reasonText('POS_ITEM_NOT_FOUND', null), 'الصنف ده اتشال من المروه.');
    expect(reasonText('STOCK_SHORT', null), contains('المخزون'));
    expect(reasonText('SOMETHING_NEW', 'رسالة من المروه'), 'رسالة من المروه');
    expect(reasonText(null, null), 'المروه ما أخدش الفاتورة.');
    expect(queueStatusLabel('DECISION'), 'محتاجة قرار من المكتب');
    expect(queueStatusLabel('SYNCED'), 'اتسجلت في المروه');
  });

  test('a failed row says how many times it was tried and when', () {
    expect(attemptsPhrase(1), 'محاولة واحدة');
    expect(attemptsPhrase(2), 'محاولتين');
    expect(attemptsPhrase(3), '3 محاولات');
    expect(attemptsPhrase(11), '11 محاولة');
    expect(attemptsLine(3, DateTime(2026, 12, 6, 14, 32)), '3 محاولات · آخر محاولة 14:32');
    expect(attemptsLine(1, null), 'محاولة واحدة · آخر محاولة لسه ماحصلش');
    for (final status in ['HELD', 'REFUSED', 'DECISION']) {
      expect(queueRowFailed(status), isTrue, reason: status);
    }
    for (final status in ['PENDING', 'SYNCED']) {
      expect(queueRowFailed(status), isFalse, reason: status);
    }
  });

  test('a version mismatch stops the till and says it in the approved words', () {
    // Older than the office accepts: 409 v5.21 row 77.
    final old = KayanState.fromJson({
      'configured': true,
      'connected': true,
      'serverVersion': '0.2.0',
      'minClientVersion': '0.2.0',
    });
    expect(old.versionProblem, isNotNull);
    expect(old.versionProblem, contains('عدم توافق الإصدار'));
    expect(old.versionProblem, contains('(0.1.0)'));
    expect(old.versionProblem, contains('(0.2.0)'));
    expect(old.versionProblem, endsWith('الترحيل متوقف لحد تحديث البرنامج.'));
    expect(old.canWork, isFalse);
    expect(old.shortLine, old.versionProblem);

    // The office is older than this till: row 78, different sentence.
    final server = KayanState.fromJson({'configured': true, 'connected': true, 'serverVersion': '0.0.9'});
    expect(server.versionProblem, 'إصدار السيرفر أقدم من إصدار الجهاز. التحديث على السيرفر، وده شغل المسؤول.');

    // The same version on both sides: nothing is said and nothing stops.
    final same = KayanState.fromJson({'configured': true, 'connected': true, 'serverVersion': '0.1.0', 'minClientVersion': '0.1.0'});
    expect(same.versionProblem, isNull);
    expect(same.canWork, isTrue);
  });

  test('versions are compared by number, not by text', () {
    expect(compareVersions('0.1.0', '0.1.0'), 0);
    expect(compareVersions('0.1.0', '0.10.0'), lessThan(0));
    expect(compareVersions('0.10.0', '0.9.9'), greaterThan(0));
    expect(compareVersions('1.2', '1.2.0'), 0);
  });

  test('the clock on the connection card is the shop clock', () {
    expect(clockText(null), 'لسه ماحصلش');
    expect(clockText(DateTime(2026, 12, 5, 9, 4)), '09:04');
  });
}
