import 'dart:async';
import 'package:flutter/foundation.dart';
import 'api.dart';
import 'send_attempt.dart';
import 'version.dart';

/// The optional link to KAYAN. Nothing here runs until the manager pairs the till: with no connection the till is
/// exactly the Lite it always was, and every screen that shows the connection stays quiet.

/// What every signed-in user may see: is it connected, and how many invoices wait.
/// Compares two dotted versions. Negative when `a` is older, zero when they
/// agree, positive when `a` is newer. A part that is not a number counts as
/// zero, so «1.2» and «1.2.0» are the same version.
int compareVersions(String a, String b) {
  final left = a.split('.'), right = b.split('.');
  final len = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < len; i++) {
    final one = int.tryParse(i < left.length ? left[i] : '0') ?? 0;
    final two = int.tryParse(i < right.length ? right[i] : '0') ?? 0;
    if (one != two) return one - two;
  }
  return 0;
}

class KayanState {
  const KayanState({required this.configured, required this.connected, required this.pending, required this.failed, required this.decisions, this.lastSync, this.serverVersion, this.minClientVersion});
  final bool configured;
  final bool connected;
  final int pending; // waiting to be sent
  final int failed; // KAYAN answered and did not take it
  final int decisions; // needs a person at the office
  final DateTime? lastSync;
  /// The office's own version and the oldest till it accepts.
  final String? serverVersion, minClientVersion;

  /// The sentence the till shows, and stops on, when the two programs do not
  /// match: 409 v5.21 row 77 when this till is older than the office accepts,
  /// row 78 when the office itself is older. Null when they agree.
  String? get versionProblem {
    final server = (serverVersion ?? '').trim();
    final minimum = ((minClientVersion ?? '') .trim().isEmpty ? server : (minClientVersion ?? '').trim());
    if (minimum.isNotEmpty && compareVersions(kAppVersion, minimum) < 0) {
      return 'عدم توافق الإصدار: إصدار البرنامج على الجهاز ($kAppVersion) مش متوافق مع إصدار السيرفر (${server.isEmpty ? minimum : server}). الترحيل متوقف لحد تحديث البرنامج.';
    }
    if (server.isNotEmpty && compareVersions(server, kAppVersion) < 0) {
      return 'إصدار السيرفر أقدم من إصدار الجهاز. التحديث على السيرفر، وده شغل المسؤول.';
    }
    return null;
  }

  /// Selling and syncing both stop while the versions disagree.
  bool get canWork => versionProblem == null;

  static const off = KayanState(configured: false, connected: false, pending: 0, failed: 0, decisions: 0);

  factory KayanState.fromJson(Object? json) {
    if (json is! Map) return off;
    final j = Map<String, dynamic>.from(json);
    if (j['configured'] != true) return off;
    return KayanState(
      configured: true,
      connected: j['connected'] == true,
      pending: (j['pending'] as num?)?.toInt() ?? 0,
      failed: (j['failed'] as num?)?.toInt() ?? 0,
      decisions: (j['decisions'] as num?)?.toInt() ?? 0,
      lastSync: DateTime.tryParse('${j['lastSync']}')?.toLocal(),
      // A field the office sends as a number must not cost the whole state.
      serverVersion: j['serverVersion']?.toString(),
      minClientVersion: j['minClientVersion']?.toString(),
    );
  }

  /// Everything that has not reached KAYAN yet.
  int get waiting => pending + failed + decisions;

  /// The one line under the till's header. Empty when the till was never paired: nothing nags.
  String get shortLine {
    if (!configured) return '';
    if (versionProblem != null) return versionProblem!;
    if (!connected) return 'مفيش اتصال بالمروه. البيع شغال على الجهاز، والفواتير بتتحفظ وهتترحّل لما الاتصال يرجع.';
    if (waiting > 0) return queuePhrase(waiting);
    return 'متصل بالمروه. الفواتير بتترحّل أول بأول.';
  }
}

/// Arabic counts: «مفيش فواتير في الانتظار» / «فاتورة واحدة» / «فاتورتين» / «3 فواتير» / «11 فاتورة».
String countPhrase(int n, {required String one, required String two, required String few, required String many, String none = ''}) {
  if (n <= 0) return none;
  if (n == 1) return one;
  if (n == 2) return two;
  if (n >= 3 && n <= 10) return '$n $few';
  return '$n $many';
}

