import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../kayan.dart';
import '../kayan_alerts.dart';
import '../lan.dart';
import '../money.dart';
import 'ui.dart';

/// Manager only: the connection between this till and a KAYAN server. A cashier never sees this screen (the server
/// refuses it too, with the settings permission), and nothing here blocks a sale: pairing, sending and unlinking are
/// all things a manager does while the till keeps selling.
class KayanScreen extends StatefulWidget {
  const KayanScreen({super.key, required this.api});
  final Api api;
  @override
  State<KayanScreen> createState() => _KayanScreenState();
}

class _KayanScreenState extends State<KayanScreen> {
  Map<String, dynamic>? _status;
  bool _loading = true, _busy = false, _scanning = false;
  List<KayanWarehouse> _warehouses = const [];
  String? _serverMsg;
  final _server = TextEditingController(), _device = TextEditingController(), _code = TextEditingController();
  final _company = TextEditingController();
  List<LanAddress>? _lan;
  Timer? _tick;

  bool get _configured => _status?['configured'] == true;

  @override
  void initState() {
    super.initState();
    _load();
    // the queue moves while the screen is open: read it again without the manager pressing anything
    _tick = Timer.periodic(const Duration(seconds: 15), (_) { if (mounted && !_busy) _load(silent: true); });
  }

