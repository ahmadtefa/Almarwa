import 'package:flutter/material.dart';
import 'dart:async';
import '../camera_scan_engine.dart';
import '../camera_scan_page.dart';
import '../images.dart';
import '../lan.dart' show serverLabel, localLanAddresses, LanAddress;
import '../qr_view.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import '../kayan.dart';
import '../kayan_directory.dart';
import '../cart.dart';
import '../held_picker.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import '../receipts.dart';
import '../whatsapp_receipt.dart';
import 'returns.dart';
import '../pending.dart';
import '../party_pick.dart';
import '../theme.dart';
import 'pending_sales.dart';
import 'table.dart';
import 'ui.dart';

class CashierScreen extends StatefulWidget {
  const CashierScreen({super.key, required this.api, this.kayan, this.camera, this.showCamera, this.lanAddresses});
  final Api api;
  /// كاميرا الموبايل: بتشتغل في المتصفح بس. الاختبار بيحط محرك مزيف هنا.
  final Future<CameraEngine?> Function()? camera;
  /// بيظهر زرار الكاميرا ولا لأ. الافتراضي: في نسخة الويب بس (وعلى الويندوز مفيش زرار ولا تغيير).
  final bool? showCamera;
  /// The optional KAYAN link. When the till is paired the side column shows
  /// the office's catalogue and customers, read only.
  final KayanPoller? kayan;
  /// قراءة عناوين الشبكة بتاعة الجهاز ده. الاختبار بيحط واحدة ثابتة مكانها.
  final Future<List<LanAddress>> Function()? lanAddresses;
  @override
  State<CashierScreen> createState() => _CashierScreenState();
}

