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
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import '../theme.dart';
import 'ui.dart';
import 'scale_settings.dart';
import 'drawer_settings.dart';
import 'price_bulk.dart';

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
  const SettingsScreen({super.key, required this.api, this.prefs});
  final Api api;
  final Prefs? prefs;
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
  final addr = TextEditingController(), phone = TextEditingController(), retMax = TextEditingController(), retHours = TextEditingController(), server = TextEditingController(), shop = TextEditingController(), footer = TextEditingController(), disc = TextEditingController(), code = TextEditingController(), vat = TextEditingController();
  Map<String, dynamic>? lic;
  List<dynamic> backups = [];
  Map<String, dynamic>? backupInfo;
  String? logo;
  PrintPrefs pp = PrintPrefs();
  List<Printer> printers = [];
  bool loadingPrinters = false;
  Uint8List? logoBytes;
  String? serverMsg;
  List<LanAddress>? lan; bool scanning = false;
  int get _port => Uri.tryParse(widget.api.baseUrl)?.port ?? 3100;
  Future<void> _loadLan() async { final l = await localLanAddresses(); if (!mounted) return; setState(() { lan = l; }); }
  Future<void> _scan() async {
    setState(() { scanning = true; serverMsg = 'بدوّر على السيرفر في الشبكة...'; });
    final mine = lan ?? await localLanAddresses();
    final f = mine.isEmpty ? null : await findServerOnLan(mine);
    if (!mounted) return;
    setState(() { scanning = false; if (f != null) { server.text = f; serverMsg = 'لقيت السيرفر: $f. اضغط «حفظ العنوان».'; } else { serverMsg = mine.isEmpty ? 'الجهاز مش متوصل بشبكة. وصّل الكابل أو الواي فاي وجرّب تاني.' : 'ما لقيتش السيرفر. اتأكد إن جهاز السيرفر شغال ومتوصل بنفس الشبكة، أو اكتب عنوانه بإيدك.'; } });
  }

  @override
  void initState() { super.initState(); _load(); _loadLan(); _loadTiers(); }

  Future<void> _load() async {
    final s = await guard(context, () => widget.api.get('/settings'));
    final l = await guard(context, () => widget.api.get('/license'));
    final b = await guard(context, () => widget.api.get('/backup'));
    final bi = await guard(context, () => widget.api.get('/backup/status'));
    final lg = await guard(context, () => widget.api.get('/settings/logo'));
    final ppl = await PrintPrefs.load();
    String? su; try { su = (await SharedPreferences.getInstance()).getString('serverUrl'); } catch (_) {}
    if (!mounted) return;
    server.text = su ?? widget.api.baseUrl;
    logo = lg?['data'] as String?; logoBytes = decodeLogo(logo); pp = ppl;
    setState(() {
      if (s != null) { seesDrawer = s['cashierSeesDrawer'] != '0'; shop.text = s['shopName']; footer.text = s['receiptFooter']; disc.text = s['maxDiscountPct']; addr.text = s['shopAddress'] ?? ''; phone.text = s['shopPhone'] ?? ''; retMax.text = fmtMoney(int.tryParse('${s['cashierReturnMaxPiasters']}') ?? 50000).replaceAll(',', ''); retHours.text = '${s['returnWindowHours']}'; vat.text = '${s['vatPct'] ?? '0'}'; }
      lic = l as Map<String, dynamic>?;
      backups = (b as List?) ?? [];
      backupInfo = bi is Map<String, dynamic> ? bi : null;
    });
  }

  /// Asking Windows for the printer list can stall the whole window for many seconds when a
  /// network or offline printer is installed, so it is done only when the owner asks for it,
  /// never while this screen opens (opening another menu right after used to look frozen).
  Future<void> _refreshPrinters() async {
    setState(() => loadingPrinters = true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    List<Printer> pl = [];
    try { pl = await Printing.listPrinters(); } catch (_) {}
    if (!mounted) return;
    setState(() { printers = pl; loadingPrinters = false; });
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

  Future<void> _preview() async {
    final pp = await PrintPrefs.load();
    final r = ReceiptData(shopName: shop.text, footer: footer.text, address: addr.text, phone: phone.text, logo: decodeLogo(logo), cashier: widget.api.name, paperMm: pp.paperMm, paperKind: pp.paperKind,
      number: 1, at: DateTime.now(), lines: [ReceiptLine('صنف تجريبي', '1', 1000, 1000, code: '123456')], subtotal: 1000, discount: 0, total: 1000, cash: 1000, card: 0, change: 0);
    await showPdfPreview(context, 'preview', () => buildReceiptPdf(r));
  }

  Future<void> _previewLabel() async {
    final pp = await PrintPrefs.load();
    await showPdfPreview(context, 'label-preview', () => buildLabelsPdf([LabelItem('صنف تجريبي', '1234567890', 1000, 1)], wmm: pp.labelWmm.toDouble(), hmm: pp.labelHmm.toDouble()));
  }

  Future<void> _testPrint() async {
    final now = DateTime.now();
    final r = ReceiptData(shopName: shop.text, footer: footer.text, address: addr.text, phone: phone.text, logo: decodeLogo(logo), cashier: widget.api.name, paperMm: pp.paperMm,
        number: 0, at: now, lines: [ReceiptLine('صنف تجريبي', '2', 1000, 2000)], subtotal: 2000, discount: 0, total: 2000, cash: 2000, card: 0, change: 0);
    try { await printReceipt(r, prefs: pp, silent: true); } catch (_) { if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متوصلة ومتعرفة على الجهاز وإنها الطابعة المختارة.', error: true); }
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
      if (l != null && l.isEmpty) const Padding(padding: EdgeInsets.only(top: 6), child: Text('الجهاز مش متوصل بشبكة. وصّل الكابل أو الواي فاي وبعدين اضغط «حدّث».', key: Key('lanNone'))),
      if (l != null) for (var i = 0; i < l.length; i++) row('عنوان الشبكة (${l[i].name})', 'http://${l[i].ip}:$_port', key: i == 0 ? const Key('lanAddress') : null),
      if (l != null && l.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('لو دا جهاز السيرفر: اكتب عنوان الشبكة على باقي الأجهزة في خانة «عنوان السيرفر». لو جهاز تاني مش قادر يتصل، اسمح للبرنامج في جدار الحماية (Firewall).', style: th.textTheme.bodySmall)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('بيانات المحل', style: Theme.of(context).textTheme.titleMedium),
      LabeledField('اسم المحل (يظهر على الإيصال)', TextField(key: const Key('shopName'), controller: shop, decoration: const InputDecoration())),
      LabeledField('العنوان (يظهر على الإيصال)', TextField(controller: addr, decoration: const InputDecoration())),
      LabeledField('التليفون (يظهر على الإيصال)', TextField(controller: phone, decoration: const InputDecoration())),
      LabeledField('سطر آخر الإيصال', TextField(controller: footer, decoration: const InputDecoration())),
      LabeledField('أقصى خصم للكاشير %', TextField(controller: disc, decoration: const InputDecoration())),
      LabeledField('ضريبة القيمة المضافة % (الأسعار شاملة الضريبة، 0 = مش مسجّل)', TextField(key: const Key('vatPct'), controller: vat, keyboardType: TextInputType.number, decoration: const InputDecoration())),
      const SizedBox(height: 8),
      Align(alignment: AlignmentDirectional.centerStart, child: FilledButton(key: const Key('saveSettings'), onPressed: () async {
        final r = await guard(context, () => widget.api.put('/settings', {'shopName': shop.text, 'receiptFooter': footer.text, 'maxDiscountPct': disc.text, 'shopAddress': addr.text, 'shopPhone': phone.text, 'vatPct': vat.text}));
        if (r != null && mounted) toast(context, 'اتحفظت الإعدادات.');
      }, child: const Text('حفظ'))),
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
      Text('الطباعة (على الجهاز ده)', style: Theme.of(context).textTheme.titleMedium),
      SwitchListTile(key: const Key('autoPrint'), title: const Text('اطبع الإيصال تلقائي بعد كل بيع'), subtitle: const Text('لما تدوس «دفع» الفاتورة تتطبع لوحدها. لو اخترت طابعة بتطبع من غير نافذة، ولو مفيش طابعة (أو من المتصفح) بتظهر نافذة الطباعة. أطفيه لو مش عايز طباعة تلقائي.'), value: pp.autoPrint, onChanged: (v) async { setState(() => pp.autoPrint = v); await pp.save(); }),
      LabeledField('الطابعة', hint: 'القائمة مش بتتحمل لوحدها عشان البرنامج ما يتعطلش. اضغط «اعرض الطابعات» لما تحتاج تغيّر الطابعة.',
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: DropdownButtonFormField<String?>(
            key: const Key('printerPick'),
            isExpanded: true,
            initialValue: pp.printerUrl,
            decoration: const InputDecoration(),
            items: [
              const DropdownMenuItem(value: null, child: Text('اسأل كل مرة (نافذة الطباعة)')),
              if (pp.printerUrl != null && !printers.any((p) => p.url == pp.printerUrl)) DropdownMenuItem(value: pp.printerUrl, child: Text(pp.printerName ?? pp.printerUrl!)),
              for (final p in printers) DropdownMenuItem(value: p.url, child: Text(p.name)),
            ],
            onChanged: (v) async { setState(() { pp.printerUrl = v; pp.printerName = printers.where((p) => p.url == v).firstOrNull?.name ?? pp.printerName; if (v == null) pp.printerName = null; }); await pp.save(); },
          )),
          const SizedBox(width: 8),
          OutlinedButton.icon(key: const Key('listPrinters'), onPressed: loadingPrinters ? null : _refreshPrinters, icon: loadingPrinters ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.print_outlined), label: Text(loadingPrinters ? 'بندوّر...' : 'اعرض الطابعات')),
        ])),
      LabeledField('طابعة الملصقات (الباركود)', hint: 'لو اخترتها، ملصقات الباركود بتتطبع عليها مباشرة من غير نافذة. سيبها «اسأل كل مرة» لو الملصقات على نفس طابعة الإيصالات.',
        DropdownButtonFormField<String?>(
          key: const Key('labelPrinterPick'),
          isExpanded: true,
          initialValue: pp.labelPrinterUrl,
          decoration: const InputDecoration(),
          items: [
            const DropdownMenuItem(value: null, child: Text('اسأل كل مرة (نافذة الطباعة)')),
            if (pp.labelPrinterUrl != null && !printers.any((p) => p.url == pp.labelPrinterUrl)) DropdownMenuItem(value: pp.labelPrinterUrl, child: Text(pp.labelPrinterName ?? pp.labelPrinterUrl!)),
            for (final p in printers) DropdownMenuItem(value: p.url, child: Text(p.name)),
          ],
          onChanged: (v) async { setState(() { pp.labelPrinterUrl = v; pp.labelPrinterName = printers.where((p) => p.url == v).firstOrNull?.name ?? pp.labelPrinterName; if (v == null) pp.labelPrinterName = null; }); await pp.save(); },
        )),
      const SizedBox(height: 8),
      Row(children: [
        const Text('عرض الورق:'),
        const SizedBox(width: 8),
        SegmentedButton<String>(key: const Key('paper'), segments: const [ButtonSegment(value: 'ROLL80', label: Text('رول 80')), ButtonSegment(value: 'ROLL58', label: Text('رول 58')), ButtonSegment(value: 'A5', label: Text('A5')), ButtonSegment(value: 'A4', label: Text('A4'))],
          selected: {pp.paperKind == 'ROLL' ? (pp.paperMm == 58 ? 'ROLL58' : 'ROLL80') : pp.paperKind},
          onSelectionChanged: (v) async { setState(() { final k = v.first; if (k.startsWith('ROLL')) { pp.paperKind = 'ROLL'; pp.paperMm = k == 'ROLL58' ? 58 : 80; } else { pp.paperKind = k; } }); await pp.save(); }),
        const SizedBox(width: 24),
        const Text('عدد النسخ:'),
        IconButton(icon: const Icon(Icons.remove), onPressed: pp.copies > 1 ? () async { setState(() => pp.copies--); await pp.save(); } : null),
        Text('${pp.copies}'),
        IconButton(icon: const Icon(Icons.add), onPressed: pp.copies < 5 ? () async { setState(() => pp.copies++); await pp.save(); } : null),
      ]),
      Row(children: [
        OutlinedButton.icon(key: const Key('testPrint'), onPressed: _testPrint, icon: const Icon(Icons.print), label: const Text('طباعة إيصال تجريبي')),
        const SizedBox(width: 8),
        TextButton.icon(key: const Key('testPreview'), onPressed: _preview, icon: const Icon(Icons.visibility_outlined), label: const Text('معاينة قبل الطباعة')),
      ]),
      const SizedBox(height: 8),
      LabeledField('مقاس ملصق الباركود (عرض × ارتفاع بالمليمتر)', hint: 'الملصق بيترسم على المقاس ده بالظبط: الاسم فوق، الباركود في النص، السعر تحت.',
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, children: [
            for (final sz in const [(50, 30), (40, 25), (60, 40), (100, 50)]) ActionChip(key: Key('labelSize-${sz.$1}x${sz.$2}'), label: Text('${sz.$1}×${sz.$2}'),
              onPressed: () async { setState(() { pp.labelWmm = sz.$1; pp.labelHmm = sz.$2; }); await pp.save(); }),
          ]),
          Row(children: [
            SizedBox(width: 90, child: TextField(key: const Key('labelW'), keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'العرض'), controller: TextEditingController(text: '${pp.labelWmm}'),
              onSubmitted: (v) async { final n = int.tryParse(v); if (n != null && n >= 20 && n <= 210) { setState(() => pp.labelWmm = n); await pp.save(); } })),
            const SizedBox(width: 8),
            SizedBox(width: 90, child: TextField(key: const Key('labelH'), keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الارتفاع'), controller: TextEditingController(text: '${pp.labelHmm}'),
              onSubmitted: (v) async { final n = int.tryParse(v); if (n != null && n >= 15 && n <= 297) { setState(() => pp.labelHmm = n); await pp.save(); } })),
            const SizedBox(width: 8),
            TextButton.icon(key: const Key('labelPreview'), onPressed: _previewLabel, icon: const Icon(Icons.visibility_outlined), label: const Text('معاينة الملصق')),
          ]),
        ])),
      const SizedBox(height: 16),
      SettingsCard(Icons.storefront_outlined, 'الأنشطة', [
        const Text('كل نشاط محل لوحده: أصنافه وفواتيره وعملاؤه ووردياته ونسخه الاحتياطية. لو عندك نشاط واحد بس مش هتشوف قائمة تبديل.', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        for (final a in widget.api.activities)
          Row(key: Key('activityRow-${a['id']}'), children: [
            Expanded(child: Text('${a['name']}${a['id'] == widget.api.activityId ? '  (المفتوح)' : ''}', style: const TextStyle(fontWeight: FontWeight.bold))),
            IconButton(key: Key('activityRename-${a['id']}'), tooltip: 'غيّر الاسم', icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _renameActivity(a)),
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
        FilledButton(key: const Key('saveServer'), onPressed: () async { widget.api.baseUrl = server.text.trim(); try { await (await SharedPreferences.getInstance()).setString('serverUrl', widget.api.baseUrl); } catch (_) {} if (mounted) toast(context, 'اتحفظ عنوان السيرفر.'); }, child: const Text('حفظ العنوان')),
      ]),
      if (serverMsg != null) Padding(padding: const EdgeInsets.only(top: 6), child: SelectableText(serverMsg!)),
      ]),
      const SizedBox(height: 16),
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
        const Expanded(child: Text('المروه لايت\nبرنامج إدارة المحل: كاشير ومخزون وتقارير.')),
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
      if (backupInfo != null) SelectableText('مكان النسخ على الجهاز: ${backupInfo!['folder']}  (انسخ الفولدر ده على فلاشة من وقت لتاني)'),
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
