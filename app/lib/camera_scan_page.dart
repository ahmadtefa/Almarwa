import 'dart:async';

import 'package:flutter/material.dart';

import 'camera_scan_api.dart';
import 'camera_scan_engine.dart' show cameraBeep;
import 'cart.dart';


/// كود مش مسجل والكاشير عايز يسجّله: onCode بيرجّع الرسالة دي + الكود، فالكاميرا بتقفل وترجع للبيع
/// يفتح حوار «الباركود ده مش مسجل» بالكود جاهز — بدل ما الكاشير يطلع من الكاميرا ويكتبه بإيده.
const scanRegisterPrefix = '\u0001register:';

/// كاميرا الموبايل على كامل الشاشة وقت البيع.
///
/// على الصورة رقم واحد كبير: عدد الأصناف اللي في السلة. مفيش أسماء ولا إجمالي على الصورة.
/// مع كل قراءة ناجحة: ومضة قصيرة وصوت، عشان الكاشير يعرف إن الصنف اتسجل من غير ما يبص على الشاشة.
/// الكود اللي بيتقرا بيروح لمسار الكاشير نفسه (الصنف، ثم الوحدة، ثم ملصق الميزان)، ومفيش أي تفسير جديد هنا.
class CameraScanPage extends StatefulWidget {
  const CameraScanPage({super.key, required this.makeEngine, required this.onCode, required this.itemCount,
    required this.lines, required this.onQty, required this.onRemove, required this.money});
  final Future<CameraEngine?> Function() makeEngine;
  /// null = الصنف اتضاف. رسالة قصيرة = وقف (كود مش مسجل، أو تعارض باركود).
  final Future<String?> Function(String code) onCode;
  final int Function() itemCount;
  final List<CartLine> Function() lines;
  final void Function(CartLine line, int qty) onQty;
  final void Function(CartLine line) onRemove;
  final String Function(int piasters) money;
  @override
  State<CameraScanPage> createState() => _CameraScanPageState();
}

class _CameraScanPageState extends State<CameraScanPage> {
  CameraEngine? _engine;
  String? _problem;
  String? _stop;
  int _count = 0;
  bool _flash = false;
  /// القراءة لازم تتأكد من أكتر من إطار: نفس الكود مرتين ورا بعض، ومهلة قصيرة جداً بينهم.
  String? _pending;
  Timer? _pendingExpiry;
  // Rearm only after a label has gone unseen for longer than a full ZXing sweep.
  // Repeated detections of a label held in view cannot keep adding copies.
  final _recentlyAdded = <String, Timer>{};
  static const _rearmAfter = Duration(milliseconds: 2500);
  bool _hint = false;
  Timer? _flashOff, _stopOff, _hintTimer;
  bool _adding = false;

  static const _shadow = [Shadow(blurRadius: 10, color: Colors.black87), Shadow(blurRadius: 3, color: Colors.black)];

  @override
  void initState() {
    super.initState();
    _count = widget.itemCount();
    scanDiagnostics.value = null;
    _start();
  }

  Future<void> _start() async {
    final engine = await widget.makeEngine();
    if (!mounted) return;
    if (engine == null) { setState(() => _problem = 'قراءة الباركود بالكاميرا شغالة في نسخة الويب بس.'); return; }
    setState(() => _engine = engine);
    final problem = await engine.start(_frame);
    if (!mounted) return;
    if (problem != null) { setState(() => _problem = problem); return; }
    _armHint();
  }

