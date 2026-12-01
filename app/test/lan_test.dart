import 'package:almarwa_lite/lan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('keeps real LAN addresses, drops loopback, APIPA, public and virtual adapters', () {
    final r = pickLanAddresses(const [
      LanAddress('Loopback Pseudo-Interface 1', '127.0.0.1'),
      LanAddress('Ethernet', '169.254.10.5'),
      LanAddress('vEthernet (WSL)', '172.20.0.1'),
      LanAddress('VMware Network Adapter VMnet8', '192.168.152.1'),
      LanAddress('Wi-Fi', '10.0.0.7'),
      LanAddress('Ethernet', '192.168.1.20'),
      LanAddress('Cellular', '100.64.0.2'),
      LanAddress('Other', '8.8.8.8'),
    ]);
    expect(r.map((a) => a.ip).toList(), ['192.168.1.20', '10.0.0.7']);
    expect(r.first.prefix, '192.168.1');
  });
  test('no network gives an empty list', () => expect(pickLanAddresses(const []), isEmpty));
  test('finds the server on the same subnet', () async {
    final c = MockClient((q) async => q.url.host == '192.168.1.40' && q.url.port == 3100 ? http.Response('{"app":"almarwa"}', 200) : throw Exception('no'));
    expect(await findServerOnLan(const [LanAddress('Ethernet', '192.168.1.20')], client: c), 'http://192.168.1.40:3100');
    final none = MockClient((q) async => throw Exception('no'));
    expect(await findServerOnLan(const [LanAddress('Ethernet', '192.168.1.20')], client: none), isNull);
  });
}
