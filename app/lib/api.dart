import 'dart:async';
import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'images.dart';

/// Error carrying the server's Arabic "what happened + how to fix" message.
class ApiError implements Exception {
  final String message;
  final int status;
  ApiError(this.message, this.status, [this.code]);
  /// كود السيرفر لما يكون الرد محتاج تصرّف معيّن (مثال: NEEDS_APPROVAL لموافقة مدير)
  final String? code;
  @override
  String toString() => message;
}

/// A connection or timeout failure (status 0), not an answer from the server: the request may never
/// have arrived, so a retry with the same idempotency key is the safe next step.
bool isOfflineError(Object e) => e is ApiError && e.status == 0;

class Api {
  Api(this.baseUrl, {http.Client? client, this.defaultTimeout = const Duration(seconds: 15)}) : _c = client ?? http.Client();
  /// Ordinary calls fail after this long. Backup/restore calls pass their own, much longer, timeout.
  final Duration defaultTimeout;
  String baseUrl;
  final http.Client _c;
  final ItemImages images = ItemImages();
  /// Bumped after every successful change (add/edit/receive/sell...) so open screens reload their lists.
  final ValueNotifier<int> dataVersion = ValueNotifier(0);
  String? _dataStamp;

  /// The shop's data stamp, read from the server: when it changes, the screens that listen to
  /// [dataVersion] reload themselves, so a price or a balance that changed in the office shows up
  /// on the till without the cashier doing anything.
  Future<void> pollVersion() async {
    try {
      final r = await get('/data-version', timeout: const Duration(seconds: 8));
      final v = r is Map ? '${r['v']}' : '';
      if (v.isEmpty) return;
      if (_dataStamp != null && _dataStamp != v) dataVersion.value++;
      _dataStamp = v;
    } catch (_) {
      // a server that is off is not an error at the till: the next tick tries again
    }
  }
  String? token;
  bool mustChangePassword = false;
  String role = 'CASHIER';
  List<String> perms = const ['sell', 'return'];
  String name = '';

  /// The activity the screens are showing. Every shop call carries it; the server refuses a call without it.
  int? activityId;
  List<Map<String, dynamic>> activities = const [];
  /// More than one activity exists: only then does the app show the switcher.
  bool get multipleActivities => activities.length > 1;
  String get activityName => activities.firstWhere((a) => a['id'] == activityId, orElse: () => const {'name': ''})['name'] as String;
  /// Bumped on every switch. The shell keys the whole screen tree on it, so nothing of the old activity stays on screen.
  final ValueNotifier<int> activityEpoch = ValueNotifier(0);

