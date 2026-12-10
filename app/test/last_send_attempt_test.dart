import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/kayan.dart';
import 'package:almarwa_lite/send_attempt.dart';

/// A store that keeps the last attempt in memory, so the test needs no device.
class _MemoryStore implements SendAttemptStore {
  SendAttempt? saved;
  int writes = 0;
  @override
  Future<SendAttempt?> read() async => saved;
  @override
  Future<void> write(SendAttempt attempt) async {
    saved = attempt;
    writes++;
  }
}

/// A till whose office refuses the send with a connection failure (status 0).
class _FailingApi extends Api {
  _FailingApi() : super('http://127.0.0.1:3210');
  @override
  Future<dynamic> post(String p, [Object? b, Duration? timeout]) async {
    if (p == '/kayan/sync') throw ApiError('مفيش اتصال', 0);
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> get(String p, {Duration? timeout}) async => <String, dynamic>{'configured': true, 'connected': false};

  @override
  Future<void> pollVersion() async {}
}

/// A till whose office takes the send.
class _WorkingApi extends _FailingApi {
  @override
  Future<dynamic> post(String p, [Object? b, Duration? timeout]) async => <String, dynamic>{'sent': 1};
}

void main() {
  test('a failed send is written down with its reason instead of disappearing', () async {
    final store = _MemoryStore();
    final poller = KayanPoller(_FailingApi(), store: store);

    await poller.catchUp();

    expect(store.writes, 1, reason: 'المحاولة لازم تتكتب مرة واحدة');
    expect(store.saved, isNotNull);
    expect(store.saved!.ok, isFalse);
    expect(store.saved!.reason, 'مفيش اتصال بالمروه');
    expect(poller.lastAttempt!.ok, isFalse);
    expect(lastSendLine(store.saved), contains('فشلت'));
    expect(lastSendLine(store.saved), contains('مفيش اتصال بالمروه'));
  });

  test('a send that went through says so, with no reason attached', () async {
    final store = _MemoryStore();
    final poller = KayanPoller(_WorkingApi(), store: store);

    await poller.catchUp();

    expect(store.saved!.ok, isTrue);
    expect(store.saved!.reason, isNull);
    expect(lastSendLine(store.saved), contains('نجحت'));
  });

  test('the saved attempt comes back when the program opens', () async {
    final store = _MemoryStore()
      ..saved = SendAttempt(at: DateTime(2026, 12, 9, 22, 5), ok: false, reason: 'المروه مش بترد');
    final poller = KayanPoller(_WorkingApi(), store: store);

    await poller.loadLastAttempt();

    expect(poller.lastAttempt!.reason, 'المروه مش بترد');
    expect(lastSendLine(poller.lastAttempt), 'آخر محاولة إرسال: 22:05 / فشلت — المروه مش بترد');
  });

  test('the line is honest before the first attempt', () {
    expect(lastSendLine(null), 'آخر محاولة إرسال: لسه ماحصلتش');
  });
}
