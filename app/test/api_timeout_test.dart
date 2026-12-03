import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  // a restore on a slow PC takes minutes; the normal call limit (15 seconds) made it look like
  // "cannot connect to the server" while the server was actually still working.
  test('backup calls get a long timeout: a slow server answer still arrives', () async {
    final client = MockClient((req) async {
      await Future.delayed(const Duration(milliseconds: 150)); // a busy server, not a dead one
      return _json({'restored': 'almarwa-a1-x.json.gz'});
    });
    final api = Api('http://127.0.0.1:3100', client: client, defaultTimeout: const Duration(milliseconds: 50))..token = 't';

    // default limit: the same slow answer looks like a connection failure
    await expectLater(api.post('/backup/restore', {'file': 'x'}), throwsA(predicate((e) => e is ApiError && e.status == 0)));
    // the restore path passes a long timeout: the answer arrives
    final r = await api.post('/backup/restore', {'file': 'x'}, const Duration(minutes: 10));
    expect(r['restored'], 'almarwa-a1-x.json.gz');
  });

  test('get accepts a long timeout too (big backup file download)', () async {
    final client = MockClient((req) async {
      await Future.delayed(const Duration(milliseconds: 150));
      return _json({'file': 'f', 'data': ''});
    });
    final api = Api('http://127.0.0.1:3100', client: client)..token = 't';
    final r = await api.get('/backup/file/f', timeout: const Duration(minutes: 10));
    expect(r['file'], 'f');
  });
}
