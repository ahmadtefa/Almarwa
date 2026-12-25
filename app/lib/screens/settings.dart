import '../menu_prefs.dart';
import 'dart:convert';
import 'dart:io' show File;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import '../lan.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../version.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import '../qr_view.dart';
import '../money.dart';
import '../print_actions.dart';
import '../theme.dart';
import 'ui.dart';
import 'scale_settings.dart';
import 'drawer_settings.dart';
import 'price_bulk.dart';
import 'kayan.dart' show KayanScreen;

/// Shrinks a picked image to at most 384 px wide and returns PNG bytes (small enough for the server and the receipt).
Future<Uint8List> shrinkLogo(Uint8List bytes) async {
  final probe = await (await ui.instantiateImageCodec(bytes)).getNextFrame();
  final w = probe.image.width;
  probe.image.dispose();
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: w > 384 ? 384 : null);
  final img = (await codec.getNextFrame()).image;
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

String backupTitle(dynamic b) {
  final d = DateTime.tryParse('${b['at']}')?.toLocal();
  final t = d == null ? '${b['file']}' : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}  ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  return b['auto'] == true ? '$t (تلقائية)' : t;
}

/// Owner-only: shop settings, licence, backup.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.api, this.prefs, this.lanAddresses});
  final Api api;
  final Prefs? prefs;
  /// عناوين الجهاز على الشبكة؛ الاختبارات بتمررها بدل ما تقرا الشبكة الحقيقية.
  final Future<List<LanAddress>> Function()? lanAddresses;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Tiers as the owner set them: name + the amount that reaches them. Saved on every change.
  List<Map<String, dynamic>> _tiers = [];

  Future<void> _loadTiers() async {
    try {
      final r = await widget.api.get('/loyalty/tiers');
      if (mounted && r is List) setState(() => _tiers = [for (final t in r) {'name': '${t['name']}', 'minPiasters': (t['minPiasters'] as num).toInt()}]);
    } on ApiError { /* no settings permission: leave the card empty */ }
  }

  Future<void> _renameActivity(Map<String, dynamic> a) async {
    final name = TextEditingController(text: '${a['name']}');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('اسم النشاط'),
      content: TextField(key: const Key('activityNameField'), controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'الاسم')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('activitySave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('احفظ'))],
    ));
    if (ok != true) return;
    final r = await guard(context, () => widget.api.post('/activities/rename', {'id': a['id'], 'name': name.text}));
    if (r != null) { await widget.api.loadActivities(); widget.api.activityEpoch.value++; if (mounted) setState(() {}); }
  }

  Future<void> _addActivity() async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('نشاط جديد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('activityNameField'), controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'اسم النشاط', hintText: 'فرع المهندسين')),
        const SizedBox(height: 8),
        const Text('النشاط الجديد بيبدأ فاضي: أصناف وعملاء وفواتير وورديات ونسخ احتياطية لوحده. مفيش حاجة من النشاط الحالي بتتنقل.', style: TextStyle(fontSize: 12)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('activitySave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('أضف'))],
    ));
    if (ok != true) return;
    final r = await guard(context, () => widget.api.post('/activities', {'name': name.text}));
    if (r != null) { await widget.api.loadActivities(); widget.api.activityEpoch.value++; if (mounted) setState(() {}); }
  }

  Future<void> _saveTiers() async {
    final r = await guard(context, () => widget.api.put('/loyalty/tiers', {'tiers': _tiers}));
    if (r != null) toast(context, 'اتحفظت الشرائح.');
  }

  Future<void> _addTier() async {
    final name = TextEditingController(), amount = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('شريحة جديدة'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('tierName'), controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'اسم الشريحة', hintText: 'فضي')),
        TextField(key: const Key('tierAmount'), controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'تبدأ من مبلغ', hintText: '5000')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('tierSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('احفظ'))],
    ));
    if (ok != true) return;
    final a = parseMoney(amount.text);
    if (name.text.trim().isEmpty) { toast(context, 'اسم الشريحة مطلوب. اكتب اسم زي «فضي».', error: true); return; }
    if (a == null || a <= 0) { toast(context, 'المبلغ غير صحيح. اكتب مبلغ بالأرقام أكبر من صفر.', error: true); return; }
    setState(() => _tiers = [..._tiers, {'name': name.text.trim(), 'minPiasters': a}]..sort((x, y) => (x['minPiasters'] as int).compareTo(y['minPiasters'] as int)));
    await _saveTiers();
  }

  bool seesDrawer = true;
  /// الإتاحة: «lan» شبكة المحل، «local» الجهاز ده بس
  String exposure = 'lan';
  String idleMinutes = '30';
  /// الخزنة والبنك: إيداع عند قفل الوردية، وفي أنهي حساب
  bool closeDeposits = true;
  int? closeSafeId, closeBankId;
  List<dynamic> payAccounts = [];
  // «مسجل في القيمة المضافة» decides whether tax is computed at all; the rate is kept while it is off.
  bool vatRegistered = false;
  // The cashier's discount ceiling: no limit, a percentage, or a money amount.
  String discMode = 'NONE';
  final discAmount = TextEditingController();
  /// نسب الأسعار الافتراضية: البيع والجملة والتقسيط لكل شهر، وعدد الشهور الافتراضي للعرض في شاشة الصنف.
  final mSale = TextEditingController(), mWholesale = TextEditingController(), mInst = TextEditingController(), mMonths = TextEditingController();
  final addr = TextEditingController(), phone = TextEditingController(), retMax = TextEditingController(), retHours = TextEditingController(), server = TextEditingController(), shop = TextEditingController(), footer = TextEditingController(), disc = TextEditingController(), code = TextEditingController(), vat = TextEditingController();
  Map<String, dynamic>? lic;
  List<dynamic> backups = [];
  Map<String, dynamic>? backupInfo;
  String? logo;
  Uint8List? logoBytes;
  String? serverMsg;
  List<LanAddress>? lan; bool scanning = false;
  int get _port => Uri.tryParse(widget.api.baseUrl)?.port ?? 3100;
  Future<void> _loadLan() async { final l = await (widget.lanAddresses ?? localLanAddresses)(); if (!mounted) return; setState(() { lan = l; }); }
  Future<void> _scan() async {
    setState(() { scanning = true; serverMsg = 'بدوّر على السيرفر في الشبكة...'; });
    final mine = lan ?? await (widget.lanAddresses ?? localLanAddresses)();
    final f = mine.isEmpty ? null : await findServerOnLan(mine);
    if (!mounted) return;
    setState(() { scanning = false; if (f != null) { server.text = f; serverMsg = 'لقيت السيرفر: $f. اضغط «حفظ العنوان».'; } else { serverMsg = mine.isEmpty ? 'الجهاز مش متصل بشبكة. وصّل الكابل أو الواي فاي وجرّب تاني.' : 'ما لقيتش السيرفر. اتأكد إن جهاز السيرفر شغال ومتصل بنفس الشبكة، أو اكتب عنوانه بإيدك.'; } });
  }

  @override
  void initState() { super.initState(); _load(); _loadLan(); _loadTiers(); _loadAccounts(); }

  /// حسابات الخزنة والبنك للاختيار منها (بتتعمل لوحدها أول مرة من شاشة الخزنة والبنك).
  Future<void> _loadAccounts() async {
    try {
      final r = await widget.api.get('/accounts');
      if (mounted && r is Map && r['accounts'] is List) setState(() => payAccounts = r['accounts'] as List);
    } on ApiError { /* مش متاح دلوقتي: الخيارات تفضل فاضية */ }
  }

  Future<void> _load() async {
    final s = await guard(context, () => widget.api.get('/settings'));
    final l = await guard(context, () => widget.api.get('/license'));
    final b = await guard(context, () => widget.api.get('/backup'));
    final bi = await guard(context, () => widget.api.get('/backup/status'));
    final lg = await guard(context, () => widget.api.get('/settings/logo?scope=shop'));
    String? su; try { su = (await SharedPreferences.getInstance()).getString('serverUrl'); } catch (error) { debugPrint('serverUrl read failed: $error'); }
    if (!mounted) return;
    server.text = su ?? widget.api.baseUrl;
    logo = lg?['data'] as String?; logoBytes = decodeLogo(logo);
    setState(() {
      if (s != null) { seesDrawer = s['cashierSeesDrawer'] != '0';
        closeDeposits = '${s['shiftCloseDeposits'] ?? '1'}' != '0';
        closeSafeId = int.tryParse('${s['shiftCloseSafeId'] ?? ''}');
        closeBankId = int.tryParse('${s['shiftCloseBankId'] ?? ''}'); exposure = '${s['networkExposure'] ?? 'lan'}'; idleMinutes = '${s['sessionIdleMinutes'] ?? '30'}'; shop.text = s['shopName']; footer.text = s['receiptFooter']; disc.text = s['maxDiscountPct']; addr.text = s['shopAddress'] ?? ''; phone.text = s['shopPhone'] ?? ''; retMax.text = fmtMoney(int.tryParse('${s['cashierReturnMaxPiasters']}') ?? 50000).replaceAll(',', ''); retHours.text = '${s['returnWindowHours']}'; vat.text = '${s['vatPct'] ?? '0'}';
        vatRegistered = s['vatRegistered'] == '1';
        discMode = '${s['maxDiscountMode'] ?? 'NONE'}';
        discAmount.text = fmtMoney(int.tryParse('${s['maxDiscountAmountPiasters']}') ?? 0).replaceAll(',', '');
        mSale.text = '${s['marginSalePct'] ?? '25'}'; mWholesale.text = '${s['marginWholesalePct'] ?? '15'}';
        mInst.text = '${s['marginInstMonthlyPct'] ?? '5'}'; mMonths.text = '${s['instDefaultMonths'] ?? '6'}'; }
      lic = l as Map<String, dynamic>?;
      backups = (b as List?) ?? [];
      backupInfo = bi is Map<String, dynamic> ? bi : null;
    });
  }

  /// مراجعة أسعار الجملة اللي البرنامج كان بيحسبها لوحده: بتعرض القايمة بالقديم والصح الأول،
  /// والقرار للمستخدم — يا يمسحها (صفر = «مفيش سعر جملة» فالبيع بالجملة يرجع للقطاعي)،
  /// يا يكتب السعر الصح (التكلفة × نسبة الجملة الحالية). مفيش حاجة بتتنفذ من غير ضغطته.
  Future<void> _reviewAutoWholesale() async {
    final p = await guard(context, () => widget.api.post('/items/wholesale-auto', <String, dynamic>{}));
    if (p == null || !mounted) return;
    final rows = ((p['items'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final n = (p['count'] as num?)?.toInt() ?? rows.length;
    if (n == 0) { toast(context, 'مفيش أصناف سعر جملتها محسوب تلقائياً. كل الأصناف سليمة.'); return; }
    final shown = rows.take(200).toList();
    String? choice;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('$n صنف سعر جملته محسوب تلقائياً'),
      content: SizedBox(width: 560, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('الأصناف دي البرنامج حطّ لها سعر جملة من نفسه (التكلفة × نسبة الجملة) من غير ما تكتبه — بعضها اتحسب من أول رقم في التكلفة وقت الكتابة. اختار اللي يناسبك: يا يتشال سعر الجملة (يرجع البيع بالجملة لسعر القطاعي)، يا يتكتب السعر الصح. سعر البيع والتكلفة والمخزون مش هيتلمسوا.'),
        const SizedBox(height: 10),
        const Row(children: [Expanded(child: Text('الصنف', style: TextStyle(fontWeight: FontWeight.bold))),
          Text('التكلفة', style: TextStyle(fontWeight: FontWeight.bold)), SizedBox(width: 10),
          Text('الحالي', style: TextStyle(fontWeight: FontWeight.bold)), SizedBox(width: 10),
          Text('الصح', style: TextStyle(fontWeight: FontWeight.bold))]),
        const Divider(height: 12),
        for (final r in shown) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(key: Key('autoWholesaleRow-${r['id']}'), children: [
          Expanded(child: Text('${r['name']}', maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(fmtMoney((r['costPiasters'] as num?)?.toInt() ?? 0)), const SizedBox(width: 10),
          Text(fmtMoney((r['wholesalePiasters'] as num?)?.toInt() ?? 0), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red)), const SizedBox(width: 10),
          Text(fmtMoney((r['suggestedPiasters'] as num?)?.toInt() ?? 0), style: const TextStyle(fontWeight: FontWeight.bold)),
        ])),
        if (n > shown.length)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('وفي ${n - shown.length} صنف كمان.', style: const TextStyle(fontSize: 12))),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('سيبها زي ما هي')),
        OutlinedButton(key: const Key('clearAutoWholesale'), onPressed: () { choice = 'clear'; Navigator.pop(ctx, true); }, child: Text('امسح سعر الجملة من $n صنف')),
        FilledButton(key: const Key('fixAutoWholesale'), onPressed: () { choice = 'fix'; Navigator.pop(ctx, true); }, child: Text('اكتب السعر الصح لـ $n صنف')),
      ]));
    if (ok != true || choice == null || !mounted) return;
    final r = await guard(context, () => widget.api.post('/items/wholesale-auto', {'apply': choice}));
    if (r != null && mounted) {
      toast(context, choice == 'clear'
        ? 'اتشال سعر الجملة المحسوب من ${r['changed']} صنف. البيع بالجملة فيهم بقى بسعر القطاعي لحد ما تكتب سعر جملة.'
        : 'اتكتب سعر الجملة الصح لـ${r['changed']} صنف (التكلفة × نسبة الجملة). راجعهم في شاشة الأصناف.');
    }
  }

  /// اسم ولوجو القسم اللي على فاتورته وكشفه: «مروه للشنط» غير «مروه لايت للملابس».
  /// التعديل بيكتب إصدار براند جديد أول ما تبقى فيه فواتير بالبراند القديم، فالفواتير القديمة ما بتتغيّرش.
  Future<void> _editBrand(Map a) async {
    final id = a['id'] as int;
    Map? cur;
    try { final r = await widget.api.get('/settings/branding/$id'); if (r is Map) cur = r; } catch (_) { /* مش مالك أو مفيش نشاط */ }
    if (!mounted) return;
    final name = TextEditingController(text: '${cur?['customName'] ?? a['name'] ?? ''}');
    String? logoB64 = cur?['customLogo'] as String?;
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      scrollable: true,
      title: Text('اسم ولوجو «${a['name']}» على الفاتورة'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(key: const Key('brandName'), controller: name, decoration: const InputDecoration(labelText: 'الاسم على الفاتورة', hintText: 'مروه للشنط')),
        const SizedBox(height: 10),
        Row(children: [
          if (logoB64 != null) Padding(padding: const EdgeInsetsDirectional.only(end: 10),
            child: Image.memory(base64Decode(logoB64!), height: 56, gaplessPlayback: true, key: const Key('brandLogoPreview'))),
          OutlinedButton.icon(key: const Key('brandLogoPick'), onPressed: () async {
            final f = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg'], withData: true);
            final bytes = f?.files.firstOrNull?.bytes;
            if (bytes == null) return;
            try { final png = await shrinkLogo(bytes); setD(() => logoB64 = base64Encode(png)); }
            catch (_) { if (ctx.mounted) toast(ctx, 'تعذر قراءة الصورة. اختار ملف PNG أو JPG سليم.', error: true); }
          }, icon: const Icon(Icons.image, size: 18), label: Text(logoB64 == null ? 'اختار لوجو القسم' : 'غيّر اللوجو')),
          if (logoB64 != null) TextButton(key: const Key('brandLogoClear'), onPressed: () => setD(() => logoB64 = null), child: const Text('شيل اللوجو')),
        ]),
        const Padding(padding: EdgeInsets.only(top: 8), child: Text(
          'الاسم هنا هو اللي يطبع على فاتورة القسم وكشفه وتقاريره. القسم اللي مش حاطط اسم بياخد اسم ولوجو المحل العامّين. '
          'الفواتير اللي اتطبعت قبل كده بتفضل باسمها ولوجوها زي ما هي مهما اتغيّر القسم بعدها.', style: TextStyle(fontSize: 12))),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('brandSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('احفظ'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.put('/settings/branding', {'activityId': id, 'name': name.text.trim(), 'logo': logoB64}));
    if (r != null && mounted) { toast(context, 'اتحفظ اسم ولوجو «${a['name']}».'); setState(() {}); }
  }

  Future<void> _pickLogo() async {
    final f = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg'], withData: true);
    final bytes = f?.files.firstOrNull?.bytes;
    if (bytes == null || !mounted) return;
    try {
      final png = await shrinkLogo(bytes);
      if (!mounted) return;
      final r = await guard(context, () => widget.api.put('/settings/logo', {'data': base64Encode(png)}));
      if (r != null) _load();
    } catch (_) {
      if (mounted) toast(context, 'تعذر قراءة الصورة. اختار ملف PNG أو JPG سليم.', error: true);
    }
  }

  String _licText() {
    if (lic == null) return '';
    final m = {'trial': 'فترة تجربة', 'licensed': 'مفعّل', 'expired': 'منتهي'}[lic!['mode']];
    final left = lic!['daysLeft'] == null ? 'دائم' : 'المتبقي ${lic!['daysLeft']} يوم';
    return '$m - $left - عدد المستخدمين ${lic!['seats']}';
  }

  /// Restore/backup replace the whole shop: on a slow PC that takes minutes, way past the normal 15-second call limit.
  static const _slow = Duration(minutes: 10);

  /// Blocks the screen with a spinner while the server works, so a long restore never looks like a dead server.
  void _showBusy(String msg) {
    showDialog(context: context, barrierDismissible: false, builder: (_) => PopScope(canPop: false, child: AlertDialog(
      content: Row(children: [const CircularProgressIndicator(), const SizedBox(width: 16), Expanded(child: Text(msg))]))));
  }

  void _hideBusy() { if (mounted) Navigator.of(context, rootNavigator: true).pop(); }

  Future<void> _restore(String file, String title) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(scrollable: true, 
      title: const Text('استرجاع نسخة'),
      content: Text('هترجّع بيانات المحل زي ما كانت وقت: $title.\nأي بيع أو تعديل بعد الوقت ده هيتشال. وبنعمل نسخة من الحالي قبلها عشان تقدر ترجع لها.\nتكمل؟'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لا')), FilledButton(key: const Key('confirmRestore'), onPressed: () => Navigator.pop(context, true), child: const Text('أيوه، استرجع'))]));
    if (ok != true || !mounted) return;
    _showBusy('جاري الاسترجاع... ممكن ياخد كام دقيقة لو النسخة كبيرة أو الجهاز بطيء. متقفلش البرنامج.');
    final r = await guard(context, () => widget.api.post('/backup/restore', {'file': file}, _slow));
    _hideBusy();
    if (r != null && mounted) { toast(context, 'اتسترجعت النسخة.'); _load(); }
  }

  /// فولدر خارجي (فلاشة) للنسخة اليومية: بنختاره من الجهاز ونجرّب الكتابة فيه على طول.
  Future<void> _pickExternalDir() async {
    String? dir;
    try {
      dir = await FilePicker.platform.getDirectoryPath(dialogTitle: 'اختار فولدر النسخة الاحتياطية (فلاشة)');
    } catch (_) {
      if (mounted) toast(context, 'اختيار الفولدر شغال في نسخة ويندوز. من المتصفح استخدم «نسخة احتياطية الآن» وتحفظها في المكان اللي عايزه.', error: true);
      return;
    }
    if (dir == null || !mounted) return;
    await _setExternalDir(dir);
  }

  Future<void> _setExternalDir(String dir) async {
    final r = await guard(context, () => widget.api.put('/settings', {'backupExternalDir': dir}));
    if (r == null || !mounted) return;
    if (dir.isEmpty) { toast(context, 'اتشال الفولدر الخارجي. النسخ هتتحفظ على الجهاز بس.'); _load(); return; }
    // بنجرّب الكتابة فيه على طول: الفلاشة المقفولة أو المش متصلة تبان من أول مرة
    final ok = await guard(context, () => widget.api.post('/backup/external-check', {'dir': dir}));
    if (ok != null && mounted) toast(context, 'تمام: النسخة اليومية هتتنسخ على $dir كمان.');
    _load();
  }

  /// Makes the backup, then asks where to save a copy (the server keeps its own copy too).
  Future<void> _backupNow() async {
    _showBusy('جاري عمل النسخة الاحتياطية... ممكن تاخد دقيقة لو البيانات كبيرة.');
    final r = await guard(context, () => widget.api.post('/backup/now', null, _slow));
    _hideBusy();
    if (r == null || !mounted) return;
    _load();
    final file = (r as Map)['file'] as String;
    try {
      final got = await widget.api.get('/backup/file/$file', timeout: _slow);
      final bytes = base64Decode((got as Map)['data'] as String);
      final path = await FilePicker.platform.saveFile(dialogTitle: 'اختار مكان حفظ النسخة الاحتياطية', fileName: file, bytes: kIsWeb ? bytes : null);
      if (path == null) { if (mounted) toast(context, 'اتعملت نسخة احتياطية على الجهاز، ومحفظتش نسخة في مكان تاني.'); return; }
      if (!kIsWeb) await File(path).writeAsBytes(bytes);
      if (mounted) toast(context, 'اتعملت نسخة احتياطية واتحفظت في المكان اللي اخترته.');
    } catch (_) {
      if (mounted) toast(context, 'اتعملت نسخة احتياطية على الجهاز، لكن مقدرناش نحفظ نسخة في المكان اللي اخترته. جرّب مكان تاني.', error: true);
    }
  }

  /// Choose a backup file from the disk (a copy made by «نسخة احتياطية الآن», or the demo file), then restore it.
  Future<void> _pickBackup() async {
    final f = await FilePicker.platform.pickFiles(dialogTitle: 'اختار ملف النسخة الاحتياطية', type: FileType.any, withData: true);
    final bytes = f?.files.single.bytes;
    if (f == null || !mounted) return;
    if (bytes == null) { toast(context, 'مقدرناش نقرا الملف ده. اختار الملف تاني أو انسخه على سطح المكتب وجرّب.', error: true); return; }
    _showBusy('جاري رفع الملف...');
    final r = await guard(context, () => widget.api.post('/backup/import', {'data': base64Encode(bytes)}, _slow));
    _hideBusy();
    if (r == null || !mounted) return;
    await _restore((r as Map)['file'] as String, f.files.single.name);
  }


  List<Widget> _lanRows() {
    final l = lan;
    final th = Theme.of(context);
    Widget row(String label, String url, {Key? key}) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
      SizedBox(width: 150, child: Text(label, style: th.textTheme.bodySmall)),
      Expanded(child: SelectableText(url, key: key, textDirection: TextDirection.ltr, style: th.textTheme.titleSmall?.copyWith(color: th.colorScheme.primary))),
      IconButton(tooltip: 'انسخ العنوان', icon: const Icon(Icons.copy, size: 18), onPressed: () async { await Clipboard.setData(ClipboardData(text: url)); if (mounted) toast(context, 'اتنسخ العنوان.'); }),
    ]));
    return [
      Align(alignment: AlignmentDirectional.centerStart, child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Chip(avatar: Icon(l != null && l.isNotEmpty ? Icons.wifi_tethering : Icons.computer, size: 16), label: Text(l == null ? 'بنقرا عنوان الجهاز...' : l.isEmpty ? 'مفيش شبكة' : 'متاح على الشبكة')),
        Chip(label: Text('المنفذ: $_port')),
        IconButton(key: const Key('lanRefresh'), tooltip: 'حدّث', icon: const Icon(Icons.refresh, size: 20), onPressed: _loadLan),
      ])),
      const SizedBox(height: 8),
      row('العنوان على الجهاز ده', 'http://localhost:$_port'),
      if (l != null && l.isEmpty) const Padding(padding: EdgeInsets.only(top: 6), child: Text('الجهاز مش متصل بشبكة. وصّل الكابل أو الواي فاي وبعدين اضغط «حدّث».', key: Key('lanNone'))),
      if (l != null) for (var i = 0; i < l.length; i++) row('عنوان الشبكة (${l[i].name})', 'http://${l[i].ip}:$_port', key: i == 0 ? const Key('lanAddress') : null),
      if (l != null && l.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('لو دا جهاز السيرفر: اكتب عنوان الشبكة على باقي الأجهزة في خانة «عنوان السيرفر». لو جهاز تاني مش قادر يتصل، اسمح للبرنامج في جدار الحماية (Firewall).', style: th.textTheme.bodySmall)),
      // العنوان فوق مكتوب http: أي حد على نفس شبكة المحل يقدر يقرا الترافيك. الاستخدام الآمن على الشبكة
      // هو العنوان المشفّر (https) اللي بيتظبط من زرار شهادة الكاميرا.
      if (l != null && l.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.warning_amber_rounded, size: 16, color: th.colorScheme.error),
        const SizedBox(width: 6),
        Expanded(child: Text('العنوان اللي فوق غير مشفّر (http)، ومكتوب للاستخدام المحلي على جهاز السيرفر بس. أي جهاز تاني على الشبكة (تابلت أو موبايل أو كاشير) يستخدم العنوان المشفّر https من زرار «شهادة الكاميرا».', key: const Key('httpWarning'), style: th.textTheme.bodySmall?.copyWith(color: th.colorScheme.error))),
      ])),
    ];
  }

  /// شهادة الكاميرا: لينك التحميل + كود QR + خطوات التثبيت على أندرويد، والعنوان الآمن اللي يتكتب على الموبايل.
  Future<void> _cameraCertDialog() async {
    Map<String, dynamic>? net;
    try { net = (await widget.api.get('/network')) as Map<String, dynamic>; } on ApiError catch (e) { if (mounted) toast(context, e.message, error: true); }
    if (!mounted) return;
    final httpPort = (net?['httpPort'] as num?)?.toInt() ?? 3100;
    final httpsPort = (net?['httpsPort'] as num?)?.toInt() ?? httpPort + 1;
    final ip = (net?['address'] as String?) ?? Uri.tryParse(widget.api.baseUrl)?.host ?? '127.0.0.1';
    final link = 'http://$ip:$httpPort/server.crt';
    final safe = 'https://$ip:$httpsPort';
    final local = ip == '127.0.0.1' || ip == 'localhost';
    await showDialog<void>(context: context, builder: (c) => AlertDialog(scrollable: true,
      title: const Text('تثبيت شهادة الكاميرا على الموبايل'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('الكاميرا في المتصفح بتحتاج اتصال آمن. الشهادة دي هي شهادة السيرفر نفسه (مش سر)، وبتتحمّل على الموبايل مرة واحدة.'),
        const SizedBox(height: 10),
        Center(child: QrView(data: link, size: 160)),
        const SizedBox(height: 6),
        SelectableText(link, key: const Key('certLink'), textDirection: TextDirection.ltr, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        const Text('الخطوات على أندرويد:', style: TextStyle(fontWeight: FontWeight.bold)),
        const Text('١) افتح اللينك أو الكود ده من متصفح الموبايل ونزّل الملف.'),
        const Text('٢) الإعدادات → الأمان → التشفير وبيانات الاعتماد → تثبيت شهادة → «شهادة CA» → تثبيت على أي حال → اختار الملف.'),
        const Text('٣) اقفل كروم وافتحه، وبعدها افتح العنوان الآمن تحت.'),
        const SizedBox(height: 10),
        SelectableText('العنوان الآمن للموبايل: $safe', key: const Key('safeUrl'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        const Text('مهم: عنوان الجهاز لازم يفضل ثابت (احجز له عنوان من الراوتر)، لأن الشهادة فيها عناوين الجهاز وقت ما اتعملت. لو العنوان اتغيّر، الشهادة بتبطل والتحذير بيرجع.',
          style: TextStyle(fontSize: 12)),
        if (local) const Padding(padding: EdgeInsets.only(top: 6), child: Text('انت فاتح البرنامج من جهاز السيرفر نفسه؛ اللينك فوق معمول للموبايل على نفس شبكة المحل.',
          style: TextStyle(fontSize: 12))),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('تم'))],
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('بيانات المحل', style: Theme.of(context).textTheme.titleMedium),
      LabeledField('اسم المحل (يظهر على الإيصال)', TextField(key: const Key('shopName'), controller: shop, decoration: const InputDecoration())),
      LabeledField('العنوان (يظهر على الإيصال)', TextField(controller: addr, decoration: const InputDecoration())),
      LabeledField('التليفون (يظهر على الإيصال)', TextField(controller: phone, decoration: const InputDecoration())),
      LabeledField('سطر آخر الإيصال', TextField(controller: footer, decoration: const InputDecoration())),
      const SizedBox(height: 8),
      Text('الضريبة', style: Theme.of(context).textTheme.titleMedium),
      SwitchListTile(key: const Key('vatRegistered'), contentPadding: EdgeInsets.zero, value: vatRegistered, onChanged: (v) => setState(() => vatRegistered = v),
        title: const Text('مسجل في القيمة المضافة'),
        subtitle: const Text('لو مقفول: مفيش ضريبة بتتحسب ولا بتظهر على الإيصال. لو مفتوح: بتتحسب بالنسبة اللي تحت على الفواتير وبتظهر في تقرير المبيعات.')),
      LabeledField('نسبة الضريبة % (الأسعار شاملة الضريبة)', TextField(key: const Key('vatPct'), controller: vat, enabled: vatRegistered, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      const SizedBox(height: 8),
      Text('أقصى خصم للكاشير', style: Theme.of(context).textTheme.titleMedium),
      SegmentedButton<String>(key: const Key('maxDiscountMode'), segments: const [
        ButtonSegment(value: 'NONE', label: Text('بدون حد')),
        ButtonSegment(value: 'PCT', label: Text('نسبة')),
        ButtonSegment(value: 'AMOUNT', label: Text('مبلغ')),
      ], selected: {discMode}, onSelectionChanged: (v) => setState(() => discMode = v.first)),
      Padding(padding: const EdgeInsets.only(top: 4, bottom: 4), child: Text('«بدون حد»: الكاشير يخصم اللي هو عايزه. «نسبة»: سقف بنسبة من إجمالي الفاتورة قبل الخصم. «مبلغ»: سقف بمبلغ ثابت على الخصم.', style: Theme.of(context).textTheme.bodySmall)),
      if (discMode == 'PCT') LabeledField('نسبة أقصى خصم %', TextField(key: const Key('maxDiscountPct'), controller: disc, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      if (discMode == 'AMOUNT') LabeledField('أقصى خصم بالمبلغ', TextField(key: const Key('maxDiscountAmount'), controller: discAmount, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      const SizedBox(height: 8),
      Align(alignment: AlignmentDirectional.centerStart, child: FilledButton(key: const Key('saveSettings'), onPressed: () async {
        final amount = parseMoney(discAmount.text);
        if (discMode == 'AMOUNT' && (amount == null || amount < 0)) { toast(context, 'أقصى خصم بالمبلغ غير صحيح. اكتب مبلغ بالأرقام.', error: true); return; }
        final r = await guard(context, () => widget.api.put('/settings', {'shopName': shop.text, 'receiptFooter': footer.text, 'maxDiscountPct': disc.text, 'maxDiscountMode': discMode,
          'maxDiscountAmountPiasters': '${amount ?? 0}', 'shopAddress': addr.text, 'shopPhone': phone.text, 'vatRegistered': vatRegistered ? '1' : '0', 'vatPct': vat.text}));
        if (r != null && mounted) toast(context, 'اتحفظت الإعدادات.');
      }, child: const Text('حفظ'))),
      const Divider(height: 32),
      Text('نسب الأسعار', style: Theme.of(context).textTheme.titleMedium),
      Padding(padding: const EdgeInsets.only(top: 4, bottom: 4), child: Text('الأسعار بتتحسب من سعر الشراء: البيع والجملة بنسبة ربح، والتقسيط بنسبة لكل شهر × عدد الشهور. الأرقام دي افتراضية، وتتعدل لأي صنف لوحده من شاشة الصنف.', style: Theme.of(context).textTheme.bodySmall)),
      LabeledField('نسبة ربح البيع %', TextField(key: const Key('marginSalePct'), controller: mSale, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      LabeledField('نسبة ربح الجملة %', TextField(key: const Key('marginWholesalePct'), controller: mWholesale, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      LabeledField('نسبة التقسيط لكل شهر %', TextField(key: const Key('marginInstMonthlyPct'), controller: mInst, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      LabeledField('عدد شهور التقسيط الافتراضي', TextField(key: const Key('instDefaultMonths'), controller: mMonths, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      Align(alignment: AlignmentDirectional.centerStart, child: FilledButton(key: const Key('saveMargins'), onPressed: () async {
        final r = await guard(context, () => widget.api.put('/settings', {
          'marginSalePct': mSale.text.trim(), 'marginWholesalePct': mWholesale.text.trim(),
          'marginInstMonthlyPct': mInst.text.trim(), 'instDefaultMonths': mMonths.text.trim(),
        }));
        if (r != null && mounted) toast(context, 'اتحفظت نسب الأسعار.');
      }, child: const Text('حفظ النسب'))),
      const SizedBox(height: 10),
      SettingsCard(Icons.price_change_outlined, 'أسعار الجملة المحسوبة تلقائياً', [
        const Text('قبل ما يتصلح، شاشة الصنف كانت بتحسب سعر جملة من التكلفة × نسبة الجملة وتكتبه في خانة الصنف من غير ما تكتبه. '
            'الزرار ده بيلاقي الأصناف اللي سعر جملتها محسوب كده ويرجّعه «مفيش سعر جملة» بعد ما تراجع القايمة. '
            'سعر البيع والتكلفة والمخزون مش بيتلمسوا، ومفيش حاجة بتتمسح لوحدها.', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton.icon(key: const Key('reviewAutoWholesale'),
          onPressed: _reviewAutoWholesale, icon: const Icon(Icons.fact_check_outlined, size: 18),
          label: const Text('راجع الأصناف اللي سعر جملتها محسوب تلقائياً'))),
      ]),
      const Divider(height: 32),
      Text('لوجو المحل (على الإيصال والتقارير)', style: Theme.of(context).textTheme.titleMedium),
      Row(children: [
        if (logo != null) Padding(padding: const EdgeInsetsDirectional.only(end: 12), child: Image.memory(logoBytes ?? base64Decode(logo!), height: 64, gaplessPlayback: true, key: const Key('logoPreview'))),
        OutlinedButton.icon(key: const Key('pickLogo'), onPressed: _pickLogo, icon: const Icon(Icons.image), label: Text(logo == null ? 'اختار صورة اللوجو' : 'غيّر اللوجو')),
        if (logo != null) TextButton(key: const Key('removeLogo'), onPressed: () async { final r = await guard(context, () => widget.api.delete('/settings/logo')); if (r != null) _load(); }, child: const Text('شيل اللوجو')),
      ]),
      const Divider(height: 32),
      Text('المرتجعات', style: Theme.of(context).textTheme.titleMedium),
      LabeledField('أقصى مبلغ مرتجع يعمله الكاشير لوحده (فوقه محتاج موافقة مدير)', TextField(key: const Key('retMax'), controller: retMax, decoration: const InputDecoration())),
      LabeledField('مهلة المرتجع بالساعات (بعدها محتاج موافقة مدير)', TextField(key: const Key('retHours'), controller: retHours, decoration: const InputDecoration())),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton(key: const Key('saveReturns'), onPressed: () async {
        final m = parseMoney(retMax.text);
        if (m == null) { toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط.', error: true); return; }
        final r = await guard(context, () => widget.api.put('/settings', {'cashierReturnMaxPiasters': '$m', 'returnWindowHours': retHours.text.trim()}));
        if (r != null && mounted) toast(context, 'اتحفظت إعدادات المرتجع.');
      }, child: const Text('حفظ إعدادات المرتجع'))),
      const Divider(height: 32),
      ListenableBuilder(listenable: menuPrefs, builder: (_, __) => SwitchListTile(key: const Key('menuOnTop'), title: const Text('القائمة الرئيسية فوق'), subtitle: const Text('مقفول = القائمة على اليمين (وتقدر تخفيها وتظهرها بضغطة). بيتحفظ لكل جهاز.'), value: menuPrefs.top, onChanged: (v) => menuPrefs.setTop(v))),
      SwitchListTile(key: const Key('cashierSeesDrawer'), title: const Text('الكاشير يشوف ملخص الوردية ومبلغ الدرج'), subtitle: const Text('في شاشة «الوردية» بس (مش في شاشة البيع). لو قفلته الكاشير يعدّ الدرج من غير ما يعرف المفروض.'), value: seesDrawer, onChanged: (v) async {
        final r = await guard(context, () => widget.api.put('/settings', {'cashierSeesDrawer': v ? '1' : '0'}));
        if (r != null && mounted) setState(() => seesDrawer = v);
      }),
      // الخزنة والبنك: بيتودع فيهم تلقائيًا عند قفل الوردية، وفي أنهي حساب
      SwitchListTile(
        key: const Key('shiftCloseDeposits'),
        title: const Text('إيداع الفلوس في الخزنة والبنك عند قفل الوردية'),
        subtitle: const Text('الكاش اللي اتعد في الدرج بيروح الخزنة، وإجمالي الفيزا بيروح الحساب البنكي. مقفول = الفلوس تفضل في الدرج.'),
        value: closeDeposits,
        onChanged: (v) async {
          final r = await guard(context, () => widget.api.put('/settings', {'shiftCloseDeposits': v ? '1' : '0'}));
          if (r != null && mounted) setState(() => closeDeposits = v);
        },
      ),
      if (closeDeposits) ...[
        ListTile(
          key: const Key('shiftCloseSafe'),
          title: const Text('الخزنة اللي بيتودع فيها الكاش'),
          subtitle: Text(payAccounts.where((a) => '${a['type']}' == 'SAFE').isEmpty
            ? 'مفيش خزنة لسه — اعملها من شاشة «الخزنة والبنك».'
            : 'الكاش اللي في الدرج بيروح الخزنة دي عند القفل.'),
          trailing: DropdownButton<int?>(
            value: payAccounts.where((a) => '${a['type']}' == 'SAFE' && a['id'] == closeSafeId).isEmpty ? null : closeSafeId,
            hint: const Text('اختار خزنة'),
            items: [for (final a in payAccounts.where((a) => '${a['type']}' == 'SAFE'))
              DropdownMenuItem<int?>(value: a['id'] as int, child: Text('${a['name']}'))],
            onChanged: (v) async {
              final r = await guard(context, () => widget.api.put('/settings', {'shiftCloseSafeId': v == null ? '' : '$v'}));
              if (r != null && mounted) setState(() => closeSafeId = v);
            },
          ),
        ),
        ListTile(
          key: const Key('shiftCloseBank'),
          title: const Text('الحساب البنكي اللي بتتودع فيه الفيزا'),
          subtitle: Text(payAccounts.where((a) => '${a['type']}' == 'BANK').isEmpty
            ? 'مفيش حساب بنكي لسه — اعمله من شاشة «الخزنة والبنك».'
            : 'إجمالي الفيزا بيروح الحساب ده عند القفل.'),
          trailing: DropdownButton<int?>(
            value: payAccounts.where((a) => '${a['type']}' == 'BANK' && a['id'] == closeBankId).isEmpty ? null : closeBankId,
            hint: const Text('اختار بنك'),
            items: [for (final a in payAccounts.where((a) => '${a['type']}' == 'BANK'))
              DropdownMenuItem<int?>(value: a['id'] as int, child: Text('${a['name']}'))],
            onChanged: (v) async {
              final r = await guard(context, () => widget.api.put('/settings', {'shiftCloseBankId': v == null ? '' : '$v'}));
              if (r != null && mounted) setState(() => closeBankId = v);
            },
          ),
        ),
      ],
      SwitchListTile(
        key: const Key('networkExposure'),
        title: const Text('الإتاحة على شبكة المحل'),
        subtitle: Text(exposure == 'lan'
          ? 'مفتوح: أي جهاز على شبكة المحل (موبايل/تابلت) يقدر يفتح البرنامج. مفيش وصول من الإنترنت.'
          : 'مقفول: البرنامج على الجهاز ده بس. كاميرا الموبايل والتابلت مش هتوصل.'),
        value: exposure == 'lan',
        onChanged: (v) async {
          final want = v ? 'lan' : 'local';
          final r = await guard(context, () => widget.api.put('/settings', {'networkExposure': want}));
          if (r != null && mounted) {
            setState(() => exposure = want);
            toast(context, 'اتحفظ. الإعداد ده بيسري لما البرنامج يفتح تاني.');
          }
        },
      ),
      ListTile(
        key: const Key('sessionIdle'),
        title: const Text('قفل الجلسة بعد خمول'),
        subtitle: Text('$idleMinutes دقيقة من غير حركة، وبعدها البرنامج يطلب كلمة السر تاني.'),
        trailing: DropdownButton<String>(value: idleMinutes, items: const [
          DropdownMenuItem(value: '5', child: Text('٥ دقايق')),
          DropdownMenuItem(value: '15', child: Text('١٥ دقيقة')),
          DropdownMenuItem(value: '30', child: Text('٣٠ دقيقة')),
          DropdownMenuItem(value: '60', child: Text('ساعة')),
          DropdownMenuItem(value: '120', child: Text('ساعتين')),
        ], onChanged: (v) async {
          if (v == null) return;
          final r = await guard(context, () => widget.api.put('/settings', {'sessionIdleMinutes': v}));
          if (r != null && mounted) setState(() => idleMinutes = v);
        }),
      ),
      Text('الطباعة (على الجهاز ده)', style: Theme.of(context).textTheme.titleMedium),
      const Text('طابعة الفواتير، طابعة ملصقات الباركود، ورق الإيصال، ومقاس الملصق: كلها بقت في قايمة «الطباعة» في القائمة الرئيسية.', key: Key('printingMoved')),
      const SizedBox(height: 16),
      SettingsCard(Icons.storefront_outlined, 'الأنشطة', [
        const Text('كل نشاط محل لوحده: أصنافه وفواتيره وعملاؤه ووردياته ونسخه الاحتياطية. لو عندك نشاط واحد بس مش هتشوف قائمة تبديل.', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        for (final a in widget.api.activities)
          Row(key: Key('activityRow-${a['id']}'), children: [
            Expanded(child: Text('${a['name']}${a['id'] == widget.api.activityId ? '  (المفتوح)' : ''}', style: const TextStyle(fontWeight: FontWeight.bold))),
            IconButton(key: Key('activityRename-${a['id']}'), tooltip: 'غيّر الاسم', icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _renameActivity(a)),
            IconButton(key: Key('activityBrand-${a['id']}'), tooltip: 'اسم ولوجو القسم على الفاتورة', icon: const Icon(Icons.storefront_outlined, size: 18), onPressed: () => _editBrand(a)),
          ]),
        const SizedBox(height: 6),
        Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton.icon(key: const Key('activityAdd'), onPressed: _addActivity,
          icon: const Icon(Icons.add, size: 18), label: const Text('نشاط جديد'))),
      ]),
      const SizedBox(height: 16),
      SettingsCard(Icons.workspace_premium_outlined, 'شرائح العملاء (المشتريات المتراكمة)', [
        const Text('كل شريحة اسم ومبلغ. لما مشتريات عميل توصل المبلغ، بيظهر تنبيه في «التنبيهات» باسمه وباسم الشريحة. '
            'مفيش خصم بيتطبق تلقائي في شاشة البيع.', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        if (_tiers.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('مفيش شرائح. ضيف شريحة زي «فضي» من 5000 جنيه.')),
        for (var i = 0; i < _tiers.length; i++)
          Row(key: Key('tier-$i'), children: [
            Expanded(flex: 3, child: Text('${_tiers[i]['name']}', style: const TextStyle(fontWeight: FontWeight.bold))),
            Expanded(flex: 2, child: Text('من ${fmtMoney(_tiers[i]['minPiasters'] as int)}')),
            IconButton(key: Key('tierRemove-$i'), tooltip: 'شيل الشريحة', icon: const Icon(Icons.delete_outline, size: 18),
              onPressed: () { setState(() => _tiers.removeAt(i)); _saveTiers(); }),
          ]),
        const SizedBox(height: 6),
        Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton.icon(key: const Key('tierAdd'), onPressed: _addTier,
          icon: const Icon(Icons.add, size: 18), label: const Text('شريحة جديدة'))),
      ]),
      SettingsCard(Icons.trending_up, 'تنبيه هامش الربح', [MarginSettings(api: widget.api)]),
      SettingsCard(Icons.point_of_sale_outlined, 'درج الكاشير', [DrawerSettings(api: widget.api)]),
      SettingsCard(Icons.scale_outlined, 'باركود الميزان', [ScaleSettings(api: widget.api)]),
      const SizedBox(height: 16),
      SettingsCard(Icons.lan_outlined, 'الاتصال بالسيرفر', [
      if (!kIsWeb) ..._lanRows(),
      LabeledField('عنوان السيرفر', hint: 'على جهاز السيرفر: http://localhost:3100. على باقي الأجهزة: عنوان جهاز السيرفر.', TextField(key: const Key('serverField'), controller: server, textDirection: TextDirection.ltr, decoration: const InputDecoration())),
      Row(children: [
        OutlinedButton(key: const Key('testServer'), onPressed: () async { try { await Api(server.text.trim()).get('/ping'); setState(() => serverMsg = 'الاتصال شغال.'); } on ApiError catch (e) { setState(() => serverMsg = e.message); } }, child: const Text('جرّب الاتصال')),
        const SizedBox(width: 8),
        if (!kIsWeb) OutlinedButton(key: const Key('findServer'), onPressed: scanning ? null : _scan, child: const Text('دوّر على السيرفر')),
        const SizedBox(width: 8),
        FilledButton(key: const Key('saveServer'), onPressed: () async { widget.api.baseUrl = server.text.trim(); try { await (await SharedPreferences.getInstance()).setString('serverUrl', widget.api.baseUrl); } catch (error) { debugPrint('serverUrl save failed: $error'); } if (mounted) toast(context, 'اتحفظ عنوان السيرفر.'); }, child: const Text('حفظ العنوان')),
      ]),
      if (serverMsg != null) Padding(padding: const EdgeInsets.only(top: 6), child: SelectableText(serverMsg!)),
      const SizedBox(height: 10),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton.icon(
        key: const Key('cameraCertBtn'),
        icon: const Icon(Icons.phonelink_lock_outlined),
        onPressed: () => _cameraCertDialog(),
        label: const Text('تثبيت شهادة الكاميرا على الموبايل'))),
      ]),
      const SizedBox(height: 16),
      const Divider(height: 32),
      Text('الاتصال بالمروه', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      const Text('اختياري. الجهاز بيشتغل لوحده من غير المروه، ولو اتقترن بالمروه بتترحّل الفواتير له والأصناف والأسعار بتيجي منه.'),
      const SizedBox(height: 8),
      Align(alignment: AlignmentDirectional.centerStart, child: FilledButton.icon(key: const Key('openKayan'), icon: const Icon(Icons.sync_alt), onPressed: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => KayanScreen(api: widget.api)));
      }, label: const Text('إعدادات الاتصال بالمروه'))),
      const Divider(height: 32),
      Text('الشكل', style: Theme.of(context).textTheme.titleMedium),
      if (widget.prefs != null) ListenableBuilder(listenable: widget.prefs!, builder: (_, __) => Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<bool>(segments: const [ButtonSegment(value: false, label: Text('فاتح')), ButtonSegment(value: true, label: Text('داكن'))], selected: {widget.prefs!.dark}, onSelectionChanged: (v) => widget.prefs!.setDark(v.first)),
        const Text('حجم الخط:'),
        IconButton(onPressed: stepScale(widget.prefs!.scale, -1) == null ? null : widget.prefs!.smaller, icon: const Icon(Icons.remove)),
        Text(scalePercent(widget.prefs!.scale)),
        IconButton(onPressed: stepScale(widget.prefs!.scale, 1) == null ? null : widget.prefs!.bigger, icon: const Icon(Icons.add)),
        TextButton(onPressed: widget.prefs!.resetScale, child: const Text('الحجم الأصلي')),
      ])),
      const Divider(height: 32),
      Text('عن البرنامج', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Row(key: const Key('aboutAlmarwa'), children: [
        Image.asset(Theme.of(context).brightness == Brightness.dark ? 'assets/branding/almarwa-logo-full-dark.png' : 'assets/branding/almarwa-logo-full.png', height: 64, errorBuilder: (_, __, ___) => const SizedBox(height: 64)),
        const SizedBox(width: 12),
        const Expanded(child: Text('المروه لايت\nبرنامج إدارة المحل: كاشير ومخزون وتقارير.\n$kBuildLabel', key: Key('buildLabel'))),
      ]),
      const Divider(height: 32),
      Text('الترخيص', style: Theme.of(context).textTheme.titleMedium),
      Text(_licText(), key: const Key('licText')),
      SelectableText('كود الجهاز: ${lic?['machineId'] ?? ''}'),
      const Text('لطلب التفعيل أو التجديد: اضغط «تفعيل» أعلى الشاشة (أثناء التجربة) وهتلاقي كود الطلب.'),
      LabeledField('كود التفعيل من المورّد (ALM1...)', TextField(controller: code, decoration: const InputDecoration())),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton(onPressed: () async {
        final r = await guard(context, () => widget.api.post('/license/activate', {'code': code.text}));
        if (r != null) { code.clear(); if (mounted) toast(context, 'تم التفعيل.'); _load(); }
      }, child: const Text('تفعيل'))),
      const Divider(height: 32),
      Text('النسخ الاحتياطي', style: Theme.of(context).textTheme.titleMedium),
      const Text('بيتعمل نسخة تلقائي مرة كل يوم، وبنحتفظ بآخر 7 نسخ تلقائية وآخر 7 نسخ يدوية.'),
      if (backupInfo != null) SelectableText('مكان النسخ على الجهاز: ${backupInfo!['folder']}'),
      const SizedBox(height: 8),
      const Text('نسخة يومية على فلاشة أو فولدر خارجي (اختياري)', style: TextStyle(fontWeight: FontWeight.bold)),
      Text('${backupInfo?['externalDir'] ?? ''}'.isEmpty
          ? 'مش متظبط: النسخ بتتحفظ على الجهاز بس.'
          : 'الفولدر الخارجي: ${backupInfo!['externalDir']}',
        key: const Key('extDirText'), style: const TextStyle(fontSize: 13)),
      if (backupInfo?['lastExternalError'] != null)
        Text('${backupInfo!['lastExternalError']}', key: const Key('extDirError'), style: const TextStyle(color: Colors.red)),
      Row(children: [
        OutlinedButton.icon(key: const Key('pickExtDir'), icon: const Icon(Icons.usb), onPressed: _pickExternalDir, label: const Text('اختار الفولدر')),
        const SizedBox(width: 8),
        if ('${backupInfo?['externalDir'] ?? ''}'.isNotEmpty)
          TextButton(key: const Key('clearExtDir'), onPressed: () => _setExternalDir(''), child: const Text('شيل')),
      ]),
      if (backupInfo?['lastError'] != null) Text('آخر نسخة تلقائية فشلت: ${backupInfo!['lastError']}. اتأكد من مساحة القرص وجرّب «نسخة احتياطية الآن».', style: const TextStyle(color: Colors.red)),
      Align(alignment: AlignmentDirectional.centerStart, child: FilledButton.icon(key: const Key('backupNow'), icon: const Icon(Icons.save_alt), onPressed: _backupNow, label: const Text('نسخة احتياطية الآن'))),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton.icon(key: const Key('restoreFromFile'), icon: const Icon(Icons.folder_open), onPressed: _pickBackup, label: const Text('استرجاع من ملف...'))),
      for (final b in backups)
        ListTile(
          dense: true,
          title: Text(backupTitle(b)),
          subtitle: Text('${((b['bytes'] as int) / 1024).ceil()} كيلوبايت'),
          trailing: TextButton(
            onPressed: () => _restore(b['file'] as String, backupTitle(b)),
            child: const Text('استرجاع'),
          ),
        ),
    ]);
  }
}
