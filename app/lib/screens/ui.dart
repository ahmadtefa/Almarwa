import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';

void toast(BuildContext c, String m, {bool error = false}) {
  ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m), backgroundColor: error ? Colors.red.shade700 : null, duration: Duration(seconds: error ? 6 : 3)));
}

/// Runs an API call; shows the server's fix-it message on failure.
Future<T?> guard<T>(BuildContext c, Future<T> Function() f) async {
  try {
    return await f();
  } on ApiError catch (e) {
    if (c.mounted) toast(c, e.message, error: true);
    return null;
  }
}

Future<String?> ask(BuildContext c, String title, {String label = '', String? initial, bool number = false}) {
  final t = TextEditingController(text: initial);
  return showDialog<String>(
    context: c,
    builder: (_) => AlertDialog(scrollable: true, 
      title: Text(title),
      content: TextField(controller: t, autofocus: true, keyboardType: number ? TextInputType.number : null, decoration: InputDecoration(labelText: label), onSubmitted: (v) => Navigator.pop(c, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(c, t.text), child: const Text('تم')),
      ],
    ),
  );
}

/// Weight at the till: a kilograms box and a grams box. An empty box counts as 0. Returns grams (> 0), null when cancelled.
/// الوزن بالمبلغ: الزبون يقول «هات بـ٥٠ جنيه كمون» — تكتب المبلغ، والبرنامج يحسب الوزن من سعر الكيلو
/// (لأقرب ٥ جرام) وبيوريك الإجمالي اللي هيتكتب في الفاتورة قبل ما تأكد.
/// والكيلو والجرام زي الأول في نفس الحوار: اللي عنده وزن جاهز يكتبه، واللي عنده مبلغ يكتب المبلغ.
Future<({int grams, int amountPiasters})?> askWeightOrAmount(BuildContext c, String title, {required int pricePerKgPiasters}) {
  final kg = TextEditingController(), g = TextEditingController(), amount = TextEditingController();
  String? err;
  ({int grams, int amountPiasters})? fromAmount() {
    final a = parseMoney(amount.text.trim());
    if (a == null || a <= 0 || pricePerKgPiasters <= 0) return null;
    final raw = a * 1000 / pricePerKgPiasters;
    final grams = ((raw / 5).round() * 5).clamp(5, 1000000);
    return (grams: grams, amountPiasters: a);
  }
  return showDialog<({int grams, int amountPiasters})>(
    context: c,
    builder: (_) => StatefulBuilder(builder: (ctx, setD) {
      void ok() {
        if (amount.text.trim().isNotEmpty) {
          if (pricePerKgPiasters <= 0) { setD(() => err = 'سعر الكيلو مش متسجل للصنف ده. سجّل سعره من شاشة الأصناف الأول.'); return; }
          final r = fromAmount();
          if (r == null) { setD(() => err = 'المبلغ مش رقم. اكتب المبلغ بالأرقام (مثال: 50).'); return; }
          Navigator.pop(ctx, r);
          return;
        }
        final k = kg.text.trim().isEmpty ? 0 : int.tryParse(kg.text.trim());
        final r = g.text.trim().isEmpty ? 0 : int.tryParse(g.text.trim());
        if (k == null || r == null || k < 0 || r < 0) { setD(() => err = 'اكتب أرقام صحيحة بس (من غير فاصلة). مثال: 1 كيلو و 250 جرام.'); return; }
        if (r > 999) { setD(() => err = 'الجرامات من 0 لـ 999. لو الوزن أكتر من كده زوّد الكيلوات.'); return; }
        if (k > 100000) { setD(() => err = 'الكيلوات كبيرة جداً. راجع الرقم.'); return; }
        if (k * 1000 + r <= 0) { setD(() => err = 'الوزن صفر. اكتب كيلو أو جرامات، أو اكتب المبلغ.'); return; }
        Navigator.pop(ctx, (grams: k * 1000 + r, amountPiasters: 0));
      }
      final byAmount = fromAmount();
      return AlertDialog(scrollable: true,
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Expanded(child: TextField(key: const Key('wKg'), controller: kg, autofocus: true, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'كيلو', hintText: '0'), onChanged: (_) => setD(() {}))),
            const SizedBox(width: 12),
            Expanded(child: TextField(key: const Key('wG'), controller: g, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'جرام', hintText: '0'), onSubmitted: (_) => ok())),
          ]),
          const SizedBox(height: 12),
          TextField(key: const Key('wAmount'), controller: amount, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'أو بالمبلغ (جنيه)', hintText: '50', errorText: err, errorMaxLines: 3),
            onChanged: (_) => setD(() {}), onSubmitted: (_) => ok()),
          if (byAmount != null) Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerRight,
            child: Text('= ${byAmount.grams} جرام  -  الإجمالي ${fmtMoney(byAmount.grams * pricePerKgPiasters ~/ 1000)}',
              key: const Key('wAmountPreview'), style: TextStyle(color: Theme.of(ctx).hintColor)))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('wOk'), onPressed: ok, child: const Text('تم')),
        ],
      );
    }),
  );
}

Future<int?> askWeight(BuildContext c, String title) {
  final kg = TextEditingController(), g = TextEditingController();
  String? err;
  return showDialog<int>(
    context: c,
    builder: (_) => StatefulBuilder(builder: (ctx, setD) {
      void ok() {
        final k = kg.text.trim().isEmpty ? 0 : int.tryParse(kg.text.trim());
        final r = g.text.trim().isEmpty ? 0 : int.tryParse(g.text.trim());
        if (k == null || r == null || k < 0 || r < 0) { setD(() => err = 'اكتب أرقام صحيحة بس (من غير فاصلة). مثال: 1 كيلو و 250 جرام.'); return; }
        if (r > 999) { setD(() => err = 'الجرامات من 0 لـ 999. لو الوزن أكتر من كده زوّد الكيلوات.'); return; }
        if (k > 100000) { setD(() => err = 'الكيلوات كبيرة جداً. راجع الرقم.'); return; }
        if (k * 1000 + r <= 0) { setD(() => err = 'الوزن صفر. اكتب كيلو أو جرامات.'); return; }
        Navigator.pop(ctx, k * 1000 + r);
      }
      return AlertDialog(scrollable: true, 
        title: Text(title),
        content: Row(mainAxisSize: MainAxisSize.min, children: [
          Expanded(child: TextField(key: const Key('wKg'), controller: kg, autofocus: true, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'كيلو', hintText: '0'))),
          const SizedBox(width: 12),
          Expanded(child: TextField(key: const Key('wG'), controller: g, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'جرام', hintText: '0', errorText: err, errorMaxLines: 3), onSubmitted: (_) => ok())),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('wOk'), onPressed: ok, child: const Text('تم')),
        ],
      );
    }),
  );
}


/// A form field with its label written above it, in plain sight, and room around it.
/// Use it on screens with many fields in a column (Settings), where a label sitting on the
/// border is easy to misread.
class LabeledField extends StatelessWidget {
  const LabeledField(this.label, this.child, {super.key, this.hint});
  final String label;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (hint != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(hint!, style: t.bodySmall)),
        const SizedBox(height: 6),
        child,
      ]),
    );
  }
}

/// A settings section as a card with an icon and a title, like the network card in the KAYAN Settings screen.
class SettingsCard extends StatelessWidget {
  const SettingsCard(this.icon, this.title, this.children, {super.key});
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final th = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [Icon(icon, color: th.colorScheme.primary), const SizedBox(width: 8), Expanded(child: Text(title, style: th.textTheme.titleMedium))]),
          const SizedBox(height: 4),
          ...children,
        ]),
      ),
    );
  }
}