  @override
  void dispose() { _tick?.cancel(); _server.dispose(); _device.dispose(); _code.dispose(); _company.dispose(); super.dispose(); }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final r = await widget.api.get('/kayan/status');
      if (!mounted) return;
      final st = r is Map ? Map<String, dynamic>.from(r) : null;
      setState(() { _status = st; _loading = false; });
      if (st?['canSeeWarehouses'] == true) {
        final list = await fetchKayanWarehouses(widget.api);
        if (mounted) setState(() => _warehouses = list);
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (!silent) toast(context, e.message, error: true);
    }
  }

  /// One held sale, sent again on its own. The rest of the queue keeps waiting
  /// as it was, and the manager does not have to re-send 30 days of invoices to
  /// get one figure settled at the office into KAYAN.
  Future<void> _retryOne(int saleId) async {
    setState(() => _busy = true);
    try {
      await widget.api.post('/kayan/retry/$saleId', {});
      await _load(silent: true);
      await _syncNow();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// One held return, sent again on its own, the way one sale is.
  Future<void> _retryReturn(int returnId) async {
    setState(() => _busy = true);
    try {
      await widget.api.post('/kayan/retry-return/$returnId', {});
      await _load(silent: true);
      await _syncNow();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    setState(() { _scanning = true; _serverMsg = 'بدوّر على المروه في الشبكة...'; });
    final mine = _lan ?? await localLanAddresses();
    if (mounted) setState(() => _lan = mine);
    final found = mine.isEmpty ? null : await findServerOnLan(mine);
    if (!mounted) return;
    setState(() {
      _scanning = false;
      if (found != null) { _server.text = found; _serverMsg = 'لقيت المروه على $found. راجع العنوان وكمّل الاقتران.'; }
      else { _serverMsg = mine.isEmpty ? 'الجهاز مش متصل بشبكة. وصّل الكابل أو الواي فاي وجرّب تاني.' : 'ما لقيتش المروه. اكتب عنوانه بإيدك، أو اتأكد إن جهاز المروه شغال على نفس الشبكة.'; }
    });
  }

  Future<void> _pair() async {
    final server = _server.text.trim();
    if (server.isEmpty) { toast(context, 'اكتب عنوان المروه. مثال: 192.168.1.20:3000', error: true); return; }
    if (_device.text.trim().isEmpty || _code.text.trim().isEmpty) { toast(context, 'كود الجهاز وكود الاقتران مطلوبين. هما الاتنين في شاشة أجهزة نقاط البيع في المروه.', error: true); return; }
    setState(() => _busy = true);
    try {
      final r = await widget.api.post('/kayan/pair', {'server': server, 'deviceCode': _device.text.trim(), 'pairingCode': _code.text.trim(), 'companyCode': _company.text.trim()});
      if (!mounted) return;
      setState(() { _status = r is Map ? Map<String, dynamic>.from(r) : _status; _busy = false; _code.clear(); });
      toast(context, 'تم الاقتران. الجهاز متصل بالمروه.');
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, pairErrorText(e), error: true);
    }
  }

  /// Saves the company code the office asked for and tries the connection at once, so the manager sees whether it worked.
  Future<void> _saveCompany() async {
    final code = _company.text.trim();
    if (code.isEmpty) { toast(context, 'اكتب كود الشركة. هاته من إعدادات الشركات في المروه.', error: true); return; }
    setState(() => _busy = true);
    try {
      final r = await widget.api.post('/kayan/company-code', {'code': code});
      if (!mounted) return;
      setState(() { _status = r is Map ? Map<String, dynamic>.from(r) : _status; _busy = false; });
      toast(context, _status?['needsCompanyCode'] == true
          ? 'الكود اتحفظ بس المروه لسه رافضه. راجع الكود من إعدادات الشركات.'
          : 'الكود اتحفظ، والاتصال اتجرب.', error: _status?['needsCompanyCode'] == true);
      await _load(silent: true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, e.message, error: true);
    }
  }

  Future<void> _syncNow() async {
    setState(() => _busy = true);
    try {
      await widget.api.post('/kayan/sync');
      await _load(silent: true);
      if (mounted) toast(context, _status?['connected'] == true ? 'اتعملت المحاولة. شوف قايمة الانتظار تحت.' : 'لسه مفيش اتصال بالمروه. الفواتير محفوظة وهنعيد المحاولة لوحدنا.');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unpair() async {
    final waiting = (_status?['pending'] as num?)?.toInt() ?? 0;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('إلغاء الاقتران؟'),
      content: Text(waiting > 0
        ? 'الجهاز هيرجع يشتغل لوحده، والفاتورة اللي مش اترحّلت (${queuePhrase(waiting)}) هتفضل على الجهاز. الأصناف والعملاء والورديات والفاتورة كلها بتفضل زي ما هي.'
        : 'الجهاز هيرجع يشتغل لوحده. الأصناف والعملاء والورديات والفاتورة كلها بتفضل زي ما هي.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لا')),
        FilledButton(key: const Key('kayanUnpairOk'), onPressed: () => Navigator.pop(ctx, true), child: const Text('أيوه، افصل'))]));
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final r = await widget.api.delete('/kayan/pair');
      if (!mounted) return;
      setState(() { _status = r is Map ? Map<String, dynamic>.from(r) : null; _busy = false; });
      toast(context, 'الجهاز اتفصل. شغال لوحده زي الأول.');
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, e.message, error: true);
    }
  }

  /// A complete reconcile, by hand: read the whole office again and send everything that can still go, now. The
  /// till does this by itself after a run of failures or a long absence; the button is there for a manager who
  /// would rather not wait for it.
  Future<void> _fullSync() async {
    setState(() => _busy = true);
    try {
      await widget.api.post('/kayan/full-sync', {});
      if (!mounted) return;
      await _load(silent: true);
      if (mounted) toast(context, 'مزامنة كاملة: المكتب اتقرأ من الأول، وكل اللي كان مستني اتبعت.');
    } on ApiError catch (e) {
      if (!mounted) return;
      toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The office restored an older backup: show what would go, then send it from the till's own record.
  Future<void> _resend() async {
    final p = await guard(context, () => widget.api.get('/kayan/resend/preview'));
    if (p is! Map || !mounted) return;
    final n = (p['count'] as num?)?.toInt() ?? 0;
    if (n == 0) { toast(context, 'مفيش فواتير في الفترة دي تتبعت تاني.'); return; }
    final total = ((p['totalPiasters'] as num?)?.toInt() ?? 0) / 100;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('إعادة إرسال الفواتير لالمروه'),
      content: Text('${queuePhrase(n)} هتتبعت تاني من سجل الجهاز، بإجمالي ${total.toStringAsFixed(2)} جنيه.\n'
        'المروه بيمسك الفاتورة اللي عنده زي ما هي (نفس رقم الفاتورة = نفس الفاتورة)، وبيسجل اللي النسخة القديمة ضيّعتها. متبقاش فاتورة متكررة.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('kayanResendOk'), onPressed: () => Navigator.pop(ctx, true), child: const Text('أيوه، ابعتها'))]));
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final r = await widget.api.post('/kayan/resend', {'days': 30});
      if (!mounted) return;
      setState(() { _status = r is Map ? Map<String, dynamic>.from(r) : _status; _busy = false; });
      toast(context, 'اتبعتت. راجع قايمة الانتظار تحت.');
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('المروه'), actions: [
        IconButton(key: const Key('kayanRefresh'), tooltip: 'تحديث', icon: const Icon(Icons.refresh), onPressed: () => _load()),
      ]),
      body: _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(padding: const EdgeInsets.all(16), children: [
            if (!_configured) ..._pairing(th) else ..._connected(th),
          ]),
    );
  }

  List<Widget> _pairing(ThemeData th) => [
    SettingsCard(Icons.link, 'اقتران الجهاز بالمروه', [
      Text('الجهاز مش مقترن بالمروه. كود الاقتران بيتجاب من شاشة أجهزة نقاط البيع في المروه، وبيتستخدم مرة واحدة وله صلاحية.', style: th.textTheme.bodySmall),
      LabeledField('عنوان المروه', TextField(key: const Key('kayanServer'), controller: _server, textDirection: TextDirection.ltr, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: '192.168.1.20:3000'))),
      if (kayanNoHttps(_server.text)) Padding(padding: const EdgeInsets.only(top: 6), child: Text('العنوان ده من غير https، يعني كلمة سر الجهاز والفواتير بتمشي على الشبكة من غير تشفير. لو المروه بيدعم https اكتب https:// قبل العنوان.', key: const Key('kayanNoHttps'), style: th.textTheme.bodySmall?.copyWith(color: Colors.orange.shade900))),
      Row(children: [
        OutlinedButton.icon(key: const Key('kayanScan'), onPressed: _scanning ? null : _scan, icon: _scanning ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.wifi_tethering), label: const Text('دوّر عليه في الشبكة')),
      ]),
      if (_serverMsg != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_serverMsg!, key: const Key('kayanScanMsg'), style: th.textTheme.bodySmall)),
      LabeledField('كود الجهاز', TextField(key: const Key('kayanDeviceCode'), controller: _device, textDirection: TextDirection.ltr, decoration: const InputDecoration(hintText: 'POS-01'))),
      LabeledField('كود الاقتران', TextField(key: const Key('kayanPairingCode'), controller: _code, textDirection: TextDirection.ltr, decoration: const InputDecoration(hintText: 'ABC12345'))),
      LabeledField('كود الشركة (اختياري)', TextField(key: const Key('kayanCompanyCode'), controller: _company, textDirection: TextDirection.ltr, decoration: const InputDecoration(hintText: 'SHOP'))),
      Padding(padding: const EdgeInsets.only(top: 4), child: Text('محتاجه بس لو المروه فيه أكتر من شركة. هاته من إعدادات الشركات في المروه، وبيتحفظ مع الاتصال فمش هتكتبه تاني.', key: const Key('kayanCompanyHint'), style: th.textTheme.bodySmall)),
      const SizedBox(height: 12),
      Align(alignment: AlignmentDirectional.centerStart, child: FilledButton.icon(key: const Key('kayanPair'), onPressed: _busy ? null : _pair, icon: const Icon(Icons.link), label: const Text('بدء الاقتران'))),
    ]),
  ];

  List<Widget> _connected(ThemeData th) {
    final connected = _status?['connected'] == true;
    final pending = (_status?['pending'] as num?)?.toInt() ?? 0;
    final failed = (_status?['failed'] as num?)?.toInt() ?? 0;
    final decisions = (_status?['decisions'] as num?)?.toInt() ?? 0;
    final lastSync = DateTime.tryParse('${_status?['lastSync']}')?.toLocal();
    final queue = (_status?['queue'] as List?) ?? const [];
    final returns = (_status?['returns'] as List?) ?? const [];
    final overwrites = ((_status?['overwrites'] as List?) ?? const []).map((e) => '$e').toList();
    final ops = kayanOps(_status?['log']);
    final lastError = (_status?['lastError'] as String?) ?? '';
    final lastTryAt = DateTime.tryParse('${_status?['lastTryAt']}')?.toLocal();

    final needsCompany = _status?['needsCompanyCode'] == true;

    return [
      if (needsCompany) ...[
        SettingsCard(Icons.badge_outlined, 'كود الشركة مطلوب', [
          Text('المروه فيه أكتر من شركة، فمحتاج كود الشركة مرة واحدة عشان يعرف الجهاز بيبيع لشركة إيه. الكود موجود في إعدادات الشركات في المروه.', key: const Key('kayanCompanyAsk')),
          LabeledField('كود الشركة', TextField(key: const Key('kayanCompanyInput'), controller: _company, textDirection: TextDirection.ltr, decoration: InputDecoration(hintText: 'SHOP'))),
          const SizedBox(height: 8),
          Align(alignment: AlignmentDirectional.centerStart, child: FilledButton.icon(key: const Key('kayanCompanySave'), onPressed: _busy ? null : _saveCompany, icon: const Icon(Icons.check), label: const Text('حفظ وجرّب'))),
        ]),
        const SizedBox(height: 12),
      ],
      SettingsCard(connected ? Icons.cloud_done : Icons.cloud_off, connected ? 'متصل بالمروه' : 'مفيش اتصال بالمروه', [
        Text(connected ? 'متصل بالمروه. الفواتير بتترحّل أول بأول.' : 'مفيش اتصال بالمروه. البيع شغال على الجهاز، والفواتير بتتحفظ وهتترحّل لما الاتصال يرجع.', key: const Key('kayanConnText')),
        const SizedBox(height: 6),
        Text('آخر ترحيل: ${clockText(lastSync)}', style: th.textTheme.bodySmall, key: const Key('kayanLastSync')),
        Text('الجهاز: ${_status?['device'] ?? ''}   ·   المروه: ${_status?['server'] ?? ''}', style: th.textTheme.bodySmall, textDirection: TextDirection.ltr),
        if (lastError.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('آخر محاولة إرسال (${clockText(lastTryAt)}) فشلت: $lastError', key: const Key('kayanLastError'), style: th.textTheme.bodySmall?.copyWith(color: th.colorScheme.error))),
      ]),
      const SizedBox(height: 12),
      // Read only, and only when the office says this device's user may see the company's warehouses: the till sells
      // from its own warehouse, so nothing here picks a warehouse, transfers between them or sells on one.
      if (_status?['canSeeWarehouses'] == true) ...[
        SettingsCard(Icons.warehouse_outlined, 'مخازن الشركة', [
          Text('للعرض بس. البيع من مخزن الجهاز، والتحويل والتعديل بيتعملوا في المروه.', style: th.textTheme.bodySmall),
          if (_warehouses.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('لسه مفيش مخازن جاية من المروه.', key: Key('kayanWarehousesEmpty')))
          else
            for (final w in _warehouses)
              ListTile(
                dense: true, key: Key('kayanWh-${w.id}'),
                leading: Icon(w.isShop ? Icons.storefront : Icons.warehouse_outlined, size: 20),
                title: Text(w.name),
                subtitle: w.code == null || w.code!.isEmpty ? null : Text(w.code!, textDirection: TextDirection.ltr),
                trailing: w.isShop ? const Text('مخزن المحل') : null,
              ),
        ]),
        const SizedBox(height: 12),
      ],
      SettingsCard(Icons.notifications_active_outlined, 'مركز التنبيهات', [
        Text('تنبيهات المروه اللي بتخص الجهاز ده: فرق مخزون، أسعار اتغيرت، أو حاجة محتاجة قرار.', style: th.textTheme.bodySmall),
        const SizedBox(height: 8),
        Row(children: [
          OutlinedButton.icon(key: const Key('kayanAlerts'), onPressed: () => showKayanAlerts(context, widget.api), icon: const Icon(Icons.notifications_active_outlined), label: const Text('مركز التنبيهات')),
        ]),
      ]),
      const SizedBox(height: 12),
      SettingsCard(Icons.outbox, 'الفواتير والترحيل', [
        Text(pending + failed + decisions == 0 ? 'مفيش فواتير في الانتظار.' : queuePhrase(pending + failed + decisions), key: const Key('kayanQueueCount'), style: th.textTheme.titleSmall),
        if (failed > 0) Padding(padding: const EdgeInsets.only(top: 4), child: Text(decisionPhrase(failed), style: th.textTheme.bodySmall)),
        if (decisions > 0) Padding(padding: const EdgeInsets.only(top: 4), child: Text(decisionPhrase(decisions), style: th.textTheme.bodySmall?.copyWith(color: th.colorScheme.error))),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(key: const Key('kayanSyncNow'), onPressed: _busy ? null : _syncNow, icon: const Icon(Icons.send), label: const Text('إرسال الآن')),
          OutlinedButton.icon(key: const Key('kayanRetry'), onPressed: _busy ? null : _syncNow, icon: const Icon(Icons.refresh), label: const Text('إعادة المحاولة')),
          OutlinedButton.icon(key: const Key('kayanFullSync'), onPressed: _busy ? null : _fullSync, icon: const Icon(Icons.sync), label: const Text('مزامنة كاملة')),
        ]),
        const SizedBox(height: 8),
        for (final row in queue.take(50)) _queueRow(
          th,
          key: 'kayanRow-${row['saleId']}',
          status: '${row['status']}',
          title: 'فاتورة رقم ${receiptOf(row['number'])}  ·  ${queueStatusLabel('${row['status']}')}',
          reason: reasonText(row['reason'] as String?, row['message'] as String?),
          when: DateTime.tryParse('${row['at']}')?.toLocal(),
          tries: (row['tries'] as num?)?.toInt() ?? 0,
          lastTryAt: DateTime.tryParse('${row['lastTryAt']}')?.toLocal(),
          number: row['invoiceNumber'] as String?,
          retryKey: 'kayanRetryOne-${row['saleId']}',
          onRetry: () => _retryOne(row['saleId'] as int),
        ),
        for (final row in returns.take(50)) _queueRow(
          th,
          key: 'kayanReturnRow-${row['returnId']}',
          status: '${row['status']}',
          title: 'مرتجع رقم ${receiptOf(row['number'])}  ·  ${queueStatusLabel('${row['status']}')}',
          reason: reasonText(row['reason'] as String?, row['message'] as String?),
          when: DateTime.tryParse('${row['at']}')?.toLocal(),
          tries: (row['tries'] as num?)?.toInt() ?? 0,
          lastTryAt: DateTime.tryParse('${row['lastTryAt']}')?.toLocal(),
          number: row['returnNumber'] as String?,
          retryKey: 'kayanRetryReturn-${row['returnId']}',
          onRetry: () => _retryReturn(row['returnId'] as int),
        ),
      ]),
      const SizedBox(height: 12),
      SettingsCard(Icons.receipt_long_outlined, 'سجل العمليات', [
        Text('كل عملية اتبعتت للمروه ونتيجتها: اتبعتت، نجحت، ولا فشلت — وسبب المروه جنبها. الأحدث فوق.', style: th.textTheme.bodySmall),
        if (ops.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('لسه مفيش عمليات متسجلة.', key: Key('kayanLogEmpty')))
        else
          for (final op in ops.take(30))
            ListTile(
              key: Key('kayanLog-${op.kind}-${op.ref ?? ''}-${op.at?.millisecondsSinceEpoch ?? 0}'),
              dense: true, contentPadding: EdgeInsets.zero,
              leading: Icon(op.status == 'ok' ? Icons.check_circle_outline : op.status == 'sent' ? Icons.schedule : Icons.error_outline,
                  size: 20, color: op.status == 'failed' ? th.colorScheme.error : null),
              title: Text('${opKindText(op.kind)}${op.ref == null ? '' : ' رقم ${receiptOf(op.ref)}'} · ${opStatusText(op.status)}'),
              subtitle: Text([
                dateTimeText(op.at),
                if (op.reason != null || (op.message ?? '').isNotEmpty) reasonText(op.reason, op.message),
              ].where((e) => e.isNotEmpty).join(' · '), style: th.textTheme.bodySmall),
            ),
      ]),
      if (overwrites.isNotEmpty) ...[
        const SizedBox(height: 12),
        SettingsCard(Icons.published_with_changes, 'المروه غيّر حاجة على الجهاز', [
          Text('المروه هو الأساس في الأصناف والأسعار والعملاء. اللي اتغيّر مكتوب هنا عشان يبان.', style: th.textTheme.bodySmall),
          for (final n in overwrites.take(20)) Padding(padding: const EdgeInsets.only(top: 6), child: Text('• $n', key: const Key('kayanOverwrite'), style: th.textTheme.bodySmall)),
        ]),
      ],
      const SizedBox(height: 12),
      SettingsCard(Icons.restore, 'المكتب رجع لنسخة قديمة', [
        Text('لو المكتب استرجع نسخة احتياطية قديمة، الفواتير اللي بعدها مش موجودة عنده. الإرسال من سجل الجهاز بيرجّعها، والمروه بيمسك اللي عنده بالفعل.', style: th.textTheme.bodySmall),
        const SizedBox(height: 8),
        OutlinedButton.icon(key: const Key('kayanResend'), onPressed: _busy ? null : _resend, icon: const Icon(Icons.restore_page), label: const Text('إعادة إرسال فواتير آخر 30 يوم')),
      ]),
      const SizedBox(height: 12),
      SettingsCard(Icons.link_off, 'فصل الجهاز', [
        Text('الفصل بيرجّع الجهاز يشتغل لوحده. الأصناف والعملاء والورديات والفاتورة بتفضل على الجهاز.', style: th.textTheme.bodySmall),
        const SizedBox(height: 8),
        OutlinedButton.icon(key: const Key('kayanUnpair'), onPressed: _busy ? null : _unpair, icon: const Icon(Icons.link_off), label: const Text('إلغاء الاقتران')),
      ]),
    ];
  }

  /// One row of the queue, for a sale and for a return alike: the same icon,
  /// the same status words, the same attempts line when it needs a person, and
  /// the same «إعادة الترحيل».
  Widget _queueRow(
    ThemeData th, {
    required String key,
    required String status,
    required String title,
    required String reason,
    required DateTime? when,
    required int tries,
    required DateTime? lastTryAt,
    required String? number,
    required String retryKey,
    required VoidCallback onRetry,
  }) {
    return ListTile(
      key: ValueKey(key),
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(switch (status) { 'SYNCED' => Icons.check_circle, 'DECISION' => Icons.help, 'REFUSED' => Icons.cancel, 'HELD' => Icons.pause_circle, _ => Icons.schedule }, size: 20),
      title: Text(title),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (when != null) Text(dateTimeText(when), key: ValueKey('kayanWhen-$key'), style: th.textTheme.bodySmall),
        Text(reason),
        if (queueRowFailed(status) && tries > 0)
          Text(attemptsLine(tries, lastTryAt), key: ValueKey('kayanTries-$key'), style: th.textTheme.bodySmall?.copyWith(color: th.colorScheme.outline)),
      ]),
      trailing: number != null
          ? Text(number, textDirection: TextDirection.ltr, style: th.textTheme.bodySmall)
          : (queueRowRetryable(status)
              ? IconButton(
                  key: ValueKey(retryKey),
                  tooltip: 'إعادة الترحيل',
                  onPressed: _busy ? null : onRetry,
                  icon: const Icon(Icons.send, size: 18),
                )
              : null),
    );
  }
}

