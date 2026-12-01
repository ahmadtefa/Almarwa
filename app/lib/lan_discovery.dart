import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'lan.dart';

/// One probe: returns the server address (http://ip:port) if an Almarwa server answers there, else null.
typedef ServerProbe = Future<String?> Function(String host, int port);

Future<String?> _httpProbe(String host, int port) async {
  final c = http.Client();
  try {
    final r = await c.get(Uri.parse('http://$host:$port/ping')).timeout(const Duration(milliseconds: 700));
    if (r.statusCode == 200 && jsonDecode(utf8.decode(r.bodyBytes))['app'] == 'almarwa') return 'http://$host:$port';
  } catch (_) {} finally { c.close(); }
  return null;
}

/// First three parts of this PC's real network addresses ("192.168.1"). Reuses the address filter of lan.dart
/// (private ranges only, no virtual adapters), so a VPN or virtual switch is not scanned.
Future<List<String>> localSubnets() async {
  final out = <String>{};
  for (final a in await localLanAddresses()) { out.add(a.prefix); }
  return out.take(2).toList();
}

/// Looks for the Almarwa server on the shop network: every address of this PC's subnet(s) on port 3100,
/// then 3101-3103 (the server moves up when 3100 is busy). Returns the first answer or null.
Future<String?> findLanServer({List<String>? subnets, ServerProbe probe = _httpProbe, List<int> ports = const [3100, 3101, 3102, 3103], int parallel = 48}) async {
  final nets = subnets ?? await localSubnets();
  for (final port in ports) {
    final hosts = [for (final n in nets) for (var h = 1; h <= 254; h++) '$n.$h'];
    String? found;
    var next = 0;
    Future<void> worker() async {
      while (found == null && next < hosts.length) {
        final h = hosts[next++];
        final r = await probe(h, port);
        if (r != null) found ??= r;
      }
    }
    await Future.wait([for (var k = 0; k < parallel; k++) worker()]);
    if (found != null) return found;
  }
  return null;
}
