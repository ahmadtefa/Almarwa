import 'dart:convert';
import 'dart:io' show NetworkInterface, InternetAddressType;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

/// One IPv4 address of this PC on a local network.
class LanAddress {
  final String name, ip;
  const LanAddress(this.name, this.ip);
  /// First three numbers, e.g. 192.168.1
  String get prefix => ip.substring(0, ip.lastIndexOf('.'));
}

bool _isPrivate(String ip) {
  final p = ip.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.any((x) => x == null || x < 0 || x > 255)) return false;
  final a = p[0]!, b = p[1]!;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

const _virtualWords = ['virtual', 'vmware', 'vbox', 'hyper-v', 'vethernet', 'wsl', 'docker', 'loopback', 'bluetooth', 'tap-', 'tunnel', 'vpn', 'pseudo', 'host-only'];

/// Keeps only real home/office network addresses (10.x, 172.16-31.x, 192.168.x), drops loopback, APIPA (169.254),
/// virtual adapters, then orders the best first: 192.168.x, then 10.x, then 172.x; wired/Wi-Fi names before others.
List<LanAddress> pickLanAddresses(Iterable<LanAddress> all) {
  final seen = <String>{};
  final out = <LanAddress>[];
  for (final a in all) {
    if (!_isPrivate(a.ip) || !seen.add(a.ip)) continue;
    final n = a.name.toLowerCase();
    if (_virtualWords.any(n.contains)) continue;
    out.add(a);
  }
  int rank(LanAddress a) {
    final n = a.name.toLowerCase();
    var r = a.ip.startsWith('192.168.') ? 0 : a.ip.startsWith('10.') ? 1 : 2;
    if (n.contains('ethernet') || n.contains('wi-fi') || n.contains('wifi') || n.contains('wlan') || n.contains('eth') || n.contains('en0')) r -= 1;
    return r;
  }
  out.sort((x, y) => rank(x).compareTo(rank(y)));
  return out;
}

/// Reads this PC's network addresses. Empty list = not connected to a network (or running in a browser).
Future<List<LanAddress>> localLanAddresses() async {
  if (kIsWeb) return [];
  try {
    final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false, includeLinkLocal: false);
    return pickLanAddresses([for (final i in ifs) for (final a in i.addresses) LanAddress(i.name, a.address)]);
  } catch (_) {
    return [];
  }
}

/// Looks for the Almarwa server on the same network as this PC (scans x.y.z.1-254 on [port]). Returns http://ip:port or null.
Future<String?> findServerOnLan(List<LanAddress> mine, {int port = 3100, http.Client? client}) async {
  final c = client ?? http.Client();
  Future<String?> probe(String ip) async {
    try {
      final r = await c.get(Uri.parse('http://$ip:$port/ping')).timeout(const Duration(milliseconds: 700));
      if (r.statusCode == 200 && jsonDecode(utf8.decode(r.bodyBytes))['app'] == 'almarwa') return 'http://$ip:$port';
    } catch (_) {}
    return null;
  }
  try {
    for (final m in mine.take(2)) {
      for (var start = 1; start < 255; start += 64) {
        final r = await Future.wait([for (var i = start; i < start + 64 && i < 255; i++) probe('${m.prefix}.$i')]);
        final hit = r.whereType<String>().firstOrNull;
        if (hit != null) return hit;
      }
    }
  } finally {
    if (client == null) c.close();
  }
  return null;
}

/// Short label for the server the app talks to, shown in the cashier header:
/// «هذا الجهاز» when the server runs on this PC, otherwise its network address.
String serverLabel(String baseUrl) {
  final u = Uri.tryParse(baseUrl);
  if (u == null || u.host.isEmpty) return baseUrl;
  if (u.host == 'localhost' || u.host == '127.0.0.1') return 'هذا الجهاز';
  return u.hasPort && u.port != 80 ? '${u.host}:${u.port}' : u.host;
}