  Map<String, String> get _h => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
        if (activityId != null) 'x-activity': '$activityId',
      };

  /// Asks the server which activities exist and keeps the current one if it is still there (else the first).
  Future<void> loadActivities() async {
    final r = await get('/activities');
    if (r is! Map || r['activities'] is! List) { activities = const []; return; } // a server that does not know activities: one shop, no header
    final list = [for (final a in (r['activities'] as List)) Map<String, dynamic>.from(a as Map)];
    activities = list;
    final keep = list.any((a) => a['id'] == activityId);
    activityId = keep ? activityId : (r['current'] as num?)?.toInt() ?? (list.isNotEmpty ? list.first['id'] as int : null);
  }

  /// Switch to another activity: nothing of the old one survives (screens rebuild, cached pictures are dropped).
  void switchActivity(int id) {
    if (id == activityId) return;
    activityId = id;
    images.clear();
    activityEpoch.value++;
    dataVersion.value++;
  }

  /// A shop call is refused with this before any query runs when no activity is named.
  static const _noActivityMark = 'مفيش نشاط';

  /// The first-run wizard adds the shop's first item before the shell ever asks which activity
  /// the shop is on, so that very first call was refused with «مفيش نشاط محدد في الطلب» and a new
  /// shop could not finish its setup. The refusal happens before anything is written, so asking
  /// for the list (the server creates the shop's first activity when it has none) and sending the
  /// same call once more is safe.
  Future<dynamic> _send(String method, String path, [Object? body, Duration? timeout]) async {
    try {
      return await _sendOnce(method, path, body, timeout);
    } on ApiError catch (e) {
      if (e.status != 400 || !e.message.contains(_noActivityMark)) rethrow;
      await loadActivities();
      if (activityId == null) rethrow;
      return _sendOnce(method, path, body, timeout);
    }
  }

  Future<dynamic> _sendOnce(String method, String path, [Object? body, Duration? timeout]) async {
    final uri = Uri.parse('$baseUrl$path');
    http.Response r;
    try {
      final req = http.Request(method, uri)..headers.addAll(_h);
      if (body != null) req.body = jsonEncode(body);
      r = await http.Response.fromStream(await _c.send(req).timeout(timeout ?? defaultTimeout));
    } catch (_) {
      throw ApiError('تعذر الاتصال بالسيرفر. تأكد إن السيرفر شغال وإن عنوانه صحيح (زرار الترس فوق في شاشة الدخول).', 0);
    }
    final text = utf8.decode(r.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);
    if (r.statusCode >= 400) {
      final msg = data is Map && data['message'] is String ? data['message'] as String : 'حصل خطأ غير متوقع. جرّب تاني.';
      throw ApiError(msg, r.statusCode, (data is Map ? data['code'] : null) as String?);
    }
    if (method != 'GET') dataVersion.value++;
    return data;
  }

  /// Finds the Almarwa server on this PC (3100, or the next free port up to 3109 when 3100 was busy).
  Future<String?> findLocalServer() async {
    Future<String?> probe(int port) async {
      try {
        final r = await _c.get(Uri.parse('http://localhost:$port/ping')).timeout(const Duration(milliseconds: 800));
        if (r.statusCode == 200 && jsonDecode(utf8.decode(r.bodyBytes))['app'] == 'almarwa') return 'http://localhost:$port';
      } catch (_) {}
      return null;
    }
    final found = await Future.wait([for (var p = 3100; p <= 3109; p++) probe(p)]);
    return found.whereType<String>().firstOrNull;
  }

  /// True when something answers /ping at [base] (used to notice a saved server address that went stale).
  Future<bool> reachable(String base) async {
    try { final r = await _c.get(Uri.parse('$base/ping')).timeout(const Duration(seconds: 3)); return r.statusCode < 500; } catch (_) { return false; }
  }

  /// Slow operations (backup/restore on a weak PC can take minutes) pass a longer [timeout].
  Future<dynamic> get(String p, {Duration? timeout}) => _send('GET', p, null, timeout);
  Future<dynamic> post(String p, [Object? b, Duration? timeout]) => _send('POST', p, b ?? {}, timeout);
  Future<dynamic> put(String p, Object b) => _send('PUT', p, b);
  Future<dynamic> patch(String p, Object b) => _send('PATCH', p, b);
  Future<dynamic> delete(String p) => _send('DELETE', p);

  Future<void> login(String u, String p) async {
    final d = await post('/auth/login', {'username': u, 'password': p});
    // بنحفظ اسم المستخدم عشان شاشة القفل بالخمول تفتكره وتطلب كلمة السر بس
    try { (await SharedPreferences.getInstance()).setString('lastUsername', u); } catch (error) { debugPrint('lastUsername save failed: $error'); }
    token = d['token'];
    role = d['role'];
    perms = _permsFrom(d);
    name = d['name'];
    mustChangePassword = d['mustChangePassword'] == true;
  }

  /// Quick-switch tiles on the login screen: users the owner gave a PIN (off by default: nobody has one until then).
  Future<List<dynamic>> switchUsers() async {
    final r = await get('/auth/switch-users');
    return r is List ? r : const [];
  }

  /// PIN quick-switch: the same session shape as a card login.
  Future<void> switchLogin(int userId, String pin) async {
    final d = await post('/auth/switch', {'userId': userId, 'pin': pin});
    token = d['token'];
    role = d['role'];
    perms = _permsFrom(d);
    name = d['name'];
    mustChangePassword = false;
  }

  /// Cashier card: the scanned code is the whole login.
  Future<void> badgeLogin(String code) async {
    final d = await post('/auth/badge-login', {'code': code});
    token = d['token'];
    role = d['role'];
    perms = _permsFrom(d);
    name = d['name'];
    mustChangePassword = false;
  }

  Uint8List? photo; // own profile picture, in memory only

  void logout() {
    // ends the session on the server too, so a token copied off this machine stops working at once
    if (token != null) unawaited(post('/auth/logout', const {}).catchError((_) => null));
    photo = null;
    images.clear();
    activityId = null;
    activities = const [];
    token = null;
    role = 'CASHIER';
    perms = const ['sell', 'return'];
    name = '';
    mustChangePassword = false;
  }

  /// Used by the login screens and by tests: take a session answer as the server sent it.
  void applySession(Map<String, dynamic> d) {
    token = '${d['token'] ?? ''}';
    role = '${d['role'] ?? 'CASHIER'}';
    perms = _permsFrom(d);
    name = '${d['name'] ?? ''}';
    mustChangePassword = d['mustChangePassword'] == true;
  }

  /// رقم المستخدم الحالي، مقروء من التوكن (sub): الشاشات بتعرف بيه «أنا مين» من غير طلب زيادة للسيرفر.
  int? get myId {
    try {
      final parts = (token ?? '').split('.');
      if (parts.length != 3) return null;
      final payload = jsonDecode(utf8.decode(base64.decode(base64.normalize(parts[1].replaceAll('-', '+').replaceAll('_', '/')))));
      final id = payload is Map ? payload['sub'] : null;
      return id is int ? id : int.tryParse('$id');
    } catch (_) { return null; }
  }

  bool get isOwner => role == 'OWNER';
  bool get isManager => role == 'MANAGER';
  bool get canManage => role == 'OWNER' || role == 'MANAGER';

  /// What this user may do (the server decides; the app only hides what would be refused).
  bool can(String perm) => role == 'OWNER' || perms.contains(perm);

  /// Every permission the build ships, in the same set the server ticks. Used only when a login
  /// answer arrives without a perms list (an older server): a manager must not lose the till's
  /// price edit or the purchase screens because of a missing field.
  static const List<String> allTickablePerms = ['sell', 'return', 'return_unlimited', 'discount_unlimited', 'price_edit', 'credit_sale',
    'cost', 'items_edit', 'stock_manage', 'purchase', 'void_inv', 'reports', 'shifts_all'];

  static List<String> _permsFrom(dynamic d) {
    final p = d['perms'];
    if (p is List) return [for (final x in p) '$x'];
    return d['role'] == 'CASHIER' ? ['sell', 'return'] : allTickablePerms;
  }

  Future<void> changePassword(String oldP, String newP) async {
    final d = await post('/auth/change-password', {'oldPassword': oldP, 'newPassword': newP});
    // the change ends the sessions the server knew about, and hands back the one to keep using
    if (d is Map && d['token'] != null) token = '${d['token']}';
    mustChangePassword = false;
  }
}
