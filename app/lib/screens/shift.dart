import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

/// Cashier close is blind (only MATCH/SHORT/OVER); owner and manager also see the amounts.
String shiftResultText(Map<String, dynamic> r, int counted) {
  if (r['differencePiasters'] is int) {
    final d = r['differencePiasters'] as int;
    return 'المتوقع ${fmtMoney(r['expectedPiasters'])} - المعدود ${fmtMoney(counted)} - ${d == 0 ? 'مظبوط' : d > 0 ? 'زيادة ${fmtMoney(d)}' : 'عجز ${fmtMoney(-d)}'}';
  }
  return switch (r['result']) {
    'MATCH' => 'الدرج مظبوط. اتقفلت الوردية.',
    'SHORT' => 'في عجز في الدرج. اتقفلت الوردية واتسجل الفرق لصاحب المحل.',
    _ => 'في زيادة في الدرج. اتقفلت الوردية واتسجل الفرق لصاحب المحل.',
  };
}

class ShiftScreen extends StatefulWidget {
  const ShiftScreen({super.key, required this.api});
  final Api api;
  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  Map<String, dynamic>? shift;
  List<dynamic> others = [];
  bool loaded = false;
  String? result;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final s = await guard(context, () => widget.api.get('/shift'));
    List<dynamic> o = [];
    if (widget.api.can('shifts_all')) { o = ((await guard(context, () => widget.api.get('/shifts/open'))) as List?) ?? []; }
    if (mounted) setState(() { shift = s is Map<String, dynamic> ? s : null; others = o.where((x) => x['id'] != (s is Map ? s['id'] : null)).toList(); loaded = true; });
  }

  Future<void> _open() async {
    final s = await ask(context, 'فتح وردية', label: 'الفكة الموجودة في الدرج', initial: '0');
    final v = parseMoney(s ?? '');
    if (v == null) { if (s != null && mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط.', error: true); return; }
    await guard(context, () => widget.api.post('/shift/open', {'floatPiasters': v}));
    result = null;
    _load();
  }

  Future<void> _close() async {
    final s = await ask(context, 'قفل الوردية', label: 'الفلوس اللي عديتها في الدرج');
    final v = parseMoney(s ?? '');
    if (v == null) { if (s != null && mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط.', error: true); return; }
    final r = await guard(context, () => widget.api.post('/shift/close', {'countedPiasters': v}));
    if (r != null) {
      result = shiftResultText(r as Map<String, dynamic>, v);
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(shift == null ? 'مفيش وردية مفتوحة' : 'وردية مفتوحة من ${shift!['openedAt']}', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        if (shift == null) FilledButton(key: const Key('openShift'), onPressed: _open, child: const Text('فتح وردية')) else FilledButton(onPressed: _close, child: const Text('قفل الوردية')),
        if (result != null) Padding(padding: const EdgeInsets.all(16), child: Text(result!, key: const Key('shiftResult'))),
        for (final o in others)
          Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton(
            key: Key('closeOther-${o['id']}'),
            onPressed: () async {
              final t = await ask(context, 'قفل وردية ${o['user']?['fullName'] ?? ''}', label: 'الفلوس اللي عديتها في درجه');
              final v = parseMoney(t ?? '');
              if (v == null) { if (t != null && mounted) toast(context, 'المبلغ غير صحيح. اكتب أرقام فقط.', error: true); return; }
              final r = await guard(context, () => widget.api.post('/shifts/${o['id']}/close', {'countedPiasters': v}));
              if (r != null) result = shiftResultText(r as Map<String, dynamic>, v);
              _load();
            },
            child: Text('قفل وردية ${o['user']?['fullName'] ?? ''} (مفتوحة)'),
          )),
      ]),
    );
  }
}