String queuePhrase(int n) => countPhrase(n, one: 'فاتورة واحدة في الانتظار', two: 'فاتورتين في الانتظار', few: 'فواتير في الانتظار', many: 'فاتورة في الانتظار', none: 'مفيش فواتير في الانتظار');
String decisionPhrase(int n) => countPhrase(n, one: 'فاتورة محتاجة قرار من المكتب', two: 'فاتورتين محتاجين قرار من المكتب', few: 'فواتير محتاجة قرار من المكتب', many: 'فاتورة محتاجة قرار من المكتب');

/// How many times a row was sent and when it was last tried. The same words
/// for a sale and for a return: the two queues are one screen.
String attemptsPhrase(int n) => countPhrase(n, one: 'محاولة واحدة', two: 'محاولتين', few: 'محاولات', many: 'محاولة');

String attemptsLine(int tries, DateTime? lastTryAt) => '${attemptsPhrase(tries)} · آخر محاولة ${clockText(lastTryAt)}';

/// A row that needs a person: the office refused it, holds it, or asks for a
/// decision. Only those carry the attempts line.
bool queueRowFailed(String status) => status == 'HELD' || status == 'REFUSED' || status == 'DECISION';

/// A row the manager can send again from the till. A decision is the office's
/// to make, so its row carries no send button: a button that always refuses
/// teaches the manager to ignore it.
bool queueRowRetryable(String status) => status == 'HELD' || status == 'REFUSED';

/// What a queue row says. The words never show a code: the reason is turned into a sentence.
String queueStatusLabel(String? status) => switch (status) {
      'SYNCED' => 'اتسجلت في المروه',
      'HELD' => 'موقوفة في المروه لحد ما تتحل',
      'REFUSED' => 'المروه رفضها',
      'DECISION' => 'محتاجة قرار من المكتب',
      _ => 'في انتظار الترحيل',
    };

/// Why KAYAN did not take a sale, in plain words. A code the app does not know falls back to what KAYAN said.
String reasonText(String? reason, String? message) {
  final m = (message ?? '').trim();
  switch (reason) {
    case 'KAYAN_ITEM_MISSING':
      return 'الصنف ده مش موجود في المروه.';
    case 'POS_ITEM_NOT_FOUND':
      return 'الصنف ده اتشال من المروه.';
    case 'STOCK_SHORT':
      return 'المخزون في المروه مش كافي للفاتورة دي.';
    case 'POS_CLIENT_KEY_REUSED':
      return 'نفس رقم الفاتورة مسجل في المروه بمحتوى مختلف.';
    case 'LITE_SALE_MISSING':
      return 'الفاتورة مش موجودة على الجهاز.';
    case 'LITE_SALE_NOT_POSTED':
      return 'الفاتورة اتلغت قبل ما تترحّل.';
    default:
      return m.isEmpty ? 'المروه ما أخدش الفاتورة.' : m;
  }
}

/// The pairing answers, said the way the till says them.
String pairErrorText(Object error) {
  final m = error is ApiError ? error.message : '$error';
  if (m.contains('صلاحية') || m.contains('انتهت')) return 'صلاحية الكود انتهت. اطلب كود جديد من شاشة الأجهزة في المروه.';
  if (m.contains('كود') || m.contains('التهيئة')) return 'الكود مش صح. راجع الكود وجرّب تاني.';
  if (m.contains('محاولات')) return 'محاولات كتير. استنى شوية واطلب كود جديد من المروه.';
  return 'مش قادر أوصل لالمروه. اتأكد من العنوان ومن الشبكة وجرّب تاني.';
}

/// The day and the time an operation happened. A refused invoice is dated, not only timed: «امتى ده حصل؟»
/// is the first question a manager asks about a row that is still waiting.
String dateTimeText(DateTime? d) {
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
}

/// One line of the operation log: what the till sent, what became of it, and the office's own reason.
class KayanOp {
  const KayanOp({required this.kind, required this.ref, required this.status, required this.reason, required this.message, required this.at});
  final String kind;
  final String? ref;
  final String status;
  final String? reason, message;
  final DateTime? at;

  static KayanOp? fromJson(Object? json) {
    if (json is! Map) return null;
    final j = Map<String, dynamic>.from(json);
    return KayanOp(
      kind: '${j['kind'] ?? ''}',
      ref: j['ref'] == null ? null : '${j['ref']}',
      status: '${j['status'] ?? ''}',
      reason: j['reason'] as String?,
      message: j['message'] as String?,
      at: DateTime.tryParse('${j['at']}')?.toLocal(),
    );
  }
}

