import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../api.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

/// إعدادات الطباعة على الجهاز ده: طابعة الفواتير وطابعة ملصقات الباركود، وورق الإيصال ومقاس الملصق.
/// الشاشة بتسأل ويندوز عن الطابعات بنفسها أول ما تتفتح، عشان صاحب المحل يختار من قايمة جاهزة.
class PrintingScreen extends StatefulWidget {
  const PrintingScreen({super.key, required this.api});
  final Api api;
  @override
  State<PrintingScreen> createState() => _PrintingScreenState();
}

class _PrintingScreenState extends State<PrintingScreen> {
  PrintPrefs pp = PrintPrefs();
  List<Printer> printers = [];
  bool loadingPrinters = true;
  /// ويندوز مردش في الوقت: مش معناها مفيش طابعات، معناها جرّب «تحديث» تاني.
  bool printersTimedOut = false;
  String shopName = '', address = '', phone = '';
  String? logo;
  /// طول الباركود اللي البرنامج بيطبعه للصنف اللي ملوش باركود. محفوظ على السيرفر عشان كل الأجهزة تتفق.
  String labelCodeLen = '6';

  @override
  void initState() { super.initState(); _loadPrefs(); _refreshPrinters(); _loadShop(); }

  Future<void> _loadPrefs() async { final p = await PrintPrefs.load(); if (mounted) setState(() => pp = p); }

  Future<void> _loadShop() async {
    try {
      final s = await widget.api.get('/settings');
      final lg = await widget.api.get('/settings/logo');
      if (!mounted) return;
      final sm = s as Map, lm = lg as Map;
      setState(() { shopName = '${sm['shopName'] ?? ''}'; address = '${sm['shopAddress'] ?? ''}'; phone = '${sm['shopPhone'] ?? ''}'; logo = lm['data'] as String?;
        final lc = '${sm['labelCodeLen'] ?? '6'}'; labelCodeLen = ['6', '8', '13'].contains(lc) ? lc : '6'; });
    } catch (_) { /* الإيصال التجريبي يمشي باسم فاضي لو السيرفر مش راضي */ }
  }

  /// سؤال ويندوز عن الطابعات ممكن ياخد ثواني لو فيه طابعة شبكة مقفولة، عشان كده الشاشة بتفضل
  /// بتقول «بندوّر...» لحد ما ترد، ومفيش حاجة تانية بتستنى.
  Future<void> _refreshPrinters() async {
    setState(() { loadingPrinters = true; printersTimedOut = false; });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    List<Printer> pl = [];
    var timedOut = false;
    try { pl = await Printing.listPrinters().timeout(const Duration(seconds: 15)); }
    catch (e) { timedOut = e is TimeoutException; pl = []; }
    if (mounted) setState(() { printers = pl; loadingPrinters = false; printersTimedOut = timedOut; });
  }