class _CashierScreenState extends State<CashierScreen> {
  /// The bills open at the counter. Two is what a person can hold in his head
  /// at a busy till: a customer who forgot something, and the one behind him.
  /// F6 (تعليق) and F7 (استدعاء) keep working exactly as they did - a held bill
  /// is out of the way, not one of these two.
  static const maxOpen = 2;
  /// Ctrl+1..9 تختار الصنف السريع اللي بالرقم ده.
  static const _digitKeys = [
    LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7, LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
  ];
  final List<Cart> _open = [Cart()];
  int _active = 0;
  Cart get cart => _open[_active];
  set cart(Cart value) { _open[_active] = value; }
  final List<Cart> held = [];
  /// السطر الحالي في الفاتورة: اللي الكمية بتتعدل عليه بالكيبورد، وبيبان بلون وإطار مختلفين.
  int? _sel;
  /// آخر صنف دخل من القارئ: بيتكتب في شريط الإضافة كتأكيد بصري للمسح.
  CartLine? _lastScan;
  /// رسالة رفض البيع. بتفضل على الشاشة لحد ما الكاشير يقفلها: الكاشير محتاج يقراها ويعمل اللي فيها
  /// (يراجع الرصيد أو يستلم بضاعة)، مش إشعار بيختفي وهو لسه بيقرا.
  String? _saleError;
  int get _selIndex => cart.lines.isEmpty ? -1 : (_sel ?? cart.lines.length - 1).clamp(0, cart.lines.length - 1);
  final scan = TextEditingController();
  final focus = FocusNode();
  List<dynamic> results = [];
  List<dynamic> cats = [];
  /// الأصناف اللي بتتباع أكتر، في شريط سريع فوق الجدول. الضغط أو Ctrl+الرقم بيضيفها.
  List<dynamic> quick = [];
  int? catId;
  /// «جملة» on the till: lines added while it is on are priced from the wholesale list and recorded as wholesale.
  bool wholesale = false;
  /// التقسيط مفعّل للفاتورة دي: الباقي بيتقسم أقساط على العميل.
  /// التقسيط: عدد الشهور اللي اختاره الكاشير (null = فاتورة عادية). الشهور هي اللي بتحدد سعر التقسيط.
  int? installmentMonths;
  bool get installmentsOn => installmentMonths != null;
  Map<String, dynamic> shop = {'shopName': '', 'receiptFooter': ''};
  /// Item cost per selling unit, remembered as items are added. Only present for users with the cost permission; the server strips it for everyone else.
  final Map<String, int> _costs = {};
  /// رصيد كل صنف زي ما السيرفر قاله آخر مرة (بالوحدة الأساسية: قطعة، أو جرام للموزون).
  /// بنستخدمه عشان الكاشير يعرف إن الكمية عدّت الرصيد وهو لسه بيختار، مش بعد ما يدوس «دفع».
  final Map<int, int> _stock = {};
  /// معامل بيع السطر: كرتونة = 12 قطعة مثلًا، فالكمية بتتحوّل للوحدة الأساسية قبل ما تتقارن بالرصيد.
  final Map<String, int> _factors = {};
  String? logoB64;
  PrintPrefs pp = PrintPrefs();
  ShopInfo get shopInfo => ShopInfo.fromSettings(shop, logoB64);
  /// طابور الفواتير اللي اتدفعت والسيرفر مكانش واصل. الكاشير بيكمل بيع عادي،
  /// وكل فاتورة بتتحفظ بمفتاحها، والطابور بيتحاول لوحده كل 15 ثانية.
  final List<PendingSale> _queue = [];
  /// شاشة العرض للعميل: لما تتشغل على الجهاز ده، الفاتورة الحالية بتتبعت للسيرفر كل
  /// ثانية (لو اتغيرت بس)، والتلفزيون بيعرضها من رابط ثابت فيه مفتاح النشاط.
  bool _tvOn = false;
  Timer? _tvTimer;
  String? _tvKey;
  String _tvSig = '';
  Timer? _retryTimer;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_hwKey);
    _loadHeld();
    _loadCats();
    _loadQuick();
    widget.api.dataVersion.addListener(_loadCats);
    widget.api.dataVersion.addListener(_loadQuick);
    widget.api.dataVersion.addListener(_reloadResults);
    widget.api.get('/settings').then((s) { if (mounted && s is Map<String, dynamic>) setState(() => shop = s); }).catchError((_) {});
    widget.api.get('/settings/logo').then((s) { if (mounted && s is Map<String, dynamic>) setState(() => logoB64 = s['data'] as String?); }).catchError((_) {});
    PrintPrefs.load().then((v) { if (mounted) pp = v; });
    _loadQueue();
    _loadTv();
  }

  /// الجهاز ده شغّل شاشة العرض قبل كده؟ الاختيار بيتحفظ، والكاشير بيلاقيها شغالة بعد إعادة التشغيل.
  Future<void> _loadTv() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted || !(p.getBool('tvDisplayOn') ?? false)) return;
      setState(() => _tvOn = true);
      _startTv();
    } catch (_) {}
  }

  void _startTv() {
    _tvTimer?.cancel();
    _tvTimer = Timer.periodic(const Duration(seconds: 1), (_) => _pushTv());
  }

  /// بيبعت الفاتورة للسيرفر لو اتغيرت. لو الإرسال فشل، بنعيد في الثانية اللي بعدها.
  Future<void> _pushTv() async {
    final sig = ['${shop['shopName'] ?? ''}', cart.total, cart.lines.length,
      ...cart.lines.map((l) => '${l.itemId}:${l.unitId}:${l.qty}:${l.total}')].join('|');
    if (sig == _tvSig) return;
    try {
      final r = await widget.api.post('/display/live', {
        'shopName': '${shop['shopName'] ?? ''}',
        'lines': cart.lines.length,
        'totalPiasters': cart.total,
        'items': [for (final l in cart.lines) {'name': l.label, 'qty': fmtQty(l.isWeight, l.qty), 'totalPiasters': l.total}],
      });
      if (r is Map && r['key'] != null) _tvKey = '${r['key']}';
      // العنوان القصير (/tv/<6 حروف>) اللي بيتكتب على التلفزيون بدل المفتاح الطويل
      if (r is Map && r['short'] != null) _tvShort = '${r['short']}';
      _tvSig = sig;
    } catch (_) {/* الشاشة مش أساسية للبيع: لو السيرفر مش واصل بنحاول تاني بعد شوية */}
  }

  /// عنوان الشاشة اللي بيتعرض: على جهاز السيرفر نفسه العنوان بيكون `localhost`،
  /// والتلفزيون على الشبكة مش بيفتحه. فبنجيب عنوان الشبكة الحقيقي بدل `localhost`.
  String? _tvHost;
  /// `/tv/<code>` من السيرفر: بيتغيّر مع المفتاح، وبيتكتب على التلفزيون بدل اللينك الطويل.
  String? _tvShort;

  Future<String> _resolveTvHost() async {
    final base = Uri.tryParse(widget.api.baseUrl);
    final host = base?.host ?? '';
    if (host.isNotEmpty && host != 'localhost' && host != '127.0.0.1') return host;
    try {
      final mine = await (widget.lanAddresses ?? localLanAddresses)();
      if (mine.isNotEmpty) return mine.first.ip;
    } catch (_) {}
    return host;
  }

  String _tvUrlFor(String host) {
    final base = Uri.tryParse(widget.api.baseUrl);
    final port = base != null && base.hasPort ? base.port : 3100;
    return 'http://$host:$port/display?k=${_tvKey ?? ''}';
  }

  /// العنوان القصير على نفس الجهاز/المنفذ، ولو السيرفر لسه مابعتش الكود بنرجع للطويل.
  String? _tvShortFor(String host) {
    final short = _tvShort;
    if (short == null || short.isEmpty) return null;
    final base = Uri.tryParse(widget.api.baseUrl);
    final port = base != null && base.hasPort ? base.port : 3100;
    return 'http://$host:$port$short';
  }

  /// اللي بيتعرض ويكتب على التلفزيون: القصير لو موجود، وإلا الطويل.
  String _tvPrimaryFor(String host) => _tvShortFor(host) ?? _tvUrlFor(host);

  String get _tvUrl => _tvPrimaryFor(_tvHost ?? Uri.tryParse(widget.api.baseUrl)?.host ?? 'localhost');
  /// اللينك الكامل بالمفتاح: بيتعرض تحت كمرجع (وللينكات القديمة).
  String get _tvUrlFull => _tvUrlFor(_tvHost ?? Uri.tryParse(widget.api.baseUrl)?.host ?? 'localhost');

  /// اللينك المحلي: بيتعرض تحت كمرجع لجهاز السيرفر نفسه لما نكون اخترنا عنوان الشبكة.
  String? get _tvUrlLocal {
    final base = Uri.tryParse(widget.api.baseUrl);
    final host = base?.host ?? '';
    if (host.isEmpty || host == _tvHost) return null;
    if (host != 'localhost' && host != '127.0.0.1') return null;
    return _tvPrimaryFor(host);
  }

  /// زرار شاشة العرض: بيشغّلها على الجهاز ده ويعرض الرابط اللي يتفتح على التلفزيون.
  Future<void> _tvDialog() async {
    if (!_tvOn) {
      final on = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
        title: const Text('شاشة العرض للعميل'),
        content: const Text('بتشغّل شاشة على التلفزيون أو تابلت قدام العميل، بتعرض الأصناف والإجمالي لحظة بلحظة.\n\n'
            'بعد ما تشغّلها هيطلع لك رابط، افتحه في متصفح التلفزيون مرة واحدة ويفضل شغال.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('tvEnable'), onPressed: () => Navigator.pop(ctx, true), child: const Text('شغّلها')),
        ],
      ));
      if (on != true) return;
      setState(() => _tvOn = true);
      _tvHost = await _resolveTvHost(); // عنوان الشبكة قبل المفتاح: اللينك بيتعرض مرة واحدة صح
      await _pushTv(); // نجيب المفتاح من السيرفر
      try { (await SharedPreferences.getInstance()).setBool('tvDisplayOn', true); } catch (_) {}
      _startTv();
      if (!mounted) return;
    }
    _tvHost ??= await _resolveTvHost();
    if (!mounted) return;
    final localUrl = _tvUrlLocal;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(scrollable: true,
      title: const Text('شاشة العرض شغالة'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('افتح الرابط ده في متصفح التلفزيون أو التابلت اللي قدام العميل:'),
        const SizedBox(height: 8),
        SelectableText(_tvUrl, key: const Key('tvUrl'), style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        Center(child: QrView(data: _tvUrl, size: 150)),
        if (_tvShort != null) ...[
          const SizedBox(height: 6),
          const Text('اللينك الكامل بالمفتاح (للينكات القديمة):', style: TextStyle(fontSize: 12)),
          SelectableText(_tvUrlFull, key: const Key('tvUrlFull'), textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
        ],
        if (localUrl != null) ...[
          const SizedBox(height: 10),
          const Text('وعلى جهاز السيرفر نفسه:', style: TextStyle(fontSize: 12)),
          SelectableText(localUrl, key: const Key('tvUrlLocal'), textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
        ],
        const SizedBox(height: 10),
        // المفتاح بيتحفظ على التلفزيون، فمحتاجين طريق لتغييره لو حد شافه: المفتاح والكود القديم يموتوا فورًا.
        TextButton.icon(key: const Key('tvRotate'), icon: const Icon(Icons.refresh, size: 18),
          label: const Text('مفتاح جديد للشاشة'),
          onPressed: () async {
            try {
              final r = await widget.api.post('/display/rotate', const <String, dynamic>{});
              if (r is Map && r['key'] != null) {
                setState(() { _tvKey = '${r['key']}'; _tvShort = r['short'] == null ? _tvShort : '${r['short']}'; _tvSig = ''; });
                setDialogState(() {});
              }
            } catch (_) {/* الشبكة قطعت: المفتاح القديم لسه شغال، والمحاولة التانية بتعيد */}
          }),
        const SizedBox(height: 8),
        const Text('لو الرابط فيه فراغات أو ناقص، اتأكد إن السيرفر شغال وإن التلفزيون على نفس الشبكة.', style: TextStyle(fontSize: 12)),
      ]),
      actions: [
        TextButton(key: const Key('tvDisable'), onPressed: () async {
          setState(() { _tvOn = false; _tvSig = ''; });
          _tvTimer?.cancel(); _tvTimer = null;
          try { (await SharedPreferences.getInstance()).setBool('tvDisplayOn', false); } catch (_) {}
          if (ctx.mounted) Navigator.pop(ctx);
        }, child: const Text('اقفلها على الجهاز ده')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام')),
      ],
    )));
    _refocus();
  }

  /// الفواتير المستنية من مرة فاتت (البرنامج اتقفل والسيرفر لسه مش واصل): ترجع للطابور وبنكمل.
  Future<void> _loadQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = <PendingSale>[];
      final raw = prefs.getString('pendingSales');
      if (raw != null) {
        for (final j in jsonDecode(raw) as List) {
          final p = PendingSale.fromJson(j);
          if (p != null) list.add(p);
        }
      }
      // النسخة القديمة كانت بتحفظ فاتورة واحدة بس: ننقلها للطابور بدل ما تضيع
      final oldOne = prefs.getString('pendingSale');
      if (oldOne != null) {
        try {
          final j = jsonDecode(oldOne) as Map<String, dynamic>;
          final p = PendingSale.fromJson({'sale': j['sale'], 'cart': j['cart'], 'at': DateTime.now().toIso8601String()});
          if (p != null) list.add(p);
        } catch (error) { debugPrint('legacy pendingSale could not be read: $error'); }
        await prefs.remove('pendingSale');
      }
      final lastSync = DateTime.tryParse(prefs.getString('lastSyncAt') ?? '');
      if (!mounted) return;
      setState(() { _queue..clear()..addAll(list); _lastSync = lastSync; });
      if (_queue.isNotEmpty) _startRetry();
    } catch (_) {/* ملف مش مقروء: البيع يكمل عادي */}
  }

  Future<void> _saveQueue() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('pendingSales', jsonEncode([for (final s in _queue) s.toJson()]));
    } catch (error) {/* مش قادرين نكتب: الفاتورة لسه في الذاكرة والطابور شغال، بس الفشل يتسجل ما يضيعش */
      debugPrint('pendingSales save failed: $error');
    }
  }

  /// الفاتورة ما وصلتش للسيرفر: بتتحفظ في الطابور وتخرج من الشاشة، والكاشير بيكمل بيع عادي.
  void _enqueue(Map<String, dynamic> payload) {
    final p = PendingSale(payload: payload, cart: cart, at: DateTime.now());
    setState(() { _queue.add(p); cart = Cart(); _sel = null; });
    _saveQueue();
    _startRetry();
    // مفيش رسالة تانية: الشريط الأحمر بيقول اللي حصل، وسطر آخر مزامنة جنبه
  }

  /// صيغة العدد بالعربي: فاتورة واحدة، فاتورتين، ٣ فواتير، ١١ فاتورة.
  /// عدد صريح دايماً: «1 فاتورة مستنية» و«5 فواتير مستنية» — مش كلام من غير رقم.
  static String pendingWord(int n) => n == 1 ? '1 فاتورة مستنية' : '$n فواتير مستنية';

  /// آخر مرة السيرفر استلم فيها فاتورة: بيتكتب في سطر «آخر مزامنة».
  DateTime? _lastSync;
  String get _lastSyncText {
    final t = _lastSync;
    if (t == null) return 'غير متصل · لسه مفيش مزامنة';
    return 'غير متصل · آخر مزامنة ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _markSynced() async {
    final now = DateTime.now();
    if (mounted) setState(() => _lastSync = now);
    try { (await SharedPreferences.getInstance()).setString('lastSyncAt', now.toIso8601String()); } catch (error) { debugPrint('lastSyncAt save failed: $error'); }
  }

  void _startRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer.periodic(const Duration(seconds: 15), (_) => _retryQueue());
  }

  /// بيسجل الطابور بالترتيب. أول فاتورة السيرفر رفضها بتتعلّم «محتاجة مراجعة» وبنقف،
  /// عشان ما نضربش السيرفر بفاتورة مرفوضة كل 15 ثانية.
  Future<void> _retryQueue() async {
    if (_retrying || _queue.isEmpty) return;
    _retrying = true;
    var done = 0;
    try {
      while (_queue.isNotEmpty) {
        final p = _queue.first;
        if (p.error != null) break;
        dynamic sale;
        try {
          sale = await widget.api.post('/sales', p.payload);
        } on ApiError catch (e) {
          if (e.status == 0) return; // لسه مفيش شبكة: نحاول في المرة الجاية
          p.error = e.message;
          await _saveQueue();
          if (mounted) toast(context, 'فاتورة في الطابور محتاجة مراجعة: ${e.message}', error: true);
          return;
        } catch (_) { return; }
        _queue.removeAt(0);
        done++;
        await _saveQueue();
        await _markSynced();
        await _reloadResults();
        if (mounted) toast(context, 'اتسجلت الفاتورة رقم ${fmtInvNo(sale['number'])} — تقدر تطبعها من شاشة الفواتير.');
      }
    } finally {
      _retrying = false;
      if (done > 0 && mounted) setState(() {});
      if (_queue.isEmpty) { _retryTimer?.cancel(); _retryTimer = null; }
    }
  }

  /// شاشة المستني: كل فاتورة بإجماليها وحالتها، ومحاولة واحدة أو للكل، وشيل اللي مش هتتحسب.
  Future<void> _openPending() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PendingSalesScreen(
      queue: _queue,
      onRetry: (p) async {
        try {
          final sale = await widget.api.post('/sales', p.payload);
          _queue.remove(p);
          await _saveQueue();
          await _markSynced();
          if (mounted) toast(context, 'اتسجلت الفاتورة رقم ${fmtInvNo(sale['number'])} — تقدر تطبعها من شاشة الفواتير.');
        } on ApiError catch (e) {
          if (e.status == 0) { if (mounted) toast(context, 'لسه مفيش اتصال بالسيرفر. جرّب تاني بعد شوية.', error: true); return; }
          p.error = e.message;
          await _saveQueue();
          if (mounted) toast(context, e.message, error: true);
        }
      },
      onRetryAll: () async {
        for (final p in _queue) { p.error = null; }
        await _saveQueue();
        await _retryQueue();
      },
      onForget: (p) async { _queue.remove(p); await _saveQueue(); if (mounted) setState(() {}); },
    )));
    if (mounted) setState(() {});
    _refocus();
  }

  /// بيرجّع المؤشر لخانة المسح — على الديسكتوب بس.
  /// على الموبايل الخانة ماسكة الفوكس معناها كيبورد مفتوح بيغطي نص الشاشة، وكان بيرجع لوحده
  /// بعد كل صنف حتى لو الكاشير قفله. فالفوكس على الموبايل بيتفتح بس لما الكاشير يلمس الخانة.
  void _refocus() {
    if (mounted && !_narrow) focus.requestFocus();
  }

  /// بيقفل الكيبورد من غير ما يلمس حاجة تانية (زرار تصغير الكيبورد أو لمسة بره الخانة).
  void _dismissKeyboard() {
    if (focus.hasFocus) focus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// بيسجّل رصيد الصنف ومعاملات وحداته من الرد اللي جه من السيرفر (باركود، بحث، سريع).
  void _rememberStock(Map<String, dynamic> i) {
    final id = (i['id'] as num?)?.toInt();
    if (id == null) return;
    final s = (i['stock'] as num?)?.toInt();
    if (s != null) _stock[id] = s;
    _factors['$id:0'] = 1;
    final su = i['sellUnit'] as Map<String, dynamic>?;
    if (su != null) _factors['$id:${su['id']}'] = (su['factor'] as num?)?.toInt() ?? 1;
    for (final u in (i['units'] as List? ?? const [])) {
      final m = u as Map<String, dynamic>;
      _factors['$id:${m['id']}'] = (m['factor'] as num?)?.toInt() ?? 1;
    }
  }

  /// أول صنف في الفاتورة كميته أكبر من رصيده، بنفس جملة السيرفر وحلّها.
  /// بتتحسب مع كل إضافة وكل تغيير كمية: الكاشير يشوفها وهو بيختار، و«دفع» يفضل آخر حارس.
  String? _stockProblem() {
    final need = <int, int>{};
    for (final l in cart.lines) {
      final f = _factors['${l.itemId}:${l.unitId ?? 0}'] ?? 1;
      need[l.itemId] = (need[l.itemId] ?? 0) + l.qty * f;
    }
    for (final l in cart.lines) {
      final have = _stock[l.itemId];
      if (have == null) continue; // رصيده مش معروف: السيرفر هو اللي بيحكم وقت الدفع
      if (need[l.itemId]! > have) {
        return 'الكمية المطلوبة من «${l.name}» أكبر من الرصيد ($have). قلّل الكمية أو سجّل استلام بضاعة الأول.';
      }
    }
    return null;
  }

  /// بعد أي إضافة أو تغيير كمية: لو السطر عدّى الرصيد، الرسالة بتظهر في نفس اللحظة.
  /// [before] هي الرسالة اللي كانت على الشاشة قبل التغيير، عشان ما تتكررش مع كل ضغطة وهي أصلاً ظاهرة.
  void _stockCheck(String? before) {
    final now = _stockProblem();
    if (now != null && now != before && mounted) toast(context, now, error: true);
  }

  /// الأصناف اللي الشاشة شافتها: بتحتاجها شرائح سعر الكمية لما الكمية تتغيّر.
  final Map<int, Map<String, dynamic>> _seen = {};

  /// سعر شريحة الكمية: أعلى شريحة الكمية وصلت لها. من غير شرائح = السعر اللي على الصنف.
  int? _tierPrice(Map<String, dynamic>? it, int qty) {
    final tiers = (it?['priceTiers'] as List?) ?? const [];
    int? best;
    var bestMin = -1;
    for (final t in tiers) {
      final m = (t['minQty'] as num?)?.toInt() ?? 0, p = (t['pricePiasters'] as num?)?.toInt();
      if (p == null || p <= 0) continue;
      if (qty >= m && m > bestMin) { bestMin = m; best = p; }
    }
    return best;
  }

  /// كل تغيير كمية في الشاشة بيعدي من هنا، فالتحذير بيطلع مع نفس الضغطة مش بعدها.
  void _setQty(CartLine l, int q) {
    final before = _stockProblem();
    final tier = l.priceList == 'RETAIL' && l.unitId == null ? _tierPrice(_seen[l.itemId], q) : null;
    setState(() => cart.setQty(l.itemId, q, unitId: l.unitId, price: tier ?? _seen[l.itemId]?['pricePiasters'] as int?));
    _stockCheck(before);
  }

  Future<void> _addItem(Map<String, dynamic> i) async {
    final stockBefore = _stockProblem();
    _rememberStock(i);
    if (i['id'] is int) _seen[i['id'] as int] = i;
    final isW = i['unitType'] == 'WEIGHT';
    final viaScale = i['viaScale'] == true; // the weight came off a scale label, not off a code on the product
    var qty = 1;
    // a carton/roll barcode already says which unit; otherwise an item with extra units asks once
    Map<String, dynamic>? unit = i['sellUnit'] as Map<String, dynamic>?;
    final units = (i['units'] as List? ?? []).cast<Map<String, dynamic>>();
    if (unit == null && units.isNotEmpty && !isW) {
      final pick = await showDialog<Map<String, dynamic>?>(context: context, builder: (ctx) => SimpleDialog(
        title: Text('${i['name']} - بتبيع بإيه؟'),
        children: [
          SimpleDialogOption(key: const Key('unitBase'), onPressed: () => Navigator.pop(ctx, <String, dynamic>{}), child: Text('${i['unit'] ?? 'قطعة'}  -  ${fmtMoney(i['pricePiasters'])}')),
          for (final u in units) SimpleDialogOption(key: Key('unit-${u['id']}'), onPressed: () => Navigator.pop(ctx, u), child: Text('${u['name']} (${u['factor']})  -  ${fmtMoney(u['pricePiasters'])}')),
        ]));
      _refocus();
      if (pick == null) return;
      if (pick.isNotEmpty) unit = pick;
    }
    final wPrice = (i['wholesalePricePiasters'] as int?) ?? 0;
    final useWholesale = wholesale && wPrice > 0;
    // سعر شريحة الكمية بيدخل بدل سعر الرف، والشاشة بتعرض نفس اللي السيرفر هيحاسب بيه.
    // المهم الكمية بعد الإضافة: مسحة تانية بتزيد الكمية، فممكن تدخل شريحة جديدة.
    final already = cart.lines.where((l) => l.itemId == i['id'] && l.unitId == null).fold<int>(0, (a, l) => a + l.qty);
    final tierPrice = useWholesale ? null : _tierPrice(i, already + qty);
    final listPrice = useWholesale ? wPrice : (tierPrice ?? (i['pricePiasters'] as int));
    final listName = useWholesale ? 'WHOLESALE' : 'RETAIL';
    final baseCost = i['costPiasters'] as int?;
    if (baseCost != null) _costs['${i['id']}'] = baseCost;
    if (unit != null) {
      if (baseCost != null) _costs['${i['id']}:${unit['id']}'] = baseCost * (unit['factor'] as int? ?? 1);
      setState(() {
        cart.add(i['id'], i['name'], unit!['pricePiasters'], unitId: unit['id'], unitName: unit['name'], code: '${unit['barcode'] ?? i['barcode'] ?? '#${i['id']}'}', priceList: wholesale ? 'WHOLESALE' : 'RETAIL', blind: i['noReceiptOrValue'] == true);
        _refreshInstalment();
        _markCurrent(i['id']);
        final k = cart.lines.indexWhere((l) => l.itemId == i['id']);
        if (k >= 0) _scannedOk(cart.lines[k]);
      });
      _stockCheck(stockBefore);
      return;
    }
    if (isW) {
      final scaled = i['scaleWeightGrams'] as int?; // a scale label already carries the weight
      if (scaled != null) { qty = scaled; }
      else {
        // بيع بالمبلغ: الزبون يقول «هات بـ٥٠ جنيه» — المبلغ بيتحوّل لوزن بسعر الكيلو،
        // والحوار بيوري الإجمالي قبل التأكيد. الوزن اليدوي زي ما هو في نفس الحوار.
        final w = await askWeightOrAmount(context, 'الوزن - ${i['name']}', pricePerKgPiasters: listPrice);
        _refocus();
        if (w == null) return;
        qty = w.grams;
      }
    }
    setState(() {
      cart.add(i['id'], i['name'], listPrice, isWeight: isW, qty: qty, code: '${i['barcode'] ?? '#${i['id']}'}', priceList: listName, blind: i['noReceiptOrValue'] == true, viaScale: viaScale);
      _refreshInstalment();
      _markCurrent(i['id']);
      final k = cart.lines.indexWhere((l) => l.itemId == i['id']);
      if (k >= 0) _scannedOk(cart.lines[k]);
    });
    _stockCheck(stockBefore);
  }

  /// تأكيد المسح: صوت قصير من النظام، وسطر في شريط الإضافة بيقول إيه اللي دخل وبكام،
  /// عشان الكاشير يعرف من غير ما يبص على الجدول. لو الجهاز مفيهوش صوت، السطر بيفضل.
  void _scannedOk(CartLine line) {
    try { SystemSound.play(SystemSoundType.alert); } catch (_) {}
    _lastScan = line;
  }

  /// بعد الإضافة، السطر الحالي هو الصنف اللي لسه اتضاف (ولو اندمج مع سطر موجود، السطر ده).
  void _markCurrent(Object? itemId) {
    final k = cart.lines.indexWhere((l) => l.itemId == itemId);
    _sel = k >= 0 ? k : cart.lines.length - 1;
  }

  /// الكود مش صنف: يمكن يكون كارت دخول كاشير على نفس القارئ. بنسأل السيرفر قبل ما نعرض «سجّل الصنف»،
  /// عشان ما نفتحش خانة تسجيل صنف لصاحب كارت. بيرجع اسم صاحب الكارت، أو null لو مش كارت.
  Future<String?> _isStaffCard(String code) async {
    if (code.length < 4 || code.length > 64) return null;
    try {
      final r = await widget.api.get('/auth/badge-check?code=${Uri.encodeComponent(code)}');
      if (r is Map && r['isBadge'] == true) return '${r['name'] ?? ''}';
    } catch (_) {/* السيرفر مش واصل: نكمل بالمسار العادي */}
    return null;
  }

  /// An unknown barcode at the till: the cashier registers the item in one step and it lands in the cart.
  Future<void> _quickAdd(String code) async {
    if (!widget.api.can('items_edit')) {
      toast(context, 'الباركود $code مش مسجل، وتسجيل الأصناف مش من صلاحياتك. اطلب من المدير يسجّله من شاشة الأصناف بنفس الباركود، أو اضغط الصنف بالاسم.',
          error: true);
      _refocus();
      return;
    }
    final name = TextEditingController();
    final price = TextEditingController();
    final cost = TextEditingController();
    final qty = TextEditingController();
    final withCost = widget.api.can('cost');
    final withQty = widget.api.can('stock_manage');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('الباركود ده مش مسجل'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('الباركود: $code', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        const Text('سجّله هنا وهيتضاف للفاتورة على طول.'),
        const SizedBox(height: 12),
        TextField(key: const Key('quickName'), controller: name, autofocus: true,
          decoration: const InputDecoration(labelText: 'اسم الصنف', hintText: 'مثال: شيبسي كبير')),
        const SizedBox(height: 8),
        TextField(key: const Key('quickPrice'), controller: price, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'سعر البيع', hintText: '10.00')),
        if (withCost) ...[
          const SizedBox(height: 8),
          TextField(key: const Key('quickCost'), controller: cost, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'سعر التكلفة (اختياري)', hintText: '7.00')),
        ],
        if (withQty) ...[
          const SizedBox(height: 8),
          TextField(key: const Key('quickQty'), controller: qty, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'الكمية الموجودة في المخزن (اختياري)', hintText: '0')),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('quickSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('احفظ وضيف للفاتورة')),
      ]));
    final itemName = name.text.trim();
    final p = parseMoney(price.text);
    if (ok != true) { _refocus(); return; }
    if (itemName.isEmpty) {
      toast(context, 'اسم الصنف مطلوب.', error: true);
      _refocus();
      return;
    }
    if (p == null || p <= 0) {
      toast(context, 'سعر البيع غير صحيح. اكتب أرقام فقط مثل 10 أو 10.50، وأكبر من صفر.', error: true);
      _refocus();
      return;
    }
    final c = withCost && cost.text.trim().isNotEmpty ? parseMoney(cost.text) : null;
    // The stock field takes whole pieces. A typed fraction used to be dropped
    // without a word, so the item was created and the stock never arrived.
    int? q;
    if (withQty && qty.text.trim().isNotEmpty) {
      q = int.tryParse(qty.text.trim());
      if (q == null || q < 0) {
        toast(context, 'الكمية الافتتاحية لازم تكون عدد صحيح (مثال: 12). مش بنقبل كسر هنا.', error: true);
        _refocus();
        return;
      }
    }
    final Map<String, dynamic> created;
    try {
      final res = await widget.api.post('/items', {
        'name': itemName,
        'barcode': code,
        'pricePiasters': p,
        if (c != null) 'costPiasters': c,
      });
      created = (res as Map).cast<String, dynamic>();
      if (q != null && q > 0 && created['id'] != null) {
        await widget.api.post('/stock/receive', {'itemId': created['id'], 'qty': q});
      }
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
      _refocus();
      return;
    }
    if (!mounted) { _refocus(); return; }
    setState(() => results = []);
    await _addItem(created);
    _refocus();
  }

  Future<void> _loadCats() async {
    try {
      final c = await widget.api.get('/categories');
      if (!mounted) return;
      setState(() {
        cats = (c as List?) ?? [];
        if (catId != null && !cats.any((x) => x['id'] == catId)) { catId = null; results = []; }
      });
    } catch (_) {}
  }

  /// الأصناف السريعة: اللي المحل بيبيعها أكتر في آخر شهر (السيرفر بيرتّبها).
  Future<void> _loadQuick() async {
    try {
      final q = await widget.api.get('/items/quick?limit=12');
      if (!mounted) return;
      setState(() => quick = (q as List?) ?? []);
    } catch (_) {/* الشريط مش أساسي: لو مش جاي، الكاشير بيكمل بالباركود */}
  }

  /// الرصيد اللي تحت الصنف هو رصيد المكتب نفسه: أول ما يتغير (بيعة اتسجلت،
  /// استلام، تسوية) القايمة المفتوحة بتتقرا تاني، فالكاشير ما يوعدش عميل بحاجة
  /// مش على الرف.
  Future<void> _reloadResults() async {
    if (catId == null || results.isEmpty) return;
    final r = await guard(context, () => widget.api.get('/items?limit=500&categoryId=$catId'));
    if (!mounted || r == null) return;
    setState(() => results = r as List);
  }

  /// Shows every item of the chosen category so the cashier taps the one she wants (null = back to the cart).
  Future<void> _pickCategory(int? id) async {
    if (_narrow) { await _phoneCategory(id); return; }
    setState(() { catId = id; if (id == null) results = []; });
    if (id == null) { _refocus(); return; }
    final r = await guard(context, () => widget.api.get('/items?limit=500&categoryId=$id'));
    if (!mounted) return;
    if (r != null) {
      setState(() => results = r as List);
      if (r.isEmpty) toast(context, 'مفيش أصناف في التصنيف ده. ضيف أصناف ليه من شاشة الأصناف.', error: true);
    }
  }

  /// زرار الكاميرا في المتصفح: بيفتح نافذة صغيرة جوه الشاشة (مش شاشة كاملة)، والكود اللي بتقراه
  /// بيدخل نفس مسار الماسح بالظبط. لو الكاميرا مش ممكنة (مش https، أو المتصفح مش بيدعمها)
  /// بنقول السبب وبنفتح إدخال يدوي، مش زرار بيفضل يحاول.
  Future<void> _openCamera() async {
    final available = await (widget.camera ?? createCameraEngine)();
    if (!mounted) return;
    if (available == null) {
      await _manualCode('قراءة الباركود بالكاميرا شغالة في نسخة الويب بس. امسح بالماسح أو اكتب الكود في الخانة.');
      return;
    }
    // الكيبورد بيتقفل قبل ما الكاميرا تفتح: الكاميرا على كامل الشاشة، والكيبورد كان بيفضل مفتوح تحتها
    _dismissKeyboard();
    // الكاميرا شغالة على كامل الشاشة، وبتفضل شغالة بعد كل صنف: الكاشير بيمسح صنف ورا صنف ويقفلها بنفسه
    final unknown = await Navigator.of(context).push<String>(MaterialPageRoute<String>(fullscreenDialog: true, builder: (_) => CameraScanPage(
      makeEngine: () async => available,
      onCode: (code) => _submit(code, fromCamera: true),
      itemCount: () => cart.lines.length,
      lines: () => List<CartLine>.of(cart.lines),
      onQty: (l, q) => _setQty(l, q),
      onRemove: (l) => _setQty(l, 0),
      money: fmtMoney,
    )));
    // كود مش مسجل اتقرا بالكاميرا: نفس حوار الإضافة السريعة اللي بيسجّل الصنف ويضيفه للفاتورة
    if (unknown != null && unknown.trim().isNotEmpty) await _quickAdd(unknown.trim());
    _refocus();
  }


  /// البديل اليدوي لما الكاميرا مش متاحة: نفس خانة الباركود اللي في الشاشة، بس في نافذة واضحة مع السبب.
  Future<void> _manualCode(String why) async {
    final c = TextEditingController(text: scan.text);
    final code = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('الكاميرا مش متاحة'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(why, key: const Key('cameraWhy')),
        const SizedBox(height: 12),
        TextField(key: const Key('cameraManual'), controller: c, autofocus: true, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'اكتب الباركود بإيدك'), onSubmitted: (v) => Navigator.pop(ctx, v)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(key: const Key('cameraManualOk'), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('إضافة')),
      ],
    ));
    if (code == null || code.trim().isEmpty || !mounted) { _refocus(); return; }
    await _submit(code);
  }

  /// بيرجّع null لو الصنف اتضاف، أو رسالة قصيرة لو وقف (كود مش مسجل أو تعارض)،
  /// عشان شاشة الكاميرا تعرف تفرّق بين نجاح ووقف.
  Future<String?> _submit(String code, {bool fromCamera = false}) async {
    final q = code.trim();
    scan.clear();
    if (q.isEmpty) { _refocus(); return null; }
    // A barcode is looked up exactly first (USB scanners type the digits then Enter), then by name.
    try {
      final i = await widget.api.get('/items/barcode/${Uri.encodeComponent(q)}');
      if (!_narrow) setState(() => results = []);
      await _addItem(i as Map<String, dynamic>);
      _refocus();
      return null;
    } on ApiError catch (e) {
      if (e.status != 404) {
        if (mounted) toast(context, e.message, error: true);
        _refocus();
        return e.message.length > 70 ? '${e.message.substring(0, 70)}…' : e.message;
      } else if (await _isStaffCard(q) case final String who) {
        // نفس القارئ بيقرا كارت دخول الكاشير: الكارت مش صنف، وبنقول لمين
        if (mounted) toast(context, 'الكارت ده كارت دخول${who.isEmpty ? '' : ' بتاع «$who»'} — مش صنف، فمتضافش للفاتورة.', error: true);
        _refocus();
        return 'الكارت ده كارت دخول، مش صنف.';
      } else if (RegExp(r'^\d{4,}$').hasMatch(q)) {
        // من الكاميرا بنوقف برسالة قصيرة بدل ما نفتح إضافة سريعة فوق صورة الكاميرا
        // من الكاميرا: بنقفل الكاميرا وبنفتح حوار «الباركود ده مش مسجل» بالكود جاهز، وبعد الحفظ بيتضاف للسلة
        if (fromCamera) { _refocus(); return '$scanRegisterPrefix$q'; }
        // looks like a barcode but is not registered: register it here in one step, without leaving the till
        await _quickAdd(q);
        _refocus();
        return null;
      } else {
        final request = ++_catalogRequest;
        final r = await guard(context, () => widget.api.get('/items?limit=100&q=${Uri.encodeComponent(q)}${catId != null ? '&categoryId=$catId' : ''}'));
        if (r != null) {
          if (!mounted || request != _catalogRequest) return null;
          setState(() {
            results = r as List;
            if (_narrow) {
              _phoneProducts = true;
              _phoneLoading = false;
              _phoneHasCatalog = true;
              _phoneCatalogError = false;
            }
          });
          if (r.isEmpty && mounted) toast(context, 'مفيش صنف بالاسم ده. اكتب جزء تاني من الاسم أو أضف الصنف من شاشة الأصناف.', error: true);
        }
        _refocus();
        return r == null || (r as List).isEmpty ? 'مفيش صنف بالكود ده.' : null;
      }
    }
  }

  Future<void> _pay() async {
    if (cart.isEmpty) return;
    // The two programs disagree about the version: the till stops selling and
    // says why in the approved words, instead of recording a sale the office
    // would read in an old shape.
    final versionProblem = widget.kayan?.state.versionProblem;
    if (versionProblem != null) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: Text(versionProblem, key: const Key('kayanVersionProblem')),
          actions: [
            TextButton(
              key: const Key('kayanVersionOk'),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      );
      _refocus();
      return;
    }
    final pay = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => PayDialog(api: widget.api, subtotal: cart.subtotal, discount: cart.discountPiasters));
    if (pay == null) { _refocus(); return; }
    // a customer card discount was picked in the dialog: it replaces any manual invoice discount
    if (pay['discount'] != null) setState(() => cart.discountPiasters = pay['discount'] as int);
    final total = cart.total;
    final cash = pay['cash'] as int;
    final card = (pay['card'] as int?) ?? 0;
    final wallet = (pay['wallet'] as int?) ?? 0;
    final instapay = (pay['instapay'] as int?) ?? 0;
    final paidAll = cash + card + wallet + instapay;
    final loyaltyPhone = '${pay['phone'] ?? ''}';
    int? partyId;
    Map<String, dynamic>? installments;
    if (paidAll < total) {
      // مفيش دفع ناقص من غير عميل: البرنامج بيوقف ويطلب تحديد العميل، والباقي بيتسجل عليه والفاتورة تفضل مفتوحة
      if (!widget.api.can('credit_sale')) {
        if (mounted) toast(context, 'المدفوع أقل من الفاتورة، والباقي على حساب العميل — ده للمدير أو صاحب المحل. زوّد المدفوع أو اطلب منه يكمل.', error: true);
        _refocus();
        return;
      }
      partyId = await _pickCustomerForCredit(total - paidAll);
      if (partyId == null) { _refocus(); return; }
      if (installmentsOn) {
        installments = await _instalmentSchedule(total - paidAll, installmentMonths!);
        if (installments == null) { _refocus(); return; }
      }
    } else if (installmentsOn) {
      if (mounted) toast(context, 'التقسيط محتاج مقدم أقل من إجمالي الفاتورة، والباقي يتقسم أقساط.', error: true);
      _refocus();
      return;
    }
    final payload = {...cart.toSaleJson(cash: cash, card: card, wallet: wallet, instapay: instapay, loyaltyPhone: loyaltyPhone),
      if (installmentMonths != null) 'installmentMonths': installmentMonths,
      if (partyId != null) 'partyId': partyId, if (installments != null) 'installments': installments};
    dynamic sale;
    try {
      sale = await widget.api.post('/sales', payload);
    } on ApiError catch (e) {
      if (e.status == 0) {
        // السيرفر مش واصل: الفاتورة بتفضل على الشاشة وبنحاول تاني لوحدنا بنفس المفتاح
        _enqueue(payload);
        return;
      }
      if (e.status == 403 && e.code == 'NEEDS_APPROVAL') {
        // البيع محتاج موافقة مدير (حد ائتمان العميل مثلًا): بنطلب اسمه وكلمة مروره وبنعيد بنفس الفاتورة
        final ap = await _askApprover(e.message);
        if (ap == null) { if (mounted) setState(() => _saleError = e.message); _refocus(); return; }
        try {
          sale = await widget.api.post('/sales', {...payload, 'approver': ap});
        } on ApiError catch (e2) {
          if (mounted) setState(() => _saleError = e2.message);
          _refocus();
          return;
        }
      } else {
        if (mounted) setState(() => _saleError = e.message);
        if (e.status == 409) await _refreshPrices(); // a price changed after the scan: show the new prices, nothing was sold
        _refocus();
        return;
      }
    }
    if (!mounted) return;
    await _markSynced();
    await _saleDone(sale, cash);
  }

  /// موافقة مدير على البيع: اسم وكلمة مرور، زي حوار المرتجعات بالظبط.
  Future<Map<String, String>?> _askApprover(String why) async {
    final u = TextEditingController(), p = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      scrollable: true,
      title: const Text('محتاج موافقة مدير'),
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(why),
        const SizedBox(height: 10),
        TextField(key: const Key('apUser'), controller: u, autofocus: true, decoration: const InputDecoration(labelText: 'اسم المدير أو المالك')),
        const SizedBox(height: 8),
        TextField(key: const Key('apPass'), controller: p, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة المرور'), onSubmitted: (_) => Navigator.pop(c, true)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('apOk'), onPressed: () => Navigator.pop(c, true), child: const Text('موافقة'))],
    ));
    if (ok != true || u.text.trim().isEmpty) return null;
    return {'username': u.text.trim(), 'password': p.text};
  }

  /// ما بعد البيع الناجح: الدرج، الطباعة، إيصال الباقي، وتفضية الفاتورة.
  Future<void> _saleDone(dynamic sale, int cash) async {
    final soldCart = cart;
    if (mounted) setState(() => _saleError = null);
    if (cash > 0) _kickDrawer();
    if (pp.autoPrint) _printSale(sale, soldCart, reprint: false, silent: true);
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(scrollable: true, 
        title: Text('فاتورة رقم ${fmtInvNo(sale['number'])}'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('الإجمالي: ${fmtMoney(sale['totalPiasters'])}', style: const TextStyle(fontSize: 18)),
          Text(['نقدي: ${fmtMoney(sale['cashPiasters'])}', 'كارت: ${fmtMoney(sale['cardPiasters'])}',
            if (((sale['walletPiasters'] as int?) ?? 0) > 0) 'محفظة: ${fmtMoney(sale['walletPiasters'])}',
            if (((sale['instapayPiasters'] as int?) ?? 0) > 0) 'إنستاباي: ${fmtMoney(sale['instapayPiasters'])}'].join('   ')),
          const SizedBox(height: 12),
          Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(key: const Key('salePreview'), onPressed: () async {
            await showPdfPreview(context, 'preview', () => buildReceiptPdf(receiptFromSale(sale as Map<String, dynamic>, shopInfo, reprint: true)));
          }, icon: const Icon(Icons.visibility_outlined), label: const Text('معاينة'))),
          const Text('الباقي للعميل', style: TextStyle(fontSize: 16)),
          Text(fmtMoney(sale['changePiasters']), key: const Key('change'), style: TextStyle(fontSize: 40, fontWeight: FontWeight.bold, color: Brand.money)),
        ]),
        actions: [
          TextButton.icon(
            key: const Key('waReceipt'),
            icon: const Icon(Icons.chat, color: Colors.green),
            onPressed: () => sendReceiptOnWhatsApp(context, sale: sale as Map<String, dynamic>, shop: shopInfo,
              phone: (sale['party'] as Map?)?['phone'] as String?),
            label: const Text('واتساب'),
          ),
          TextButton(
            key: const Key('printReceipt'),
            onPressed: () => _printSale(sale, cart, reprint: false),
            child: const Text('طباعة الإيصال'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('تمام')),
        ],
      ),
    );
    // الرصيد اللي في الشاشة بيقل باللي اتباع، عشان الفاتورة اللي بعدها تتحذّر صح من غير ما تستنى السيرفر
    for (final l in soldCart.lines) {
      final have = _stock[l.itemId];
      if (have == null) continue;
      final f = _factors['${l.itemId}:${l.unitId ?? 0}'] ?? 1;
      _stock[l.itemId] = have - l.qty * f < 0 ? 0 : have - l.qty * f;
    }
    setState(() {
      // The bill is paid and gone: its tab closes, and the other stays open.
      if (_open.length > 1) {
        _open.removeAt(_active);
        if (_active >= _open.length) _active = _open.length - 1;
      } else {
        cart = Cart();
      }
    });
    _refocus();
  }

  /// الباقي بيتسجل على عميل: مفيش أي طريق تاني. Null = المستخدم لغى.
  Future<int?> _pickCustomerForCredit(int rest) async {
    List<dynamic> customers = [];
    try { customers = (await widget.api.get('/parties?kind=CUSTOMER')) as List; } catch (error) { debugPrint('customers load failed: $error'); }
    if (!mounted) return null;
    if (customers.isEmpty) {
      toast(context, 'مفيش عملاء مسجلين. ضيف العميل من شاشة العملاء الأول، وبعدها الباقي هيتسجل على حسابه.', error: true);
      return null;
    }
    int? pick;
    return showDialog<int>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true,
      title: Text('الباقي ${fmtMoney(rest)}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('المدفوع أقل من الفاتورة. اختار العميل اللي الباقي هيتسجل على حسابه، والفاتورة تفضل مفتوحة بالباقي.'),
        const SizedBox(height: 10),
        PartyPickField(key: const Key('creditCustomer'), label: 'العميل', parties: customers, value: pick, kind: 'CUSTOMER', api: widget.api, onPick: (v) => setD(() => pick = v)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(key: const Key('restCredit'), onPressed: pick == null ? null : () => Navigator.pop(ctx, pick), child: const Text('سجّل الباقي عليه')),
      ],
    )));
  }

  /// عدد شهور التقسيط: بيتسأل قبل الدفع، لأنه هو اللي بيحدد سعر السطور والإجمالي.
  Future<int?> _askMonths() async {
    final c = TextEditingController(text: '${installmentMonths ?? 6}');
    final ok = await showDialog<int>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('تقسيط: عدد الشهور'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('instMonthsAsk'), controller: c, keyboardType: TextInputType.number, autofocus: true,
          decoration: const InputDecoration(labelText: 'عدد الشهور', helperText: 'الشهور هي اللي بتحدد سعر التقسيط، فاختارها قبل الدفع.')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(key: const Key('instMonthsOk'), onPressed: () { final n = int.tryParse(c.text.trim()); if (n != null && n >= 1 && n <= 60) Navigator.pop(ctx, n); }, child: const Text('تمام'))],
    ));
    return ok;
  }

  /// أسعار التقسيط بتيجي من السيرفر (محسوبة من التكلفة ونسبة الشهر)، والشاشة بتعرضها وبتحسب بيها الإجمالي.
  Future<void> _applyInstalment(int months) async {
    final r = await guard(context, () => widget.api.post('/items/instalment-prices', {
      'months': months,
      'itemIds': [for (final l in cart.lines) l.itemId],
      'unitIds': [for (final l in cart.lines) if (l.unitId != null) l.unitId!],
    }));
    if (r is! Map || !mounted) return;
    final rows = (r['rows'] as List?) ?? const [];
    final priceByKey = <String, int>{ for (final x in rows) '${x['itemId']}:${x['unitId'] ?? 0}': ((x['pricePiasters'] as num?) ?? 0).toInt() };
    setState(() { installmentMonths = months; cart.applyInstalmentPrices(priceByKey, on: true); });
  }

  /// صنف جديد اتضاف والفاتورة بالتقسيط: بنجيب سعره بالتقسيط فورًا.
  Future<void> _refreshInstalment() async {
    final months = installmentMonths;
    if (months == null) return;
    await _applyInstalment(months);
  }

  /// شاشة التقسيط: الشهور اتحددت قبل الدفع، فباقي هنا شهري ولا نص شهري وتاريخ أول قسط.
  Future<Map<String, dynamic>?> _instalmentSchedule(int rest, int months) async {
    var every = 'MONTH';
    var first = DateTime.now().add(const Duration(days: 30));
    if (!mounted) return null;
    return showDialog<Map<String, dynamic>>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      final n = months;
      final per = n > 0 ? (rest / n) : 0;
      return AlertDialog(scrollable: true,
        title: Text('تقسيط الباقي ${fmtMoney(rest)}'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('عدد الأقساط: $months', key: const Key('instCountText'), style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          SegmentedButton<String>(key: const Key('instEvery'), segments: const [ButtonSegment(value: 'MONTH', label: Text('شهري')), ButtonSegment(value: 'HALF_MONTH', label: Text('نصف شهري'))],
            selected: {every}, onSelectionChanged: (v) => setD(() => every = v.first)),
          const SizedBox(height: 10),
          OutlinedButton(key: const Key('instFirstDate'), onPressed: () async {
            final picked = await showDatePicker(context: ctx, initialDate: first, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365 * 3)));
            if (picked != null) setD(() => first = picked);
          }, child: Text('أول قسط: ${first.year}-${first.month.toString().padLeft(2, '0')}-${first.day.toString().padLeft(2, '0')}')),
          const SizedBox(height: 10),
          if (n > 0) Text('${n} قسط × ${fmtMoney(per.round())} تقريبًا', key: const Key('instPreview'), style: const TextStyle(fontWeight: FontWeight.bold))
          else const Text('اكتب عدد الأقساط.', style: TextStyle(color: Colors.red)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('instOk'), onPressed: () => Navigator.pop(ctx, {'count': n, 'every': every, 'firstDueAt': first.toIso8601String()}),
            child: const Text('اعمل جدول الأقساط')),
        ]);
    }));
  }


  /// After a cash sale: asks the server to open the drawer (it does nothing unless the owner turned it on). A failure never stops the sale.
  Future<void> _kickDrawer() async {
    try { await widget.api.post('/drawer/open', {'auto': true}); } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); } catch (_) {}
  }

  Future<void> _printSale(Map<String, dynamic> sale, Cart c, {required bool reprint, bool silent = false}) async {
    try {
      final data = ReceiptData(
        shopName: shopInfo.name, footer: shopInfo.footer, address: shopInfo.address, phone: shopInfo.phone, logo: decodeLogo(logoB64), cashier: widget.api.name,
        number: sale['number'], at: DateTime.now(), reprint: reprint,
        lines: [for (final l in c.lines) ReceiptLine(l.label, fmtQty(l.isWeight, l.qty), l.pricePiasters, l.total, code: l.code)],
        subtotal: sale['subtotalPiasters'], discount: sale['discountPiasters'], total: sale['totalPiasters'],
        cash: sale['cashPiasters'], card: sale['cardPiasters'], change: sale['changePiasters'],
        vatPct: sale['vatPct'] as int? ?? 0, vatPiasters: sale['vatPiasters'] as int? ?? 0);
      await printReceipt(data, prefs: pp, silent: silent);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متصلة ومتعرفة على الجهاز وجرّب «طباعة الإيصال» تاني.', error: true);
    }
  }

  /// Reprint of this cashier's last receipt, marked "نسخة".
  Future<void> _reprintLast() async {
    final d = await guard(context, () => widget.api.get('/sales/mine/last'));
    if (d == null) { if (mounted) toast(context, 'مفيش فاتورة سابقة ليك.', error: true); return; }
    try { await printReceipt(receiptFromSale(d as Map<String, dynamic>, shopInfo, reprint: true), prefs: pp, silent: false); }
    catch (_) { if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متصلة وجرّب تاني.', error: true); }
  }

  Future<void> _refreshPrices() async {
    try {
      final all = await widget.api.get('/items?limit=1000');
      final m = {for (final i in all as List) i['id'] as int: i['pricePiasters'] as int};
      final u = {for (final i in all) for (final x in (i['units'] as List? ?? [])) x['id'] as int: x['pricePiasters'] as int};
      if (mounted) setState(() => cart.refreshPrices(m, unitPrices: u));
    } catch (_) {/* the message above already told the cashier to check the prices */}
  }

  /// F1: start a fresh invoice. A filled cart asks first, so a tap never loses a sale by accident.
  /// Opens another bill beside this one. A bill already in the hand is never
  /// thrown away to make room for it.
  void _openTab() {
    if (_open.length >= maxOpen) {
      toast(context, 'عندك فاتورتين مفتوحتين. اقفل واحدة الأول (F6 بيعلّق اللي في إيدك).');
      _refocus();
      return;
    }
    setState(() { _open.add(Cart()); _active = _open.length - 1; });
    _refocus();
  }

  /// Moves to another open bill, with everything in it where he left it.
  void _switchTab(int index) {
    if (index < 0 || index >= _open.length || index == _active) return;
    setState(() => _active = index);
    _refocus();
  }

  /// Closes the bill in the hand. An empty one goes without a word; one with
  /// items asks first, because closing it is the same as throwing it away.
  Future<void> _closeTab() async {
    if (_open.length == 1) {
      if (cart.isEmpty) { _refocus(); return; }
      final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
        title: const Text('فاتورة جديدة؟'),
        content: const Text('الفاتورة الحالية هتتمسح. لو عايز تحتفظ بيها اضغط F6 (تعليق) الأول.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('newInvoiceConfirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('امسح وابدأ جديدة'))],
      ));
      if (ok == true) setState(() => cart = Cart());
      _refocus();
      return;
    }
    if (!cart.isEmpty) {
      final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
        title: const Text('تقفل الفاتورة دي؟'),
        content: const Text('اللي فيها هيتمسح. لو محتاجها اضغط F6 (تعليق) الأول.'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('closeTabConfirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('اقفلها'))],
      ));
      if (ok != true) { _refocus(); return; }
    }
    setState(() {
      _open.removeAt(_active);
      if (_active >= _open.length) _active = _open.length - 1;
    });
    _refocus();
  }

  /// The strip of open bills. One bill shows as a single quiet label, so the
  /// ordinary till looks exactly as it did before.
  Widget _tabsBar(ColorScheme cs) => Row(children: [
        for (var i = 0; i < _open.length; i++) ...[
          InkWell(
            key: ValueKey('tab$i'),
            onTap: () => _switchTab(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: i == _active ? cs.secondaryContainer : cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: i == _active ? cs.primary : Colors.transparent),
              ),
              child: Text(
                'فاتورة ${i + 1}${_open[i].isEmpty ? '' : ' • ${fmtMoney(_open[i].total)}'}',
                style: TextStyle(fontWeight: i == _active ? FontWeight.bold : FontWeight.normal),
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
        if (_open.length < maxOpen)
          IconButton(key: const Key('tabAdd'), tooltip: 'فاتورة تانية (F9)', onPressed: _openTab, icon: const Icon(Icons.add)),
        if (_open.length > 1)
          IconButton(key: const Key('tabClose'), tooltip: 'اقفل الفاتورة دي', onPressed: _closeTab, icon: const Icon(Icons.close)),
      ]);

  Future<void> _return() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReturnsScreen(api: widget.api, shop: shopInfo)));
    _refocus();
  }

  /// The shop's discount ceiling, and whether this user is above it. The server
  /// is still the guard; this only tells him before he presses pay.
  /// The ceiling as the owner set it: no limit, a percentage of the total before
  /// any discount, or a money amount on the discount itself.
  String get _capMode => '${shop['maxDiscountMode'] ?? 'NONE'}';
  int get _capPct => int.tryParse('${shop['maxDiscountPct'] ?? ''}') ?? 0;
  int get _capAmount => int.tryParse('${shop['maxDiscountAmountPiasters'] ?? ''}') ?? 0;
  /// How the ceiling reads to the cashier: a percentage or a money amount.
  String get _capLabel => _capMode == 'AMOUNT' ? fmtMoney(_capAmount) : '$_capPct%';
  bool get _capFree => widget.api.can('discount_unlimited');
  int get _lineDiscounts => cart.lines.fold<int>(0, (a, l) => a + l.lineDiscountPiasters);
  /// The line and the invoice discount share one ceiling, measured on the total before any discount.
  bool _overCapTotal(int discountTotal, int gross) {
    if (_capFree || gross <= 0 || discountTotal <= 0) return false;
    if (_capMode == 'PCT') return discountTotal * 100 > gross * _capPct;
    if (_capMode == 'AMOUNT') return discountTotal > _capAmount;
    return false;
  }
  String? _overCap(int invoiceDiscount) {
    if (_capFree) return null;
    final gross = cart.subtotal + _lineDiscounts;
    if (!_overCapTotal(invoiceDiscount + _lineDiscounts, gross)) return null;
    return 'الخصم أكبر من المسموح ($_capLabel). قلّله أو اطلب من صاحب المحل يزوّد الحد أو يفعّل لك «خصم بلا حد».';
  }

  Future<void> _discount() async {
    final s = await ask(context, 'خصم على الفاتورة', label: 'مبلغ الخصم');
    _refocus();
    if (s == null) return;
    final d = parseMoney(s);
    if (d == null || d > cart.subtotal) { if (mounted) toast(context, 'الخصم غير صحيح. اكتب مبلغ من صفر لحد ${fmtMoney(cart.subtotal)}.', error: true); return; }
    final over = _overCap(d);
    if (over != null) { if (mounted) toast(context, over, error: true); return; }
    setState(() => cart.discountPiasters = d);
  }

  /// If focus drifted (a button was clicked), scanner keystrokes still land in the barcode box.
  bool _hwKey(KeyEvent e) {
    if (!mounted || focus.hasFocus || e is! KeyDownEvent) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false; // a dialog is open
    final pf = FocusManager.instance.primaryFocus?.context?.widget;
    if (pf is EditableText) return false; // user is typing in another box
    return _captureKey(e);
  }

  bool _captureKey(KeyEvent e) {
    final ch = e.character;
    if (ch == null || ch.isEmpty || ch.codeUnitAt(0) < 32) {
      if (e.logicalKey == LogicalKeyboardKey.enter && scan.text.isNotEmpty) {
        _submit(scan.text);
        return true;
      }
      return false;
    }
    focus.requestFocus();
    scan.text += ch;
    scan.selection = TextSelection.collapsed(offset: scan.text.length);
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_hwKey);
    _tvTimer?.cancel();
    widget.api.dataVersion.removeListener(_loadCats);
    widget.api.dataVersion.removeListener(_loadQuick);
    widget.api.dataVersion.removeListener(_reloadResults);
    _retryTimer?.cancel();
    scan.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f1): _closeTab,
        const SingleActivator(LogicalKeyboardKey.f9): _openTab,
        const SingleActivator(LogicalKeyboardKey.f2): () { if (!cart.isEmpty) _pay(); },
        const SingleActivator(LogicalKeyboardKey.f4): () { if (!cart.isEmpty) _discount(); },
        const SingleActivator(LogicalKeyboardKey.f5): _return,
        const SingleActivator(LogicalKeyboardKey.f6): _hold,
        const SingleActivator(LogicalKeyboardKey.f7): _resume,
        const SingleActivator(LogicalKeyboardKey.f8): () { if (!cart.isEmpty) _pay(); },
        // الأصناف السريعة: Ctrl+1..9 يضيف الصنف اللي بالرقم ده فوق
        for (var n = 0; n < 9; n++)
          SingleActivator(_digitKeys[n], control: true): () => _quickItem(n),
        // الكمية على آخر صنف، من غير ما تسيب خانة الباركود
        const SingleActivator(LogicalKeyboardKey.equal, control: true): () => _stepLast(1),
        const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true): () => _stepLast(1),
        const SingleActivator(LogicalKeyboardKey.minus, control: true): () => _stepLast(-1),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract, control: true): () => _stepLast(-1),
        const SingleActivator(LogicalKeyboardKey.delete, control: true): _removeLast,
      },
      // لمسة في أي حتة برّه خانة المسح بتقفل الكيبورد (وزرار تصغير الكيبورد بيرجّع الفوكس للخانة
      // على الموبايل، فمن غير ده كان بيفضل مفتوح مهما عمل).
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _dismissKeyboard,
        child: LayoutBuilder(builder: (context, box) {
        const minW = 980.0; // below this the screen scrolls sideways instead of overflowing
        _narrow = box.maxWidth < 700; // phone: one column, nothing wider than the screen
        if (_narrow) return _phoneTill(cs);
        final body = Container(
        color: cs.surfaceContainerLowest,
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_queue.isNotEmpty) _offlineBar(),
              _topBar(cs),
              const SizedBox(height: 6),
              _catBar(),
              const SizedBox(height: 8),
              Expanded(child: Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: results.isNotEmpty ? _resultsList() : _cartTable(cs))),
              const SizedBox(height: 8),
              _quickBar(cs),
              const SizedBox(height: 8),
              _addBar(cs),
            ]),
          ),
          const SizedBox(width: 16),
          SizedBox(width: 340, child: _summary(cs)),
        ]),
        );
        if (box.maxWidth >= minW) return body;
        return SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: minW, height: box.maxHeight, child: body));
      }),
      ),
    );
  }

  bool _phoneProducts = false;
  bool _phoneLoading = false;
  bool _phoneHasCatalog = false;
  bool _phoneCatalogError = false;
  int _catalogRequest = 0;

  Future<void> _phoneCategory(int? id) async {
    final request = ++_catalogRequest;
    setState(() {
      _phoneProducts = true;
      _phoneLoading = true;
      _phoneCatalogError = false;
      catId = id;
      results = [];
    });
    _dismissKeyboard();
    final rows = await guard(context, () => widget.api.get('/items?limit=500${id == null ? '' : '&categoryId=$id'}'));
    if (!mounted || request != _catalogRequest) return;
    setState(() {
      _phoneLoading = false;
      _phoneCatalogError = rows == null;
      _phoneHasCatalog = rows != null;
      if (rows is List) results = rows;
    });
  }

  Widget _phoneTill(ColorScheme cs) => Container(
    key: const Key('phoneSell'), color: cs.surfaceContainerLowest,
    padding: const EdgeInsets.all(8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_queue.isNotEmpty) _offlineBar(),
      _topBar(cs),
      _addBar(cs),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(child: _phoneTab('phoneProducts', 'الأصناف', Icons.inventory_2_outlined, _phoneProducts, () {
          if (!_phoneHasCatalog && !_phoneLoading) { _phoneCategory(catId); }
          else { _dismissKeyboard(); setState(() => _phoneProducts = true); }
        })),
        const SizedBox(width: 8),
        Expanded(child: _phoneTab('phoneInvoice', 'الفاتورة (${cart.lines.length})', Icons.receipt_long, !_phoneProducts,
          () { _dismissKeyboard(); setState(() => _phoneProducts = false); })),
      ]),
      if (_phoneProducts && cats.isNotEmpty) _phoneCategoryPicker(),
      Expanded(child: Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias,
        child: _phoneProducts ? _phoneCatalog() : _cartTable(cs))),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          const Text('الإجمالي', style: TextStyle(fontSize: 12)),
          FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart,
            child: Text(fmtMoney(cart.total), key: const Key('total'), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold))),
        ])),
        IconButton(tooltip: 'خيارات الفاتورة', key: const Key('phoneSaleOptions'), icon: const Icon(Icons.more_horiz),
          onPressed: () => _phoneOptions(cs)),
        FilledButton.icon(key: const Key('payBtn'), onPressed: cart.isEmpty ? null : () async {
          setState(() => _phoneProducts = false);
          await _pay();
          if (mounted && _saleError != null) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$_saleError')));
          }
        }, icon: const Icon(Icons.payments_outlined), label: const Text('دفع')),
      ]),
    ]),
  );

  Widget _phoneTab(String key, String label, IconData icon, bool selected, VoidCallback onTap) => Semantics(
    selected: selected,
    child: (selected ? FilledButton.tonalIcon : OutlinedButton.icon)(
      key: Key(key), onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label),
    ),
  );

  Widget _phoneCategoryPicker() => Align(alignment: AlignmentDirectional.centerStart, child: PopupMenuButton<int>(
    key: const Key('phoneCategory'), tooltip: 'اختار تصنيف الأصناف',
    onSelected: (id) => _phoneCategory(id == -1 ? null : id),
    itemBuilder: (_) => [
      CheckedPopupMenuItem(key: const Key('cat-all'), value: -1, checked: catId == null, child: const Text('كل الأصناف')),
      for (final c in cats) CheckedPopupMenuItem(key: Key('cat-${c['id']}'), value: c['id'] as int,
        checked: catId == c['id'], child: Text('${c['name']}')),
    ],
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8), child: Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text('${cats.where((c) => c['id'] == catId).firstOrNull?['name'] ?? 'كل الأصناف'}', maxLines: 1, overflow: TextOverflow.ellipsis)),
      const Icon(Icons.arrow_drop_down),
    ])),
  ));

  Future<void> _phoneOptions(ColorScheme cs) async {
    _dismissKeyboard();
    final has = !cart.isEmpty;
    await showModalBottomSheet<void>(context: context, useSafeArea: true, isScrollControlled: true,
      builder: (sheet) {
        Widget option(IconData icon, String label, VoidCallback? go, {Key? key}) => ListTile(
          key: key, leading: Icon(icon), title: Text(label),
          onTap: go == null ? null : () { Navigator.pop(sheet); go(); });
        return SafeArea(child: FractionallySizedBox(heightFactor: .72, child: ListView(padding: const EdgeInsets.all(8), children: [
          const ListTile(title: Text('خيارات الفاتورة', style: TextStyle(fontWeight: FontWeight.bold))),
          if (_saleError != null) ListTile(leading: Icon(Icons.error_outline, color: cs.error), title: Text('$_saleError')),
          if (widget.api.can('cost') && has) option(Icons.privacy_tip_outlined, 'تكلفة الفاتورة', () => showDialog<void>(context: context,
            builder: (ctx) => AlertDialog(title: const Text('تكلفة الفاتورة'), content: Text(_cartCost == null
              ? 'غير معروفة لصنف في الفاتورة' : 'التكلفة: ${fmtMoney(_cartCost!)}\nالربح: ${fmtMoney(cart.total - _cartCost!)}'),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))]))),
          option(Icons.percent, 'خصم', has ? _discount : null),
          option(Icons.pause_circle_outline, 'تعليق', has ? _hold : null),
          option(Icons.unarchive_outlined, 'استدعاء معلّقة (${held.length})', held.isNotEmpty && !has ? _resume : null),
          option(Icons.delete_sweep_outlined, 'تفريغ', has ? () => setState(cart.clear) : null),
          option(Icons.undo, 'مرتجع بالرقم', _return, key: const Key('returnBtn')),
          option(Icons.print, 'إعادة طباعة آخر فاتورة', _reprintLast, key: const Key('reprintLast')),
          option(Icons.tv, _tvOn ? 'شاشة العرض: شغالة' : 'شاشة العرض للعميل', _tvDialog, key: const Key('tvBtn')),
          if (widget.kayan?.state.configured == true) option(Icons.menu_book_outlined, 'دليل المروه (قراءة فقط)',
            () => showKayanDirectory(context, widget.api), key: const Key('kayanDirBtn')),
        ])));
      });
  }

  Widget _phoneCatalog() {
    if (_phoneLoading) return const Center(child: CircularProgressIndicator());
    if (_phoneCatalogError) return Center(child: TextButton.icon(onPressed: () => _phoneCategory(catId),
      icon: const Icon(Icons.refresh), label: const Text('تعذر تحميل الأصناف. جرّب تاني')));
    if (results.isEmpty) return const Center(child: Text('مفيش أصناف هنا'));
    return ListView.separated(
      key: const Key('phoneCatalog'),
      itemCount: results.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, index) {
        final i = results[index] as Map<String, dynamic>;
        return ListTile(
          key: ValueKey('phoneProduct-${i['id']}'),
          leading: ItemThumb(api: widget.api, itemId: i['id'], version: i['imageV'] as int?, size: 44),
          title: Tooltip(message: '${i['name']}', child: Text('${i['name']}', maxLines: 2, overflow: TextOverflow.ellipsis)),
          subtitle: Text('${fmtMoney(i['pricePiasters'])} جنيه · رصيد ${i['stock']}'),
          trailing: const Icon(Icons.add_shopping_cart),
          onTap: () => _addItem(i),
        );
      },
    );
  }

  /// Held sales survive closing the app or a power cut (kept on this PC).
  Future<void> _loadHeld() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString('heldCarts');
      if (raw == null || !mounted) return;
      final list = [for (final j in jsonDecode(raw) as List) Cart.fromJson(j as Map<String, dynamic>)];
      setState(() => held..clear()..addAll(list));
    } catch (_) {/* unreadable list: start with none rather than block selling */}
  }

  Future<void> _saveHeld() async {
    try { await (await SharedPreferences.getInstance()).setString('heldCarts', jsonEncode([for (final c in held) c.toJson()])); } catch (error) { debugPrint('heldCarts save failed: $error'); }
  }

  void _hold() {
    if (cart.isEmpty) return;
    cart.heldAt = DateTime.now();
    setState(() {
      held.add(cart);
      // The bill leaves the counter: the other open one takes its place, or a
      // fresh bill is ready if it was the only one.
      if (_open.length > 1) {
        _open.removeAt(_active);
        if (_active >= _open.length) _active = _open.length - 1;
      } else {
        cart = Cart();
      }
    });
    _saveHeld();
    _refocus();
  }

  /// F7: brings a held bill back. It lands in the bill in hand if that one is
  /// empty, and otherwise in a free tab - the bill being typed is never lost.
  Future<void> _resume() async {
    if (held.isEmpty) return;
    if (!cart.isEmpty && _open.length >= maxOpen) {
      toast(context, 'عندك فاتورتين مفتوحتين. اقفل واحدة (F1) أو علّقها (F6) وبعدين استدعي المعلّقة.');
      _refocus();
      return;
    }
    final i = held.length == 1 ? 0 : await pickHeld(context, held);
    if (i == null || !mounted || i >= held.length) return;
    final back = held[i];
    if (!cart.isEmpty && _open.length >= maxOpen) { _refocus(); return; }
    setState(() {
      if (cart.isEmpty) {
        cart = back;
      } else {
        _open.add(back);
        _active = _open.length - 1;
      }
      held.removeAt(i);
    });
    _saveHeld();
    _refreshPrices(); // prices may have changed while it was held: the price at payment time wins
    _refocus();
  }

  /// الشريط اللي بيفضل ظاهر طول ما في فاتورة مستنية السيرفر.
  Widget _offlineBar() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const Key('offlineBar'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Icon(Icons.cloud_off, color: cs.onErrorContainer),
        const SizedBox(width: 8),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${pendingWord(_queue.length)} الترحيل',
            key: const Key('pendingCount'), style: TextStyle(fontWeight: FontWeight.bold, color: cs.onErrorContainer)),
          Text(_lastSyncText,
            key: const Key('lastSync'), style: TextStyle(fontSize: 12, color: cs.onErrorContainer.withValues(alpha: 0.85))),
        ])),
        TextButton(key: const Key('retryNow'), onPressed: _retryQueue, child: const Text('حاول دلوقتي')),
        TextButton(key: const Key('openPending'), onPressed: _openPending, child: const Text('عرض المستني')),
      ]),
    );
  }

  /// فوق الجدول: تابات الفواتير، و«جملة»، واسم السيرفر.
  Widget _topBar(ColorScheme cs) {
    final bills = SingleChildScrollView(scrollDirection: Axis.horizontal, child: _tabsBar(cs));
    final controls = <Widget>[
        if (widget.api.can('credit_sale')) ...[
          const SizedBox(width: 6),
          Tooltip(message: installmentsOn ? 'الفاتورة هتتقسم أقساط على العميل' : 'فعّل التقسيط لو الباقي هيتقسم أقساط',
            child: FilterChip(key: const Key('installmentChip'), selected: installmentsOn, label: const Text('تقسيط'),
              avatar: Icon(installmentsOn ? Icons.event_repeat : Icons.event_repeat_outlined, size: 18),
              onSelected: (v) async {
                if (!v) { setState(() { installmentMonths = null; cart.applyInstalmentPrices(const {}, on: false); }); _refocus(); return; }
                final months = await _askMonths();
                if (months == null) { _refocus(); return; }
                await _applyInstalment(months);
                _refocus();
              })),
        ],
        // جملة: default retail, and every line remembers which list it was sold on
        Tooltip(
          message: wholesale ? 'البيع بسعر الجملة - دوس ترجع للقطاعي' : 'البيع بسعر القطاعي - دوس تحوّل للجملة',
          child: FilterChip(
            key: const Key('wholesaleChip'),
            selected: wholesale,
            label: const Text('جملة'),
            avatar: Icon(wholesale ? Icons.storefront : Icons.storefront_outlined, size: 18),
            onSelected: (v) { setState(() => wholesale = v); _refocus(); },
          ),
        ),
        if (!_narrow) ...[
          const SizedBox(width: 8),
          Tooltip(message: 'السيرفر اللي الجهاز ده بيشتغل عليه', child: Text('السيرفر: ${serverLabel(widget.api.baseUrl)}', key: const Key('serverLabel'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
        ],
      ];
    return _narrow
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [bills, Wrap(spacing: 4, children: controls)])
        : Row(children: [Expanded(child: bills), ...controls]);
  }

  /// الشريط الثابت أسفل الجدول: خانة الصنف وزرار الإضافة. بيفضل ظاهر مهما طالت الفاتورة،
  /// فالتركيز بيرجع له بعد كل صنف من غير ما حد يطلع لفوق.
  Widget _addBar(ColorScheme cs) => Card(
        key: const Key('addBar'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: TextField(
                key: const Key('scan'), controller: scan, focusNode: focus, autofocus: !_narrow,
                style: const TextStyle(fontSize: 22),
                decoration: InputDecoration(
                  hintText: _narrow ? 'باركود أو اسم الصنف' : 'امسح الباركود أو اكتب اسم الصنف ثم Enter',
                  prefixIcon: const Icon(Icons.qr_code_scanner, size: 30),
                  filled: true, fillColor: cs.surfaceContainerLowest,
                  contentPadding: const EdgeInsets.symmetric(vertical: 16),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onSubmitted: _submit,
              )),
              if (widget.showCamera ?? cameraScanEnabled) ...[
                const SizedBox(width: 8),
                Tooltip(message: 'امسح الباركود بكاميرا الموبايل', child: SizedBox(height: 58, width: 58,
                  child: OutlinedButton(key: const Key('cameraScan'), style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: _openCamera, child: const Icon(Icons.photo_camera_outlined, size: 26, semanticLabel: 'مسح بكاميرا الموبايل')))),
              ],
              const SizedBox(width: 8),
              if (_narrow)
                Tooltip(message: 'إضافة الصنف', child: SizedBox(height: 58, width: 58,
                  child: FilledButton(key: const Key('addItemBtn'), style: FilledButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: () => _submit(scan.text), child: const Icon(Icons.add_shopping_cart, size: 26))))
              else
                SizedBox(height: 58, child: FilledButton.icon(
                  key: const Key('addItemBtn'),
                  onPressed: () => _submit(scan.text),
                  icon: const Icon(Icons.add_shopping_cart, size: 24),
                  label: const Text('إضافة صنف', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                )),
            ]),
            const SizedBox(height: 6),
            Align(alignment: AlignmentDirectional.centerStart, child: _lastScan == null
              ? Text(_narrow ? 'اكتب اسم الصنف أو امسح الباركود' : 'Enter يضيف • Ctrl+1..9 صنف سريع • Ctrl+= / Ctrl+- كمية آخر صنف • Ctrl+Del حذفه',
                  key: const Key('addHint'), style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))
              : Row(children: [
                  Icon(Icons.check_circle, size: 16, color: Brand.ok),
                  const SizedBox(width: 6),
                  Expanded(child: Text('اتضاف: ${_lastScan!.label} × ${fmtQty(_lastScan!.isWeight, _lastScan!.qty)} = ${fmtMoney(_lastScan!.total)}',
                    key: const Key('scanOk'), maxLines: 2, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Brand.ok))),
                ])),
          ]),
        ),
      );

  /// شريط الأصناف السريعة: أوسع أزرار على الشاشة، وكل واحد برقمه للكيبورد.
  Widget _quickBar(ColorScheme cs) {
    if (quick.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 84,
      child: ListView.separated(
        key: const Key('quickBar'),
        scrollDirection: Axis.horizontal,
        itemCount: quick.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, n) {
          final i = quick[n] as Map<String, dynamic>;
          final name = '${i['name'] ?? ''}';
          return SizedBox(width: 160, child: Tooltip(message: name, child: OutlinedButton(
            key: Key('quick$n'),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), alignment: AlignmentDirectional.centerStart),
            onPressed: () => _quickItem(n),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Flexible(child: Row(children: [
                Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(6)),
                  child: Text('${n + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))),
                const SizedBox(width: 6),
                Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15))),
              ])),
              const SizedBox(height: 2),
              Text(fmtMoney(i['pricePiasters'] ?? 0), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            ]),
          )));
        },
      ),
    );
  }

  Future<void> _quickItem(int n) async {
    if (n < 0 || n >= quick.length) return;
    await _addItem(quick[n] as Map<String, dynamic>);
  }

  /// Ctrl+= و Ctrl+- على آخر صنف في الفاتورة: الصنف اللي لسه اتضاف.
  void _stepLast(int dir) {
    if (cart.lines.isEmpty) { _refocus(); return; }
    final l = cart.lines[_selIndex];
    final step = l.isWeight ? 100 : 1;
    _setQty(l, l.qty + dir * step);
    _refocus();
  }

  void _removeLast() {
    if (cart.lines.isEmpty) { _refocus(); return; }
    final l = cart.lines[_selIndex];
    _setQty(l, 0);
    _refocus();
  }

  Widget _catBar() => cats.isEmpty ? const SizedBox.shrink() : SizedBox(
        height: 46,
        child: ListView(key: const Key('catBar'), scrollDirection: Axis.horizontal, children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), child: ChoiceChip(key: const Key('cat-all'), label: const Text('كل الأصناف'), selected: catId == null, onSelected: (_) => _pickCategory(null))),
          for (final c in cats)
            Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), child: ChoiceChip(key: Key('cat-${c['id']}'), label: Text('${c['name']}'), selected: catId == c['id'], onSelected: (_) => _pickCategory(c['id'] as int))),
        ]),
      );

  Widget _resultsList() => Column(children: [
        ListTile(
          tileColor: Theme.of(context).colorScheme.secondaryContainer,
          title: Text(catId == null ? 'نتائج البحث - اضغط الصنف لإضافته' : 'أصناف التصنيف - اضغط الصنف لإضافته', style: TextStyle(fontWeight: FontWeight.bold)),
          trailing: IconButton(tooltip: 'إغلاق', icon: const Icon(Icons.close), onPressed: () { setState(() { results = []; catId = null; }); _refocus(); }),
        ),
        Expanded(
          child: ListView(children: [
            for (final i in results)
              ListTile(
                leading: ItemThumb(api: widget.api, itemId: i['id'], version: i['imageV'] as int?, size: 48),
                title: Tooltip(message: '${i['name']}',
                  child: Text('${i['name']}', style: const TextStyle(fontSize: 18), maxLines: 2)),
                subtitle: Text('رصيد ${i['stock']}'),
                trailing: Text(fmtMoney(i['pricePiasters']), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                onTap: () async { await _addItem(i as Map<String, dynamic>); if (catId == null) setState(() => results = []); _refocus(); },
              ),
          ]),
        ),
      ]);

  bool _narrow = false;

  /// Phone: one cart line = name on top, then qty buttons, total and delete.
  Widget _narrowLine(CartLine l, int n, ColorScheme cs, int step) => InkWell(
        key: Key('line$n'),
        onTap: () { setState(() => _sel = n); _refocus(); },
        child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: n == _selIndex ? cs.primaryContainer.withValues(alpha: 0.75) : rowBg(context, n),
          border: n == _selIndex ? BorderDirectional(start: BorderSide(color: cs.primary, width: 4)) : null,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Tooltip(message: l.label,
              child: Text(l.label, style: const TextStyle(fontSize: 16), maxLines: 2, overflow: TextOverflow.ellipsis))),
            if (l.isWholesale) const Padding(padding: EdgeInsetsDirectional.only(start: 6),
              child: Chip(label: Text('جملة', style: TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)),
          ]),
          if (l.viaScale) Padding(padding: const EdgeInsets.only(bottom: 2),
            child: Text('من ملصق الميزان', key: ValueKey('lineScale-${l.itemId}-${l.unitId}'), style: const TextStyle(fontSize: 11, color: Brand.textSecondary))),
          Row(children: [
            IconButton.filledTonal(tooltip: 'نقص', visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove), onPressed: () { _setQty(l, l.qty - step); _refocus(); }),
            SizedBox(width: 56, child: FittedBox(fit: BoxFit.scaleDown, child: Text(fmtQty(l.isWeight, l.qty), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)))),
            IconButton.filledTonal(tooltip: 'زيادة', visualDensity: VisualDensity.compact, icon: const Icon(Icons.add), onPressed: () { _setQty(l, l.qty + step); _refocus(); }),
            const Spacer(),
            IconButton(tooltip: 'حذف الصنف', visualDensity: VisualDensity.compact, color: cs.error, icon: const Icon(Icons.delete_outline), onPressed: () { _setQty(l, 0); _refocus(); }),
          ]),
          Row(children: [
            Expanded(child: InkWell(onTap: () => _priceTap(l), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (l.overridePricePiasters != null)
                Text(fmtMoney(l.pricePiasters), style: const TextStyle(fontSize: 12, decoration: TextDecoration.lineThrough, color: Brand.textSecondary)),
              Text('السعر: ${fmtMoney(l.effectivePricePiasters)}', style: TextStyle(fontSize: 13, decoration: widget.api.can('price_edit') && l.overridePricePiasters == null ? TextDecoration.underline : null)),
            ]))),
            const SizedBox(width: 8),
            Expanded(child: InkWell(onTap: () => _lineDiscount(l), child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (l.lineDiscountPiasters > 0)
                Text(fmtMoney(lineAmount(l.isWeight, l.effectivePricePiasters, l.qty)), style: const TextStyle(fontSize: 11, decoration: TextDecoration.lineThrough, color: Brand.textSecondary)),
              FittedBox(fit: BoxFit.scaleDown, child: Text(fmtMoney(l.total), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
            ]))),
          ]),
        ]),
      ));

  static const _wQty = 150.0, _wPrice = 100.0, _wTotal = 120.0, _wDel = 48.0;

  Widget _cartTable(ColorScheme cs) {
    const hs = TextStyle(fontWeight: FontWeight.bold, fontSize: 14);
    final header = _narrow ? const SizedBox.shrink() : Container(
      color: cs.primaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: const Row(children: [
        Expanded(child: Text('الصنف', style: hs)),
        SizedBox(width: _wQty, child: Text('الكمية', style: hs, textAlign: TextAlign.center)),
        SizedBox(width: _wPrice, child: Text('السعر', style: hs, textAlign: TextAlign.center)),
        SizedBox(width: _wTotal, child: Text('الإجمالي', style: hs, textAlign: TextAlign.center)),
        SizedBox(width: _wDel),
      ]),
    );
    if (cart.isEmpty) {
      return Column(children: [
        header,
        Expanded(
          child: Center(
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.shopping_cart_outlined, size: 64, color: cs.outline),
              const SizedBox(height: 8),
              Text('الفاتورة فاضية', style: TextStyle(fontSize: 20, color: cs.onSurfaceVariant)),
              Text('امسح باركود صنف للبدء', style: TextStyle(color: cs.onSurfaceVariant)),
            ])),
          ),
        ),
      ]);
    }
    final stockProblem = _stockProblem();
    return Column(children: [
      header,
      // كمية أكبر من الرصيد: الرسالة بتظهر على طول، وهي نفس جملة السيرفر اللي كانت بتظهر بعد «دفع»
      if (stockProblem != null) Container(
        key: const Key('stockWarn'),
        width: double.infinity,
        color: const Color(0xFFFDECEA),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.error_outline, color: Color(0xFFB71C1C), size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(stockProblem, style: const TextStyle(fontSize: 14, color: Color(0xFFB71C1C), fontWeight: FontWeight.w600, height: 1.4))),
        ]),
      ),
      // a line with no cost behind it (never received, or its cost was never typed): one quiet line, no cost number
      if (cart.hasBlind) Container(key: const Key('blindCostWarn'), width: double.infinity, color: Brand.warn.withValues(alpha: 0.12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: const Text('فيه صنف في الفاتورة من غير تكلفة (اتسلم من غير فاتورة أو تكلفته مش مكتوبة). البيع بيمشي عادي، بس الربح مش هيبان صح.',
          style: TextStyle(fontSize: 12, color: Brand.warn))),
      Expanded(
        child: ListView.separated(
          itemCount: cart.lines.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, n) {
            final l = cart.lines[n];
            final step = l.isWeight ? 100 : 1;
            if (_narrow) return _narrowLine(l, n, cs, step);
            return InkWell(
              key: Key('line$n'),
              onTap: () { setState(() => _sel = n); _refocus(); },
              child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(
                color: n == _selIndex ? cs.primaryContainer.withValues(alpha: 0.75) : rowBg(context, n),
                border: n == _selIndex ? BorderDirectional(start: BorderSide(color: cs.primary, width: 4)) : null,
              ),
              child: Row(children: [
                Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Flexible(child: Tooltip(message: l.label,
                    child: Text(l.label, style: const TextStyle(fontSize: 18), maxLines: 2, overflow: TextOverflow.ellipsis))),
                  if (l.isWholesale) const Padding(padding: EdgeInsetsDirectional.only(start: 6),
                    child: Chip(label: Text('جملة', style: TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)),
                  if (l.viaScale) const Padding(padding: EdgeInsetsDirectional.only(start: 6),
                    child: Text('من ملصق الميزان', key: ValueKey('lineScaleNarrow'), style: TextStyle(fontSize: 11, color: Brand.textSecondary))),
                ])),
                SizedBox(
                  width: _wQty,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconButton.filledTonal(tooltip: 'نقص', icon: const Icon(Icons.remove), onPressed: () { _setQty(l, l.qty - step); _refocus(); }),
                    SizedBox(width: 52, child: Text(fmtQty(l.isWeight, l.qty), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                    IconButton.filledTonal(tooltip: 'زيادة', icon: const Icon(Icons.add), onPressed: () { _setQty(l, l.qty + step); _refocus(); }),
                  ]),
                ),
                SizedBox(width: _wPrice, child: InkWell(
                  onTap: () => _priceTap(l),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (l.overridePricePiasters != null)
                      Text('${fmtMoney(l.pricePiasters)}${l.isWeight ? '/كجم' : ''}', textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, decoration: TextDecoration.lineThrough, color: Brand.textSecondary)),
                    Text('${fmtMoney(l.effectivePricePiasters)}${l.isWeight ? '/كجم' : ''}', textAlign: TextAlign.center,
                      style: TextStyle(decoration: widget.api.can('price_edit') && l.overridePricePiasters == null ? TextDecoration.underline : null)),
                  ]),
                )),
                SizedBox(width: _wTotal, child: InkWell(
                  onTap: () => _lineDiscount(l),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (l.lineDiscountPiasters > 0)
                      Text(fmtMoney(lineAmount(l.isWeight, l.effectivePricePiasters, l.qty)), textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 11, decoration: TextDecoration.lineThrough, color: Brand.textSecondary)),
                    Text(fmtMoney(l.total), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    if (l.lineDiscountPiasters > 0)
                      Text('خصم ${fmtMoney(l.lineDiscountPiasters)}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: Colors.red)),
                  ]),
                )),
                SizedBox(width: _wDel, child: IconButton(tooltip: 'حذف الصنف', color: cs.error, icon: const Icon(Icons.delete_outline), onPressed: () { setState(() => cart.setQty(l.itemId, 0, unitId: l.unitId)); _refocus(); })),
              ]),
            ));
          },
        ),
      ),
    ]);
  }

  /// Tapping the price without the permission used to do nothing at all; say why and what to ask for.
  void _priceTap(CartLine l) {
    if (widget.api.can('price_edit')) { _editPrice(l); return; }
    toast(context, 'تغيير السعر مش متاح ليك. اطلب من صاحب المحل يفعّل لك صلاحية «تغيير السعر أثناء البيع» من شاشة المستخدمين.', error: true);
  }

  /// Line discount: type the amount or the percent, the other one is computed and shown before saving.
  Future<void> _lineDiscount(CartLine l) async {
    final gross = lineAmount(l.isWeight, l.effectivePricePiasters, l.qty);
    if (gross <= 0) return;
    final amount = TextEditingController(text: l.lineDiscountPiasters == 0 ? '' : fmtMoney(l.lineDiscountPiasters).replaceAll(',', ''));
    final percent = TextEditingController(text: l.lineDiscountPiasters == 0 ? '' : (l.lineDiscountPiasters * 100 / gross).toStringAsFixed(2));
    var current = LineDiscount(piasters: l.lineDiscountPiasters, percent: l.lineDiscountPiasters * 100 / gross);
    final unlimited = _capFree;
    final ok = await showDialog<bool>(context: context, builder: (ctx) {
      return StatefulBuilder(builder: (ctx, setD) {
        final overCap = !unlimited && (() {
          final gross2 = cart.subtotal + _lineDiscounts;
          final withThisLine = cart.discountPiasters + _lineDiscounts - l.lineDiscountPiasters + current.piasters;
          return _overCapTotal(withThisLine, gross2);
        })();
        void recompute({required bool fromPercent}) {
          if (fromPercent) {
            final p = double.tryParse(percent.text.trim().replaceAll('٫', '.').replaceAll(',', '.'));
            current = lineDiscountOf(lineGross: gross, percent: p ?? 0);
            amount.text = current.piasters == 0 ? '' : fmtMoney(current.piasters).replaceAll(',', '');
          } else {
            final m = parseMoney(amount.text);
            current = lineDiscountOf(lineGross: gross, piasters: m ?? 0);
            percent.text = current.piasters == 0 ? '' : current.percent.toStringAsFixed(2);
          }
        }
        return AlertDialog(scrollable: true,
          title: Text('خصم على «${l.label}»'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('إجمالي السطر قبل الخصم: ${fmtMoney(gross)}', key: const Key('lineDiscGross')),
            const SizedBox(height: 8),
            TextField(key: const Key('lineDiscAmount'), controller: amount, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'الخصم بالمبلغ'), onChanged: (_) => setD(() => recompute(fromPercent: false))),
            const SizedBox(height: 8),
            TextField(key: const Key('lineDiscPercent'), controller: percent, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'أو الخصم بالنسبة المئوية %'), onChanged: (_) => setD(() => recompute(fromPercent: true))),
            const SizedBox(height: 8),
            Text('الخصم: ${fmtMoney(current.piasters)}  (${current.percent.toStringAsFixed(2)}%)', key: const Key('lineDiscResult'), style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('إجمالي السطر بعد الخصم: ${fmtMoney(gross - current.piasters)}', key: const Key('lineDiscAfter')),
            if (!unlimited) ...[
              const SizedBox(height: 6),
              Text('أقصى خصم مسموح في المحل: $_capLabel — خصم السطر وخصم الفاتورة بيتحسبوا مع بعض.', key: const Key('lineDiscCap'), style: const TextStyle(fontSize: 12)),
              if (overCap)
                Text('الخصم أكبر من المسموح ($_capLabel). قلّله أو اطلب من صاحب المحل يزوّد الحد أو يفعّل لك «خصم بلا حد».', key: const Key('lineDiscOverCap'), style: const TextStyle(fontSize: 12, color: Colors.red)),
            ],
          ]),
          actions: [
            if (l.lineDiscountPiasters > 0) TextButton(key: const Key('lineDiscClear'), onPressed: () { current = const LineDiscount(piasters: 0, percent: 0); Navigator.pop(ctx, true); }, child: const Text('امسح الخصم')),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(key: const Key('lineDiscSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تمام')),
          ]);
      });
    });
    if (ok != true) { _refocus(); return; }
    setState(() => l.lineDiscountPiasters = current.piasters);
    _refocus();
  }

  /// The small icon-only toggle: this invoice's cost, for a permitted user pricing a discount.
  bool _costVisible = false;
  int? get _cartCost {
    if (cart.isEmpty) return null;
    var sum = 0;
    for (final l in cart.lines) {
      final c = _costs[l.unitId != null ? '${l.itemId}:${l.unitId}' : '${l.itemId}'];
      if (c == null) return null; // an item was added before its cost was known
      sum += lineAmount(l.isWeight, c, l.qty);
    }
    return sum;
  }


  /// Type a new price for one line (price_edit permission). The list price stays struck through next to it.
  Future<void> _editPrice(CartLine l) async {
    final t = TextEditingController(text: fmtMoney(l.effectivePricePiasters).replaceAll(',', ''));
    var cleared = false;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('سعر «${l.label}»'),
      content: TextField(key: const Key('priceEditField'), controller: t, autofocus: true, keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: l.isWeight ? 'سعر الكيلو الجديد' : 'السعر الجديد', hintText: fmtMoney(l.pricePiasters))),
      actions: [
        if (l.overridePricePiasters != null) TextButton(key: const Key('priceEditClear'), onPressed: () { cleared = true; Navigator.pop(ctx, true); }, child: const Text('رجوع لسعر القايمة')),
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('priceEditSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
      ],
    ));
    if (ok != true) { _refocus(); return; }
    if (cleared) { setState(() => l.overridePricePiasters = null); _refocus(); return; }
    final p = parseMoney(t.text);
    if (p == null || p < 0) { if (mounted) toast(context, 'السعر غير صحيح. اكتب أرقام فقط مثل 12 أو 12.50.', error: true); _refocus(); return; }
    setState(() => l.overridePricePiasters = p == l.pricePiasters ? null : p);
    _refocus();
  }

  Widget _summary(ColorScheme cs) {
    final has = !cart.isEmpty;
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Flexible(child: Text(k)), const SizedBox(width: 8), Flexible(child: Text(v, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w600)))]),
        );
    return SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // رفض البيع بيفضل مكتوب هنا بنص المنتج وحلّه، لحد ما الكاشير يقفله
      if (_saleError != null)
        Container(
          key: const Key('saleError'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
          decoration: BoxDecoration(
            color: const Color(0xFFFDECEA),
            border: Border.all(color: const Color(0xFFE57373)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.error_outline, color: Color(0xFFB71C1C)),
            const SizedBox(width: 8),
            Expanded(child: SelectableText('${_saleError!}', style: const TextStyle(color: Color(0xFFB71C1C), fontWeight: FontWeight.w600, height: 1.5))),
            IconButton(
              key: const Key('saleErrorClose'),
              tooltip: 'إغلاق الرسالة',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => setState(() => _saleError = null),
            ),
          ]),
        ),
      Card(
        margin: EdgeInsets.zero,
        color: cs.primary,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('الإجمالي المطلوب', style: TextStyle(color: cs.onPrimary.withValues(alpha: 0.85), fontSize: 16)),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(fmtMoney(cart.total), key: const Key('total'), style: TextStyle(color: cs.onPrimary, fontSize: 56, fontWeight: FontWeight.bold)),
            ),
            Text('جنيه مصري', style: TextStyle(color: cs.onPrimary.withValues(alpha: 0.85))),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(children: [
            Row(children: [
              Expanded(child: row('عدد الأصناف', '${cart.lines.length}')),
              if (widget.api.can('cost') && has)
                IconButton(key: const Key('cartCostBtn'), tooltip: 'تكلفة الفاتورة', visualDensity: VisualDensity.compact,
                  icon: Icon(_costVisible ? Icons.privacy_tip : Icons.privacy_tip_outlined, size: 18),
                  onPressed: () { setState(() => _costVisible = !_costVisible); _refocus(); }),
            ]),
            row('المجموع', fmtMoney(cart.subtotal)),
            if (cart.discountPiasters > 0) row('الخصم', '- ${fmtMoney(cart.discountPiasters)}'),
            if (_costVisible && widget.api.can('cost') && has) ...[
              row('التكلفة', _cartCost == null ? 'غير معروفة لصنف في الفاتورة' : fmtMoney(_cartCost!)),
              if (_cartCost != null) row('الربح', fmtMoney(cart.total - _cartCost!)),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 12),
      SizedBox(
        height: 72,
        child: FilledButton.icon(
          key: const Key('payBtn'),
          style: FilledButton.styleFrom(backgroundColor: Brand.money),
          icon: const Icon(Icons.payments_outlined, size: 32),
          onPressed: has ? _pay : null,
          label: const Text('دفع (F2)', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: SizedBox(height: 60, child: OutlinedButton.icon(onPressed: has ? _discount : null,
          icon: const Icon(Icons.percent, size: 24), label: const Text('خصم (F4)', style: TextStyle(fontSize: 17))))),
        const SizedBox(width: 8),
        Expanded(child: SizedBox(height: 60, child: OutlinedButton.icon(onPressed: has ? _hold : null,
          icon: const Icon(Icons.pause_circle_outline, size: 24), label: const Text('تعليق (F6)', style: TextStyle(fontSize: 17))))),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: SizedBox(height: 60, child: OutlinedButton.icon(onPressed: held.isNotEmpty && !has ? _resume : null,
          icon: const Icon(Icons.unarchive_outlined, size: 24),
          label: FittedBox(fit: BoxFit.scaleDown, child: Text('استدعاء معلّقة (${held.length})', style: const TextStyle(fontSize: 17)))))),
        const SizedBox(width: 8),
        Expanded(child: SizedBox(height: 60, child: OutlinedButton.icon(onPressed: has ? () { setState(cart.clear); _refocus(); } : null,
          icon: const Icon(Icons.delete_sweep_outlined, size: 24), label: const Text('تفريغ', style: TextStyle(fontSize: 17))))),
      ]),
      const SizedBox(height: 8),
      SizedBox(height: 52, child: OutlinedButton.icon(key: const Key('returnBtn'), onPressed: _return,
        icon: const Icon(Icons.undo), label: const Text('مرتجع بالرقم', style: TextStyle(fontSize: 16)))),
      SizedBox(height: 52, child: OutlinedButton.icon(key: const Key('reprintLast'), onPressed: _reprintLast,
        icon: const Icon(Icons.print), label: const Text('إعادة طباعة آخر فاتورة', style: TextStyle(fontSize: 16)))),
      SizedBox(height: 52, child: OutlinedButton.icon(key: const Key('tvBtn'), onPressed: _tvDialog,
        icon: const Icon(Icons.tv), label: Text(_tvOn ? 'شاشة العرض: شغالة' : 'شاشة العرض للعميل', style: const TextStyle(fontSize: 16)))),
      if (widget.kayan != null)
        AnimatedBuilder(
          animation: widget.kayan!,
          builder: (_, __) => widget.kayan!.state.configured
              ? SizedBox(height: 52, child: OutlinedButton.icon(key: const Key('kayanDirBtn'),
                  onPressed: () => showKayanDirectory(context, widget.api),
                  icon: const Icon(Icons.menu_book_outlined),
                  label: const Text('دليل المروه (قراءة فقط)', style: TextStyle(fontSize: 16))))
              : const SizedBox.shrink(),
        ),
    ]));
  }
}