/// The log as the screen shows it, newest first.
List<KayanOp> kayanOps(Object? json) {
  final out = <KayanOp>[];
  for (final row in (json as List?) ?? const []) {
    final op = KayanOp.fromJson(row);
    if (op != null) out.add(op);
  }
  return out;
}

/// What the operation was, in the till's words.
String opKindText(String kind) => switch (kind) {
      'sale' => 'فاتورة',
      'return' => 'مرتجع',
      'count' => 'جرد',
      'conn' => 'الاتصال',
      'full' => 'مزامنة كاملة',
      _ => 'عملية',
    };

/// What became of it: sent, taken by the office, or refused.
String opStatusText(String status) => switch (status) {
      'ok' => 'نجحت',
      'sent' => 'اتبعتت ولسه مستنية رد',
      _ => 'فشلت',
    };

String clockText(DateTime? d) {
  if (d == null) return 'لسه ماحصلش';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}';
}

/// Reads the short state on a timer, so the till's header always tells the truth without anyone pressing anything.
class KayanPoller extends ChangeNotifier {
  KayanPoller(this.api, {this.every = const Duration(seconds: 10), SendAttemptStore? store})
      : store = store ?? const PrefsSendAttemptStore();
  final Api api;
  final Duration every;
  /// مكان آخر محاولة إرسال. الاختبار بيدّي واحد في الذاكرة.
  final SendAttemptStore store;
  /// آخر محاولة إرسال، معروضة على الشاشة زي ما هي.
  SendAttempt? lastAttempt;
  KayanState state = KayanState.off;
  bool get running => _timer != null;
  StreamSubscription<void>? _timer;

  Future<void> refresh() async {
    try {
      final r = await api.get('/kayan/state', timeout: const Duration(seconds: 8));
      final next = KayanState.fromJson(r);
      final cameBack = next.configured && next.connected && !state.connected;
      if (next.configured != state.configured || next.connected != state.connected || next.pending != state.pending || next.failed != state.failed || next.decisions != state.decisions) {
        state = next;
        notifyListeners();
      }
      // the office is reachable again: send what waited and take the newest prices and balances at once
      if (cameBack) unawaited(_catchUp());
    } on Object catch (error) {
      // a server that is off is not an error at the till: the next tick tries
      // again, but the reason is written down instead of disappearing.
      debugPrint('KAYAN state read failed: $error');
    }
    // and the till's own screens follow the shop's data, whatever changed it
    await api.pollVersion();
  }

  /// Sends what waited and reads the office now, without waiting for the next tick.
  Future<void> catchUp() => _catchUp();

  Future<void> _catchUp() async {
    try {
      await api.post('/kayan/sync', const <String, dynamic>{}, const Duration(seconds: 25));
      await _record(SendAttempt(at: DateTime.now(), ok: true));
    } catch (error) {
      // The attempt is written down before anything else: a send that never
      // arrived is the one the office cannot report, so the till keeps it.
      await _record(SendAttempt(at: DateTime.now(), ok: false, reason: sendFailureReason(error)));
      debugPrint('LAST SEND: محاولة الإرسال فشلت: $error');
    }
    await refresh();
    await api.pollVersion();
  }

  /// يسجّل المحاولة في الذاكرة وعلى القرص، ويبلّغ الشاشة.
  Future<void> _record(SendAttempt attempt) async {
    lastAttempt = attempt;
    await store.write(attempt);
    notifyListeners();
  }

  /// يقرأ آخر محاولة محفوظة عند فتح البرنامج، قبل أي محاولة جديدة.
  Future<void> loadLastAttempt() async {
    final saved = await store.read();
    if (saved == null) return;
    lastAttempt = saved;
    notifyListeners();
  }