  /// صورة مش واضحة: مفيش قراءة لثواني، فبنقول «قرّب أو ثبّت الكاميرا» بدل أي تخمين.
  void _armHint() {
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 2500), () { if (mounted) setState(() => _hint = true); });
  }

  /// إطار واحد من الكاميرا: بنستنى إطار تاني بنفس الكود قبل أي إضافة.
  void _frame(String raw) {
    final code = raw.trim();
    if (code.isEmpty) return;
    if (_recentlyAdded.containsKey(code)) {
      _pending = null;
      _pendingExpiry?.cancel();
      _remember(code);
      return;
    }
    if (code == _pending) {
      _pending = null;
      _pendingExpiry?.cancel();
      if (_adding) return;
      _remember(code);
      _adding = true;
      _confirm(code).whenComplete(() => _adding = false);
      return;
    }
    // A different result starts a new pair. One frame alone never adds a line.
    _pending = code;
    _pendingExpiry?.cancel();
    _pendingExpiry = Timer(cameraConfirmWithin, () { _pending = null; });
  }

  void _remember(String code) {
    _recentlyAdded[code]?.cancel();
    _recentlyAdded[code] = Timer(_rearmAfter, () => _recentlyAdded.remove(code));
  }

  Future<void> _confirm(String code) async {
    final stop = await widget.onCode(code);
    if (stop != null && stop.startsWith(scanRegisterPrefix)) {
      if (mounted) Navigator.of(context).pop(stop.substring(scanRegisterPrefix.length));
      return;
    }
    if (!mounted) return;
    if (stop != null) {
      // وقف واضح: رسالة قصيرة من غير ومضة نجاح
      _stopOff?.cancel();
      setState(() { _stop = stop; _flash = false; });
      _stopOff = Timer(const Duration(seconds: 3), () { if (mounted) setState(() => _stop = null); });
      return;
    }
    cameraBeep();
    _flashOff?.cancel();
    setState(() { _count = widget.itemCount(); _stop = null; _flash = true; _hint = false; });
    _armHint();
    _flashOff = Timer(const Duration(milliseconds: 220), () { if (mounted) setState(() => _flash = false); });
  }

  @override
  void dispose() { _flashOff?.cancel(); _stopOff?.cancel(); _hintTimer?.cancel(); _pendingExpiry?.cancel(); for (final timer in _recentlyAdded.values) { timer.cancel(); } _engine?.stop(); super.dispose(); }

  /// قائمة الأصناف كاملة: مراجعة وتعديل من غير ما يسيب الكاميرا.
  Future<void> _openCart() async {
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      final ls = widget.lines();
      return SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [const Expanded(child: Text('السلة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
          TextButton(key: const Key('cameraCartClose'), onPressed: () => Navigator.pop(ctx), child: const Text('رجوع للكاميرا'))]),
        if (ls.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('السلة فاضية. امسح باركود عشان تضيف صنف.'))
        else Flexible(child: ListView(shrinkWrap: true, children: [
          for (final l in ls) ListTile(key: Key('cameraCartLine-${l.itemId}-${l.unitId ?? 0}'), dense: true,
            title: Text(l.label, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text('${l.qty} × ${widget.money(l.pricePiasters)}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(key: Key('cameraQtyMinus-${l.itemId}-${l.unitId ?? 0}'), icon: const Icon(Icons.remove_circle_outline),
                onPressed: () { widget.onQty(l, l.qty - 1); setS(() {}); }),
              Text('${l.qty}'),
              IconButton(key: Key('cameraQtyPlus-${l.itemId}-${l.unitId ?? 0}'), icon: const Icon(Icons.add_circle_outline),
                onPressed: () { widget.onQty(l, l.qty + 1); setS(() {}); }),
              IconButton(key: Key('cameraRemove-${l.itemId}-${l.unitId ?? 0}'), icon: const Icon(Icons.delete_outline),
                onPressed: () { widget.onRemove(l); setS(() {}); }),
            ])),
        ])),
        if (ls.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('الإجمالي: ${widget.money(ls.fold(0, (a, l) => a + l.total))}',
            key: const Key('cameraCartTotal'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
      ])));
    }));
    if (mounted) setState(() => _count = widget.itemCount());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          if (_engine != null) _engine!.preview() else const ColoredBox(color: Colors.black),
          // ومضة قصيرة مع كل صنف اتسجل
          IgnorePointer(child: AnimatedOpacity(key: const Key('cameraFlash'), opacity: _flash ? 1 : 0, duration: const Duration(milliseconds: 120),
              child: const ColoredBox(color: Color(0x66FFFFFF)))),
          if (_problem != null)
            Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_problem!, key: const Key('cameraProblem'),
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18, shadows: _shadow)))),
          SafeArea(child: Stack(children: [
            // الرقم الوحيد على الصورة: عدد الأصناف في السلة، في الركن اليمين تحت وبحجم صغير
            Align(alignment: Alignment.bottomRight, child: Padding(padding: const EdgeInsets.fromLTRB(0, 0, 24, 22),
                child: Text('$_count', key: const Key('cameraCount'),
                    style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800, shadows: _shadow)))),
            if (_hint && _stop == null) Align(alignment: const Alignment(0, 0.55), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text('قرّب أو ثبّت الكاميرا', key: const Key('cameraHint'), textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold, shadows: _shadow)))),
            if (_stop != null) Align(alignment: const Alignment(0, 0.72), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(_stop!, key: const Key('cameraStop'), textAlign: TextAlign.center,
                    style: const TextStyle(color: Color(0xFFFFD54F), fontSize: 18, fontWeight: FontWeight.bold, shadows: _shadow)))),
            if (_engine != null && _problem == null)
              Align(alignment: AlignmentDirectional.bottomCenter, child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 78),
                  child: ValueListenableBuilder<ScanDiagnostics?>(
                    valueListenable: scanDiagnostics,
                    builder: (_, value, __) {
                      final d = value ?? const ScanDiagnostics();
                      return Tooltip(message: '${d.line}${d.focus.isEmpty ? '' : ' · فوكس: ${d.focus}'}',
                        child: DecoratedBox(decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(6)),
                          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            child: Text(d.summary, key: const Key('cameraDiagnostics'), textAlign: TextAlign.center,
                              maxLines: 3, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 11)))));
                    },
                  ))),
            Align(alignment: AlignmentDirectional.topStart, child: Padding(padding: const EdgeInsets.all(8),
                child: IconButton.filledTonal(key: const Key('cameraClose'), tooltip: 'إغلاق الكاميرا', iconSize: 30,
                    icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()))),
            Align(alignment: AlignmentDirectional.bottomCenter, child: Padding(padding: const EdgeInsets.only(bottom: 20),
                child: FilledButton.tonalIcon(key: const Key('cameraCart'), onPressed: _openCart,
                    icon: const Icon(Icons.shopping_cart_outlined, size: 20), label: const Text('السلة')))),
          ])),
        ]),
      );
}