/// Cash payment: quick amounts, live change, Enter confirms. A known customer phone applies his standing discount.
class PayDialog extends StatefulWidget {
  const PayDialog({super.key, required this.api, required this.subtotal, required this.discount});
  final Api api;
  /// The invoice before any invoice-level discount, and the manual invoice discount (0 when none).
  final int subtotal, discount;
  @override
  State<PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<PayDialog> {
  late final TextEditingController c = TextEditingController(text: fmtMoney(widget.subtotal - widget.discount).replaceAll(',', ''));
  /// الكارت اللي العميل دخّله بنفسه. مفيش أي حالة البرنامج بيكتب فيها كارت من عنده.
  final card = TextEditingController();
  /// محفظة (فودافون كاش) وإنستاباي: زي الكارت، مابيدخلوش الدرج ومابيرجعوش فكة.
  final wallet = TextEditingController();
  final instapay = TextEditingController();
  /// The one optional thing at payment: a phone number. Blank means an ordinary sale and nothing changes.
  final phone = TextEditingController();
  int? get cash => parseMoney(c.text);
  int get cardValue => parseMoney(card.text) ?? 0;
  int get walletValue => parseMoney(wallet.text) ?? 0;
  int get instapayValue => parseMoney(instapay.text) ?? 0;
  /// اللي اتدفع فعلًا: كاش + كارت + محفظة + إنستاباي.
  int? get paid => cash == null ? null : cash! + cardValue + walletValue + instapayValue;
  /// The standing discount of the customer whose phone is typed (null = no card discount on this sale).
  int? autoDisc, autoPct;
  String? custName;
  Timer? _deb;

  /// What the customer actually pays: the manual discount stands until a card discount replaces it.
  int get _effective => widget.subtotal - (autoDisc ?? widget.discount);

  @override
  void initState() {
    super.initState();
    phone.addListener(_phoneChanged);
  }

  @override
  void dispose() { _deb?.cancel(); c.dispose(); card.dispose(); wallet.dispose(); instapay.dispose(); phone.dispose(); super.dispose(); }

  void _phoneChanged() {
    _deb?.cancel();
    final p = phone.text.trim();
    if (!RegExp(r'^01\d{9}$').hasMatch(p)) {
      if (autoDisc != null || custName != null) setState(() { autoDisc = null; autoPct = null; custName = null; });
      return;
    }
    _deb = Timer(const Duration(milliseconds: 350), () => _lookup(p));
  }

  Future<void> _lookup(String p) async {
    try {
      final r = await widget.api.get('/loyalty/phone/$p');
      if (!mounted || phone.text.trim() != p || r is! Map) return;
      final pct = r['discountPct'] as int? ?? 0;
      setState(() {
        custName = r['name'] as String?;
        autoPct = pct > 0 ? pct : null;
        autoDisc = pct > 0 ? ((widget.subtotal * pct + 50) ~/ 100) : null;
        if (autoDisc != null && cash == widget.subtotal - widget.discount) _set(_effective); // an untouched cash field follows the new total
      });
    } catch (_) { /* a lookup hiccup never blocks a sale */ }
  }

  void _set(int piasters) => setState(() => c.text = fmtMoney(piasters).replaceAll(',', ''));

  void _ok() {
    final v = cash;
    if (v == null) return;
    Navigator.pop(context, {'cash': v, 'card': cardValue, 'wallet': walletValue, 'instapay': instapayValue,
      'phone': phone.text.trim(), if (autoDisc != null && autoDisc! > 0) 'discount': autoDisc});
  }

  @override
  Widget build(BuildContext context) {
    final v = cash;
    final total = _effective;
    final all = paid;
    final change = all == null ? null : all - total;
    return AlertDialog(scrollable: true,
      title: Text('الإجمالي ${fmtMoney(total)}'),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const Key('cashField'), controller: c, autofocus: true, style: const TextStyle(fontSize: 28),
            decoration: const InputDecoration(labelText: 'كاش', helperText: 'بيتعبى لوحده بالإجمالي؛ عدّله لو العميل دفع جزء كاش.'),
            onChanged: (_) => setState(() {}), onSubmitted: (_) => _ok(),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('cardField'), controller: card, keyboardType: TextInputType.number, style: const TextStyle(fontSize: 22),
            decoration: const InputDecoration(labelText: 'كارت', hintText: '0', helperText: 'اكتب المبلغ اللي اتدفع بالكارت، وسيب الكاش بالباقي.'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(
              key: const Key('walletField'), controller: wallet, keyboardType: TextInputType.number, style: const TextStyle(fontSize: 20),
              decoration: const InputDecoration(labelText: 'محفظة', hintText: '0', helperText: 'فودافون كاش وغيره'),
              onChanged: (_) => setState(() {}),
            )),
            const SizedBox(width: 10),
            Expanded(child: TextField(
              key: const Key('instapayField'), controller: instapay, keyboardType: TextInputType.number, style: const TextStyle(fontSize: 20),
              decoration: const InputDecoration(labelText: 'إنستاباي', hintText: '0', helperText: 'تحويل بنكي فوري'),
              onChanged: (_) => setState(() {}),
            )),
          ]),
          const SizedBox(height: 10),
          TextField(
            key: const Key('loyaltyPhone'), controller: phone, keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'رقم تليفون العميل (اختياري)', hintText: '01012345678',
              helperText: 'لو كتبته بتتحسب مشترياته على الرقم ده، ولو ليه خصم بيتطبق لوحده. سيبها فاضية لو بيع عادي.'),
          ),
          if (custName != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
            autoDisc != null ? 'العميل: $custName - خصم $autoPct% = ${fmtMoney(autoDisc!)}' : 'العميل: $custName',
            key: const Key('customerDiscount'), style: TextStyle(fontWeight: FontWeight.bold, color: autoDisc != null ? Brand.money : null))),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            ActionChip(label: const Text('المبلغ بالضبط'), onPressed: () => _set(total)),
            for (final n in [50, 100, 200, 500]) ActionChip(label: Text('$n'), onPressed: () => _set(n * 100)),
          ]),
          const SizedBox(height: 14),
          if (v == null)
            const Text('اكتب المبلغ بالأرقام فقط مثل 150 أو 150.50.', style: TextStyle(color: Colors.red))
          else if (change! >= 0) ...[
            const Text('الباقي للعميل'),
            Text(fmtMoney(change), key: const Key('changePreview'), style: TextStyle(fontSize: 36, fontWeight: FontWeight.bold, color: Brand.money)),
          ] else ...[
            const Text('المدفوع أقل من الفاتورة، والباقي هيتسجل على حساب العميل', style: TextStyle(color: Color(0xFFB26A00), fontWeight: FontWeight.bold)),
            Text(fmtMoney(-change), key: const Key('creditRemainder'), style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold, color: Color(0xFFB26A00))),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(key: const Key('confirmPay'), onPressed: v == null ? null : _ok, child: const Text('تأكيد الدفع')),
      ],
    );
  }
}