  void start() {
    if (_timer != null) return;
    _timer = Stream.periodic(every).listen((_) => refresh());
    unawaited(loadLastAttempt());
    refresh();
    // the app has just opened: flush anything that waited while it was closed
    unawaited(_catchUp());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

/// An item of the office's catalogue as the last sync left it. Read only: the
/// till sells Lite's own items, and this is what the cashier may look at.
class KayanItem {
  const KayanItem({required this.kayanId, this.code, this.barcode, this.nameAr, this.nameEn, this.unit, this.pricePiasters = 0, this.stock = 0});
  final String kayanId;
  final String? code, barcode, nameAr, nameEn, unit;
  final int pricePiasters, stock;

  String get name {
    final ar = (nameAr ?? '').trim();
    if (ar.isNotEmpty) return ar;
    final en = (nameEn ?? '').trim();
    return en.isNotEmpty ? en : kayanId;
  }

  static KayanItem fromJson(Map<String, dynamic> j) => KayanItem(
        kayanId: '${j['kayanId'] ?? ''}',
        code: j['code'] as String?,
        barcode: j['barcode'] as String?,
        nameAr: j['nameAr'] as String?,
        nameEn: j['nameEn'] as String?,
        unit: j['unit'] as String?,
        pricePiasters: (j['pricePiasters'] as num?)?.toInt() ?? 0,
        stock: (j['stock'] as num?)?.toInt() ?? 0,
      );
}

/// A customer of the office as the last sync left him. Read only.
class KayanCustomer {
  const KayanCustomer({required this.kayanId, this.code, this.nameAr, this.nameEn, this.phone});
  final String kayanId;
  final String? code, nameAr, nameEn, phone;

  String get name {
    final ar = (nameAr ?? '').trim();
    if (ar.isNotEmpty) return ar;
    final en = (nameEn ?? '').trim();
    return en.isNotEmpty ? en : kayanId;
  }

  static KayanCustomer fromJson(Map<String, dynamic> j) => KayanCustomer(
        kayanId: '${j['kayanId'] ?? ''}',
        code: j['code'] as String?,
        nameAr: j['nameAr'] as String?,
        nameEn: j['nameEn'] as String?,
        phone: j['phone'] as String?,
      );
}

/// The office's catalogue, as the last sync left it. Read only.
Future<List<KayanItem>> fetchKayanItems(Api api, {String q = ''}) async {
  final r = await api.get('/kayan/items${q.trim().isEmpty ? '' : '?q=${Uri.encodeQueryComponent(q.trim())}'}');
  if (r is! List) return const [];
  return [for (final row in r) if (row is Map) KayanItem.fromJson(Map<String, dynamic>.from(row))];
}

/// The office's customers, as the last sync left them. Read only.
Future<List<KayanCustomer>> fetchKayanCustomers(Api api, {String q = ''}) async {
  final r = await api.get('/kayan/customers${q.trim().isEmpty ? '' : '?q=${Uri.encodeQueryComponent(q.trim())}'}');
  if (r is! List) return const [];
  return [for (final row in r) if (row is Map) KayanCustomer.fromJson(Map<String, dynamic>.from(row))];
}

/// The words a paired till refuses with (1068 v5, 1.2/1.3/1.4). Two lines each:
/// the problem, then the fix. Nothing here is shown on a standalone till.
class PairedText {
  static const priceEdit =
      'المشكلة: أسعار الأصناف بتيجي من المروه، وتعديلها من اللايت مقفول.\n'
      'طريقة التصحيح: عدّل السعر في المروه، وبعد التحديث هتلاقيه هنا.';
  static const addItem =
      'المشكلة: إضافة الأصناف من اللايت مقفولة، والأصناف بتتضاف في المروه.\n'
      'طريقة التصحيح: ضيف الصنف في المروه، وبعد التحديث هتلاقيه في القايمة.';
  static const removeItem =
      'المشكلة: حذف الأصناف وإيقافها من المروه بس، واللايت بيقرأ منها.\n'
      'طريقة التصحيح: وقّف الصنف من شاشة الأصناف في المروه.';
  /// 5.7: the read itself failed; the till runs on its own copy.
  static const refreshFailed =
      'المشكلة: اللايت مش قادر يقرأ من المروه، والنسخة المحلية هي اللي شغالة.\n'
      'طريقة التصحيح: راجع الاتصال بالمروه، والتحديث هيرجع لوحده بعد ما يتصل.';
  /// 5.8: the customer copy is older than 24 hours (409 row 165). A note, never a lock.
  static const stale24h =
      'المشكلة: بيانات العملاء قديمة.\n'
      'طريقة التصحيح: المزامنة عند الاتصال.';
  static const otherWarehouse =
      'المشكلة: البيع من مخزن المحل بس، ومخزن الفرع للعرض مش للبيع.\n'
      'طريقة التصحيح: اختار مخزن المحل في شاشة الكاشير، وبعدها كمّل البيع.';
}

/// One line of a transfer the office is sending: the office's item and quantity.
class KayanNoticeLine {
  const KayanNoticeLine({this.code, this.nameAr, this.quantity = ''});
  final String? code, nameAr;
  final String quantity;
  String get label => '${(nameAr ?? '').trim().isEmpty ? (code ?? '') : nameAr}${(code ?? '').isEmpty ? '' : ' ($code)'} × $quantity';
  static KayanNoticeLine fromJson(Map<String, dynamic> j) => KayanNoticeLine(
        code: j['code']?.toString(),
        nameAr: j['nameAr']?.toString(),
        quantity: '${j['quantity'] ?? ''}',
      );
}

/// A transfer addressed to this till's warehouse, as the office answered.
/// Read only: the receipt is approved in the office by a manager account.
class KayanNotice {
  const KayanNotice({required this.id, required this.state, this.documentNumber, this.bodyAr, this.messageAr, this.createdAt, this.lines = const []});
  final String id;
  /// WAITING, RECEIVED, PARTIAL or CANCELLED.
  final String state;
  final String? documentNumber, bodyAr, messageAr;
  final DateTime? createdAt;
  final List<KayanNoticeLine> lines;

  String get stateAr => const {
        'WAITING': 'مستني استلام',
        'RECEIVED': 'اتستلم',
        'PARTIAL': 'استلام جزئي',
        'CANCELLED': 'ملغي',
      }[state] ?? state;

  static KayanNotice fromJson(Map<String, dynamic> j) => KayanNotice(
        id: '${j['id'] ?? ''}',
        state: '${j['state'] ?? 'WAITING'}',
        documentNumber: j['documentNumber']?.toString(),
        bodyAr: j['bodyAr']?.toString(),
        messageAr: j['messageAr']?.toString(),
        createdAt: DateTime.tryParse('${j['createdAt']}')?.toLocal(),
        lines: [for (final row in (j['lines'] as List? ?? const [])) if (row is Map) KayanNoticeLine.fromJson(Map<String, dynamic>.from(row))],
      );
}

/// The till's alert centre, as the office last answered. `stale` means the
/// office could not be reached and this is the last copy it sent.
class KayanNoticeFeed {
  const KayanNoticeFeed({this.notices = const [], this.stale = false});
  final List<KayanNotice> notices;
  final bool stale;
}

Future<KayanNoticeFeed> fetchKayanNotices(Api api) async {
  final r = await api.get('/kayan/notices', timeout: const Duration(seconds: 12));
  if (r is! Map) return const KayanNoticeFeed();
  final j = Map<String, dynamic>.from(r);
  return KayanNoticeFeed(
    notices: [for (final row in (j['notices'] as List? ?? const [])) if (row is Map) KayanNotice.fromJson(Map<String, dynamic>.from(row))],
    stale: j['stale'] == true,
  );
}

/// One of the office's warehouses. `isShop` is the shop store this till sells
/// from: every other warehouse is for looking at and transferring from.
class KayanWarehouse {
  const KayanWarehouse({required this.id, this.code, this.nameAr, this.isShop = false, this.isActive = true});
  final String id;
  final String? code, nameAr;
  final bool isShop, isActive;
  String get name {
    final ar = (nameAr ?? '').trim();
    return ar.isNotEmpty ? ar : (code ?? id);
  }

  static KayanWarehouse fromJson(Map<String, dynamic> j) => KayanWarehouse(
        id: '${j['id'] ?? ''}',
        code: j['code']?.toString(),
        nameAr: j['nameAr']?.toString(),
        isShop: j['isShop'] == true,
        isActive: j['isActive'] != false,
      );
}

Future<List<KayanWarehouse>> fetchKayanWarehouses(Api api) async {
  final r = await api.get('/kayan/warehouses');
  if (r is! List) return const [];
  return [for (final row in r) if (row is Map) KayanWarehouse.fromJson(Map<String, dynamic>.from(row))];
}

/// Asks the office to move stock between two of its warehouses. The office
/// decides the stages and the receipt; the till only asks.
Future<Map<String, dynamic>> postKayanTransfer(Api api, {
  required String fromWarehouseId,
  required String toWarehouseId,
  required List<Map<String, dynamic>> lines,
  String note = '',
  String clientKey = '',
}) async {
  final r = await api.post('/kayan/transfers', {
    'fromWarehouseId': fromWarehouseId,
    'toWarehouseId': toWarehouseId,
    'lines': lines,
    if (note.trim().isNotEmpty) 'note': note.trim(),
    if (clientKey.trim().isNotEmpty) 'clientKey': clientKey.trim(),
  }, const Duration(seconds: 25));
  return r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};
}
