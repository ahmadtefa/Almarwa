import 'package:flutter/material.dart';
import '../api.dart';
import 'ui.dart';

/// Owner-only: shop settings, licence, backup.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.api});
  final Api api;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final shop = TextEditingController(), footer = TextEditingController(), disc = TextEditingController(), code = TextEditingController();
  Map<String, dynamic>? lic;
  List<dynamic> backups = [];

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final s = await guard(context, () => widget.api.get('/settings'));
    final l = await guard(context, () => widget.api.get('/license'));
    final b = await guard(context, () => widget.api.get('/backup'));
    if (!mounted) return;
    setState(() {
      if (s != null) { shop.text = s['shopName']; footer.text = s['receiptFooter']; disc.text = s['maxDiscountPct']; }
      lic = l as Map<String, dynamic>?;
      backups = (b as List?) ?? [];
    });
  }

  String _licText() {
    if (lic == null) return '';
    final m = {'trial': 'فترة تجربة', 'licensed': 'مفعّل', 'expired': 'منتهي'}[lic!['mode']];
    final left = lic!['daysLeft'] == null ? 'دائم' : 'المتبقي ${lic!['daysLeft']} يوم';
    return '$m - $left - عدد المستخدمين ${lic!['seats']}';
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('بيانات المحل', style: Theme.of(context).textTheme.titleMedium),
      TextField(key: const Key('shopName'), controller: shop, decoration: const InputDecoration(labelText: 'اسم المحل (يظهر على الإيصال)')),
      TextField(controller: footer, decoration: const InputDecoration(labelText: 'سطر آخر الإيصال')),
      TextField(controller: disc, decoration: const InputDecoration(labelText: 'أقصى خصم للكاشير %')),
      const SizedBox(height: 8),
      Align(alignment: AlignmentDirectional.centerStart, child: FilledButton(key: const Key('saveSettings'), onPressed: () async {
        final r = await guard(context, () => widget.api.put('/settings', {'shopName': shop.text, 'receiptFooter': footer.text, 'maxDiscountPct': disc.text}));
        if (r != null && mounted) toast(context, 'اتحفظت الإعدادات.');
      }, child: const Text('حفظ'))),
      const Divider(height: 32),
      Text('الترخيص', style: Theme.of(context).textTheme.titleMedium),
      Text(_licText(), key: const Key('licText')),
      SelectableText('كود الجهاز: ${lic?['machineId'] ?? ''}'),
      const Text('لطلب التفعيل أو التجديد: اضغط «تفعيل» أعلى الشاشة (أثناء التجربة) وهتلاقي كود الطلب.'),
      TextField(controller: code, decoration: const InputDecoration(labelText: 'كود التفعيل من المورّد (ALM1...)')),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton(onPressed: () async {
        final r = await guard(context, () => widget.api.post('/license/activate', {'code': code.text}));
        if (r != null) { code.clear(); if (mounted) toast(context, 'تم التفعيل.'); _load(); }
      }, child: const Text('تفعيل'))),
      const Divider(height: 32),
      Text('النسخ الاحتياطي (تلقائي كل أسبوع، يحتفظ بآخر 3)', style: Theme.of(context).textTheme.titleMedium),
      Align(alignment: AlignmentDirectional.centerStart, child: OutlinedButton(onPressed: () async {
        final r = await guard(context, () => widget.api.post('/backup/now'));
        if (r != null) { if (mounted) toast(context, 'اتعملت نسخة احتياطية.'); _load(); }
      }, child: const Text('نسخة احتياطية الآن'))),
      for (final b in backups)
        ListTile(
          title: Text(b['file']),
          trailing: TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
                title: const Text('استرجاع نسخة'),
                content: const Text('هيتم استبدال كل البيانات الحالية بالنسخة دي (وبيتعمل نسخة من الحالي قبلها). تكمل؟'),
                actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لا')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('استرجاع'))]));
              if (ok != true || !mounted) return;
              final r = await guard(context, () => widget.api.post('/backup/restore', {'file': b['file']}));
              if (r != null && mounted) { toast(context, 'اتسترجعت النسخة.'); _load(); }
            },
            child: const Text('استرجاع'),
          ),
        ),
    ]);
  }
}
