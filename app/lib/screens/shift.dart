import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import 'ui.dart';

class ShiftScreen extends StatefulWidget {
  const ShiftScreen({super.key, required this.api});
  final Api api;
  @override
  State<ShiftScreen> createState() => _ShiftScreenState();
}

class _ShiftScreenState extends State<ShiftScreen> {
  Map<String, dynamic>? shift;
  bool loaded = false;
  String? result;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final s = await guard(context, () => widget.api.get('/shift'));
    if (mounted) setState(() { shift = s is Map<String, dynamic> ? s : null; loaded = true; });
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
      final d = r['differencePiasters'] as int;
      result = 'المتوقع ${fmtMoney(r['expectedPiasters'])} - المعدود ${fmtMoney(v)} - ${d == 0 ? 'مظبوط' : d > 0 ? 'زيادة ${fmtMoney(d)}' : 'عجز ${fmtMoney(-d)}'}';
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
      ]),
    );
  }
}
