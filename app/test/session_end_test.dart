import 'package:flutter_test/flutter_test.dart';
import 'package:almarwa_lite/api.dart';

/// الجلسة بتتقفل على السيرفر: الخروج بيبلّغ السيرفر، وتغيير كلمة السر بيمسك التوكن الجديد ويكمّل بيه
/// من غير ما يطرد اللي غيّرها.
class _FakeApi extends Api {
  _FakeApi() : super('http://127.0.0.1:3210');
  final calls = <String>[];
  dynamic changeAnswer = {'ok': true, 'token': 'new-token'};

  @override
  Future<dynamic> post(String p, [Object? b, Duration? timeout]) async {
    calls.add(p);
    if (p == '/auth/change-password') return changeAnswer;
    return {'ok': true};
  }
}

void main() {
  test('signing out tells the server, so the token stops working there too', () async {
    final api = _FakeApi();
    api.applySession({'token': 't1', 'role': 'OWNER', 'name': 'أحمد'});
    api.logout();
    await Future<void>.delayed(Duration.zero);
    expect(api.calls, contains('/auth/logout'));
    expect(api.token, isNull);
  });

  test('a password change keeps the session going with the token the server handed back', () async {
    final api = _FakeApi();
    api.applySession({'token': 't1', 'role': 'OWNER', 'name': 'أحمد', 'mustChangePassword': true});
    await api.changePassword('old12345', 'new12345');
    expect(api.token, 'new-token');
    expect(api.mustChangePassword, isFalse);
  });

  test('a server that answers without a token leaves the session as it was', () async {
    final api = _FakeApi()..changeAnswer = {'ok': true};
    api.applySession({'token': 't1', 'role': 'CASHIER', 'name': 'كاشير', 'mustChangePassword': true});
    await api.changePassword('old12345', 'new12345');
    expect(api.token, 't1');
    expect(api.mustChangePassword, isFalse);
  });
}