/// The typed office address has no https://, so the device password and every sale would travel in clear text.
bool kayanNoHttps(String typed) {
  final t = typed.trim().toLowerCase();
  return t.isNotEmpty && !t.startsWith('https://');
}

/// A receipt as the customer sees it: eight digits, and a dash when the row has no receipt of its own.
String receiptOf(Object? number) {
  if (number == null) return '—';
  final n = number is num ? number.toInt() : int.tryParse('$number');
  return n == null ? '$number' : fmtInvNo(n);
}

/// The short state beside the till's header: one chip, nothing to press. Hidden until the manager pairs the till.
class KayanStatusChip extends StatelessWidget {
  const KayanStatusChip({super.key, required this.state, this.onTap});
  final KayanState state;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    if (!state.configured) return const SizedBox.shrink();
    final th = Theme.of(context);
    final ok = state.connected;
    // the chip carries the mockups' words: «متصل», «غير متصل», «محتاج قرار»
    final text = !ok ? 'غير متصل' : state.decisions > 0 ? 'محتاج قرار' : state.waiting > 0 ? queuePhrase(state.waiting) : 'متصل';
    return Tooltip(
      message: state.shortLine,
      child: InkWell(
        key: const Key('kayanChip'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), color: ok ? Colors.green.withValues(alpha: 0.15) : Colors.orange.withValues(alpha: 0.20), border: Border.all(color: ok ? Colors.green : Colors.orange)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(!ok ? Icons.cloud_off : state.decisions > 0 ? Icons.error_outline : Icons.cloud_done, size: 16, color: ok && state.decisions == 0 ? Colors.green.shade800 : Colors.orange.shade900),
            const SizedBox(width: 6),
            Text(text, style: th.textTheme.bodySmall?.copyWith(color: ok ? Colors.green.shade900 : Colors.orange.shade900, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}