  Future<void> _testPrint() async {
    final now = DateTime.now();
    final r = ReceiptData(shopName: shopName, footer: '', address: address, phone: phone, logo: decodeLogo(logo), cashier: widget.api.name, paperMm: pp.paperMm, paperKind: pp.paperKind,
      number: 0, at: now, lines: [ReceiptLine('صنف تجريبي', '2', 1000, 2000)], subtotal: 2000, discount: 0, total: 2000, cash: 2000, card: 0, change: 0);
    try { await printReceipt(r, prefs: pp, silent: true); }
    catch (_) { if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متصلة ومتعرفة على الجهاز وإنها الطابعة المختارة.', error: true); }
  }

  Future<void> _testLabel() async {
    try { await printLabels([LabelItem('صنف تجريبي', '1234567890', 1000, 1)], prefs: pp); }
    catch (_) { if (mounted) toast(context, 'تعذرت طباعة الملصق. تأكد إن طابعة الملصقات متصلة ومختارة صح.', error: true); }
  }

  Future<void> _previewReceipt() async {
    final r = ReceiptData(shopName: shopName, footer: '', address: address, phone: phone, logo: decodeLogo(logo), cashier: widget.api.name, paperMm: pp.paperMm, paperKind: pp.paperKind,
      number: 1, at: DateTime.now(), lines: [ReceiptLine('صنف تجريبي', '1', 1000, 1000, code: '123456')], subtotal: 1000, discount: 0, total: 1000, cash: 1000, card: 0, change: 0);
    await showPdfPreview(context, 'preview', () => buildReceiptPdf(r));
  }

  Future<void> _previewLabel() async {
    await showPdfPreview(context, 'label-preview', () => buildLabelsPdf([LabelItem('صنف تجريبي', '1234567890', 1000, 1)], wmm: pp.labelWmm.toDouble(), hmm: pp.labelHmm.toDouble()));
  }

  /// طابعة واحدة مختارة، أو «اسأل كل مرة». الطابعة المحفوظة من قبل بتفضل ظاهرة حتى لو مش متصلة دلوقتي.
  Widget _picker({required Key key, required String? url, required String? name, required ValueChanged<String?> onPick}) =>
      DropdownButtonFormField<String?>(
        key: key,
        isExpanded: true,
        initialValue: url,
        decoration: const InputDecoration(),
        items: [
          const DropdownMenuItem(value: null, child: Text('اسأل كل مرة (نافذة الطباعة)')),
          if (url != null && !printers.any((p) => p.url == url)) DropdownMenuItem(value: url, child: Text(name ?? url)),
          for (final p in printers) DropdownMenuItem(value: p.url, child: Text(p.name)),
        ],
        onChanged: onPick,
      );

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('الطباعة', style: th.textTheme.titleLarge),
      const Text('الطابعات اللي على الجهاز ده. اختار طابعة الفواتير وطابعة ملصقات الباركود، وكل واحدة ليها زر تجربة.', style: TextStyle(fontSize: 12)),
      const SizedBox(height: 8),
      Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.receipt_long_outlined), const SizedBox(width: 8),
          const Expanded(child: Text('طابعة الفواتير', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
          TextButton.icon(key: const Key('refreshPrinters'), onPressed: loadingPrinters ? null : _refreshPrinters,
            icon: loadingPrinters ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh, size: 18),
            label: Text(loadingPrinters ? 'بندوّر...' : 'تحديث')),
        ]),
        _picker(key: const Key('printerPick'), url: pp.printerUrl, name: pp.printerName, onPick: (v) async {
          setState(() { pp.printerUrl = v; pp.printerName = printers.where((p) => p.url == v).firstOrNull?.name ?? pp.printerName; if (v == null) pp.printerName = null; });
          await pp.save();
        }),
        const Text('لو اخترت طابعة، الفاتورة بتطلع عليها على طول من غير نافذة طباعة. سيبها «اسأل كل مرة» لو بتحب تختار كل مرة.', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(key: const Key('testPrint'), onPressed: _testPrint, icon: const Icon(Icons.print), label: const Text('اطبع إيصال تجريبي')),
          TextButton.icon(key: const Key('testPreview'), onPressed: _previewReceipt, icon: const Icon(Icons.visibility_outlined), label: const Text('معاينة قبل الطباعة')),
        ]),
      ]))),
      const SizedBox(height: 8),
      Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.qr_code_2), const SizedBox(width: 8),
          const Expanded(child: Text('طابعة ملصقات الباركود', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
        ]),
        _picker(key: const Key('labelPrinterPick'), url: pp.labelPrinterUrl, name: pp.labelPrinterName, onPick: (v) async {
          setState(() { pp.labelPrinterUrl = v; pp.labelPrinterName = printers.where((p) => p.url == v).firstOrNull?.name ?? pp.labelPrinterName; if (v == null) pp.labelPrinterName = null; });
          await pp.save();
        }),
        const Text('الملصقات بتطلع على الطابعة دي على طول. لو نفس طابعة الإيصالات، اختار نفس الطابعة أو سيبها «اسأل كل مرة».', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(key: const Key('testLabelPrint'), onPressed: _testLabel, icon: const Icon(Icons.print), label: const Text('اطبع ملصق تجريبي')),
          TextButton.icon(key: const Key('labelPreview'), onPressed: _previewLabel, icon: const Icon(Icons.visibility_outlined), label: const Text('معاينة الملصق')),
        ]),
      ]))),
      const SizedBox(height: 8),
      Text(
        loadingPrinters ? 'بندوّر على الطابعات اللي على الجهاز...'
          : printersTimedOut ? 'ويندوز ماردش على قايمة الطابعات في الوقت ده. اضغط «تحديث» تاني، أو اطبع مرة من نافذة الطباعة.'
          : printers.isEmpty ? 'مفيش طابعات ظاهرة على الجهاز. وصّل الطابعة وشغّلها، وبعدين اضغط «تحديث». لو لسه مش ظاهرة، عرّفها من إعدادات ويندوز الأول.'
          : 'لقينا ${printers.length} طابعة على الجهاز.',
        key: const Key('printersStatus'),
        style: TextStyle(fontSize: 12, color: (!loadingPrinters && printers.isEmpty && !printersTimedOut) ? Colors.red : null),
      ),
      const Divider(height: 32),
      Text('ورق الإيصال', style: th.textTheme.titleMedium),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<String>(key: const Key('paper'), segments: const [ButtonSegment(value: 'ROLL80', label: Text('رول 80')), ButtonSegment(value: 'ROLL58', label: Text('رول 58')), ButtonSegment(value: 'A5', label: Text('A5')), ButtonSegment(value: 'A4', label: Text('A4'))],
          selected: {pp.paperKind == 'ROLL' ? (pp.paperMm == 58 ? 'ROLL58' : 'ROLL80') : pp.paperKind},
          onSelectionChanged: (v) async { setState(() { final k = v.first; if (k.startsWith('ROLL')) { pp.paperKind = 'ROLL'; pp.paperMm = k == 'ROLL58' ? 58 : 80; } else { pp.paperKind = k; } }); await pp.save(); }),
        const Text('عدد نسخ الفاتورة:'),
        IconButton(icon: const Icon(Icons.remove), onPressed: pp.copies > 1 ? () async { setState(() => pp.copies--); await pp.save(); } : null),
        Text('${pp.copies}'),
        IconButton(icon: const Icon(Icons.add), onPressed: pp.copies < 5 ? () async { setState(() => pp.copies++); await pp.save(); } : null),
      ]),
      SwitchListTile(key: const Key('autoPrint'), contentPadding: EdgeInsets.zero,
        title: const Text('اطبع الإيصال تلقائي بعد كل بيع'),
        subtitle: Text(kIsWeb
            ? 'في المتصفح مفيش طباعة تلقائية: المتصفح بيطبع من ضغطة بس. بعد كل بيع اضغط «طباعة الإيصال» في شاشة الفاتورة، والاختيار ده بيشتغل على نسخة الويندوز.'
            : 'لما تدوس «دفع» الفاتورة تتطبع لوحدها. أطفيه لو مش عايز طباعة تلقائي.'),
        value: pp.autoPrint, onChanged: (v) async { setState(() => pp.autoPrint = v); await pp.save(); }),
      const Divider(height: 32),
      Text('مقاس ملصق الباركود', style: th.textTheme.titleMedium),
      const Text('الملصق بيترسم على المقاس ده بالظبط: الاسم فوق، الباركود في النص، السعر تحت.', style: TextStyle(fontSize: 12)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        for (final sz in const [(50, 30), (40, 25), (60, 40), (100, 50)]) ActionChip(key: Key('labelSize-${sz.$1}x${sz.$2}'), label: Text('${sz.$1}×${sz.$2}'),
          onPressed: () async { setState(() { pp.labelWmm = sz.$1; pp.labelHmm = sz.$2; }); await pp.save(); }),
      ]),
      Row(children: [
        SizedBox(width: 90, child: TextField(key: const Key('labelW'), keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'العرض'),
          controller: TextEditingController(text: '${pp.labelWmm}'),
          onSubmitted: (v) async { final n = int.tryParse(v); if (n != null && n >= 20 && n <= 210) { setState(() => pp.labelWmm = n); await pp.save(); } })),
        const SizedBox(width: 8),
        SizedBox(width: 90, child: TextField(key: const Key('labelH'), keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الارتفاع'),
          controller: TextEditingController(text: '${pp.labelHmm}'),
          onSubmitted: (v) async { final n = int.tryParse(v); if (n != null && n >= 15 && n <= 297) { setState(() => pp.labelHmm = n); await pp.save(); } })),
      ]),
      const SizedBox(height: 16),
      Text('طول باركود الملصق', style: th.textTheme.titleMedium),
      const Text('الباركود اللي البرنامج بيطبعه للصنف اللي ملوش باركود. 6 أرقام أقصر وأسرع في القراءة، والملصقات القديمة بتفضل شغالة زي ما هي.', style: TextStyle(fontSize: 12)),
      const SizedBox(height: 8),
      SegmentedButton<String>(key: const Key('labelCodeLen'),
        segments: const [ButtonSegment(value: '6', label: Text('6 أرقام')), ButtonSegment(value: '8', label: Text('8 أرقام')), ButtonSegment(value: '13', label: Text('13 رقم'))],
        selected: {labelCodeLen},
        onSelectionChanged: (s) async {
          final v = s.first;
          final r = await guard(context, () => widget.api.put('/settings', {'labelCodeLen': v}));
          if (r == null || !mounted) return;
          setState(() => labelCodeLen = v);
          toast(context, 'اتحفظ طول باركود الملصق: $v أرقام.');
        }),
      const SizedBox(height: 8),
      Text('الطابعات بتتحفظ على الجهاز ده لوحده: كل كاشير على جهازه.', style: TextStyle(fontSize: 12, color: th.hintColor)),
    ]);
  }
}
