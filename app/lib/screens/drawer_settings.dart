import 'package:flutter/material.dart';
import '../api.dart';
import 'ui.dart';

/// «درج الكاشير»: open the drawer by itself after a cash sale (off by default) and the name of the printer it is plugged into.
class DrawerSettings extends StatefulWidget {
  const DrawerSettings({super.key, required this.api});
  final Api api;
  @override
  State<DrawerSettings> createState() => _DrawerSettingsState();
}

class _DrawerSettingsState extends State<DrawerSettings> {
  final printer = TextEditingController();
  bool auto = false;

  @override
  void initState() {
    super.initState();
    widget.api.get('/settings').then((s) {
      if (!mounted || s is! Map<String, dynamic>) return;
      setState(() { auto = '${s['drawerAutoOpen']}' == '1'; printer.text = '${s['drawerPrinter'] ?? ''}'; });
    }).catchError((_) {});
  }

  Future<void> _save() async {
    final r = await guard(context, () => widget.api.put('/settings', {'drawerAutoOpen': auto ? '1' : '0', 'drawerPrinter': printer.text.trim()}));
    if (r != null && mounted) toast(context, 'اتحفظت إعدادات الدرج.');
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('لو الدرج متوصل بطابعة الإيصال بكابل، البرنامج يقدر يفتحه. سيبه مقفول لو درايفر الطابعة بيفتحه لوحده (عشان ما يتفتحش مرتين).', style: TextStyle(fontSize: 13)),
        SwitchListTile(key: const Key('drawerAutoOpen'), contentPadding: EdgeInsets.zero, title: const Text('افتح الدرج بعد البيع النقدي'), value: auto, onChanged: (v) => setState(() => auto = v)),
        TextField(key: const Key('drawerPrinter'), controller: printer, decoration: const InputDecoration(labelText: 'اسم الطابعة اللي الدرج متوصل بيها (زي ما هو في ويندوز)', helperText: 'بيشتغل على جهاز المحل بس.')),
        Align(alignment: AlignmentDirectional.centerEnd, child: Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton(key: const Key('saveDrawer'), onPressed: _save, child: const Text('حفظ')))),
      ]);
}
