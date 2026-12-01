import 'package:almarwa_lite/lan_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('finds the server on the subnet, on 3100', () async {
    final asked = <String>[];
    final r = await findLanServer(subnets: ['192.168.1'], probe: (h, p) async { asked.add('$h:$p'); return h == '192.168.1.12' && p == 3100 ? 'http://$h:$p' : null; });
    expect(r, 'http://192.168.1.12:3100');
  });
  test('falls back to 3101 when 3100 is busy', () async {
    final r = await findLanServer(subnets: ['10.0.0'], probe: (h, p) async => h == '10.0.0.7' && p == 3101 ? 'http://$h:$p' : null);
    expect(r, 'http://10.0.0.7:3101');
  });
  test('returns null when nothing answers', () async {
    expect(await findLanServer(subnets: ['192.168.1'], probe: (h, p) async => null), isNull);
    expect(await findLanServer(subnets: [], probe: (h, p) async => 'x'), isNull);
  });
}
