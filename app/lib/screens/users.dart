import 'package:flutter/material.dart';
import '../api.dart';
import '../print_actions.dart';
import 'ui.dart';

const roleLabel = {'OWNER': 'مالك', 'MANAGER': 'مدير', 'CASHIER': 'كاشير'};

/// What each user type may do (matches the server's ready-made permissions).
const permissionRows = <(String, bool, bool, bool)>[
  ('البيع والتعليق والخصم في الحد المسموح', true, true, true),
  ('مرتجع في الحد المسموح (وبموافقة مدير فوقه)', true, true, true),
  ('مرتجع بلا حد', true, true, false),
  ('الأصناف: إضافة وتعديل الأسعار', true, true, false),
  ('المخزون: استلام وجرد وتسوية', true, true, false),
  ('التقارير', true, true, false),
  ('قفل ورديات الكل', true, true, false),
  ('حذف صنف', true, false, false),
  ('المستخدمون والكروت', true, false, false),
  ('الإعدادات والنسخ الاحتياطي والتفعيل', true, false, false),
];

/// Owner only: users, their type, and cashier login cards.
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key, required this.api});
  final Api api;
  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  List<dynamic> users = [];
  bool loaded = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    final r = await guard(context, () => widget.api.get('/users'));
    if (mounted) setState(() { users = (r as List?) ?? users; loaded = true; });
  }

  Future<void> _new() async {
    final un = TextEditingController(), fn = TextEditingController(), pw = TextEditingController();
    var role = 'CASHIER';
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: const Text('مستخدم جديد'),
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('nuName'), controller: fn, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
        const SizedBox(height: 8),
        TextField(key: const Key('nuUser'), controller: un, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'اسم المستخدم (إنجليزي)')),
        const SizedBox(height: 8),
        TextField(key: const Key('nuPass'), controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة مرور مؤقتة (8 على الأقل)')),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: role,
          decoration: const InputDecoration(labelText: 'نوع المستخدم'),
          items: [for (final e in roleLabel.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => set(() => role = v ?? 'CASHIER'),
        ),
        const SizedBox(height: 6),
        const Text('هيغيّر كلمة المرور في أول دخول. الكاشير ممكن يدخل بكارت بدل كلمة المرور.', style: TextStyle(fontSize: 12)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')), FilledButton(key: const Key('nuSave'), onPressed: () => Navigator.pop(c, true), child: const Text('إضافة'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/users', {'username': un.text.trim(), 'password': pw.text, 'fullName': fn.text.trim(), 'role': role}));
    if (r != null) { if (mounted) toast(context, 'اتضاف المستخدم.'); _load(); }
  }

  Future<void> _edit(Map<String, dynamic> u) async {
    final fn = TextEditingController(text: u['fullName']), pw = TextEditingController();
    var role = u['role'] as String, active = u['active'] == true;
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: Text('تعديل ${u['username']}'),
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: fn, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: role,
          decoration: const InputDecoration(labelText: 'نوع المستخدم'),
          items: [for (final e in roleLabel.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => set(() => role = v ?? role),
        ),
        SwitchListTile(title: const Text('شغّال'), value: active, onChanged: (v) => set(() => active = v)),
        TextField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'كلمة مرور جديدة (سيبها فاضية لو مش هتغيّرها)')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.put('/users/${u['id']}', {'fullName': fn.text, 'role': role, 'active': active, if (pw.text.isNotEmpty) 'password': pw.text}));
    if (r != null) { if (mounted) toast(context, 'اتحفظ التعديل.'); _load(); }
  }

  Future<void> _card(Map<String, dynamic> u) async {
    final choice = await showDialog<String>(context: context, builder: (c) => SimpleDialog(
      title: Text('كارت دخول ${u['fullName']}'),
      children: [
        SimpleDialogOption(key: const Key('cardGen'), onPressed: () => Navigator.pop(c, 'gen'), child: const Text('إنشاء كارت جديد من البرنامج (وطباعته)')),
        SimpleDialogOption(key: const Key('cardLink'), onPressed: () => Navigator.pop(c, 'link'), child: const Text('ربط كارت موجود (امسحه بالقارئ أو اكتب الكود)')),
        if (u['hasBadge'] == true) SimpleDialogOption(key: const Key('cardRevoke'), onPressed: () => Navigator.pop(c, 'revoke'), child: const Text('إلغاء الكارت الحالي')),
      ],
    ));
    if (choice == null || !mounted) return;
    if (choice == 'revoke') {
      final r = await guard(context, () => widget.api.delete('/users/${u['id']}/badge'));
      if (r != null) { if (mounted) toast(context, 'اتلغى الكارت.'); _load(); }
      return;
    }
    String? code;
    if (choice == 'link') {
      code = await ask(context, 'ربط كارت', label: 'امسح الكارت هنا أو اكتب الكود');
      if (code == null || code.trim().isEmpty) return;
    }
    if (!mounted) return;
    final r = await guard(context, () => widget.api.put('/users/${u['id']}/badge', {if (code != null) 'code': code.trim()}));
    if (r == null || !mounted) return;
    _load();
    if (r['code'] != null) {
      final shop = (await guard(context, () => widget.api.get('/settings')))?['shopName'] ?? '';
      if (!mounted) return;
      await showDialog(context: context, builder: (c) => AlertDialog(
        title: const Text('اتعمل الكارت'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('الكود ده بيظهر مرة واحدة. اطبع الكارت دلوقتي وخليه مع الكاشير.'),
          const SizedBox(height: 8),
          SelectableText(r['code'], key: const Key('cardCode'), textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        ]),
        actions: [
          TextButton(key: const Key('printCard'), onPressed: () async {
            try { await printCard('$shop', u['fullName'], r['code']); } catch (_) { if (c.mounted) toast(c, 'تعذرت الطباعة. تأكد من الطابعة وجرّب تاني.', error: true); }
          }, child: const Text('طباعة الكارت')),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('تم')),
        ],
      ));
    } else if (mounted) {
      toast(context, 'اتربط الكارت.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) return const Center(child: CircularProgressIndicator());
    Widget tick(bool v) => Icon(v ? Icons.check_circle : Icons.remove_circle_outline, size: 18, color: v ? Colors.green : Colors.grey);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(child: Text('المستخدمون', style: Theme.of(context).textTheme.titleLarge)),
        FilledButton.icon(key: const Key('newUser'), onPressed: _new, icon: const Icon(Icons.person_add), label: const Text('مستخدم جديد')),
      ]),
      const SizedBox(height: 8),
      for (final u in users.cast<Map<String, dynamic>>())
        Card(child: ListTile(
          key: Key('user-${u['username']}'),
          leading: Icon(u['role'] == 'OWNER' ? Icons.star : u['role'] == 'MANAGER' ? Icons.manage_accounts : Icons.person),
          title: Text('${u['fullName']}  (${u['username']})'),
          subtitle: Text('${roleLabel[u['role']]}${u['active'] == true ? '' : ' - موقوف'}${u['role'] == 'CASHIER' ? (u['hasBadge'] == true ? ' - له كارت' : ' - بدون كارت') : ''}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (u['role'] == 'CASHIER') TextButton.icon(key: Key('card-${u['username']}'), onPressed: () => _card(u), icon: const Icon(Icons.qr_code_2), label: const Text('كارت')),
            IconButton(tooltip: 'تعديل', icon: const Icon(Icons.edit), onPressed: () => _edit(u)),
          ]),
        )),
      const SizedBox(height: 16),
      Text('صلاحيات كل نوع', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Card(child: Table(columnWidths: const {0: FlexColumnWidth(4), 1: FlexColumnWidth(1), 2: FlexColumnWidth(1), 3: FlexColumnWidth(1)}, children: [
        TableRow(decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer), children: [
          for (final h in ['الصلاحية', 'مالك', 'مدير', 'كاشير']) Padding(padding: const EdgeInsets.all(10), child: Text(h, textAlign: h == 'الصلاحية' ? TextAlign.start : TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold))),
        ]),
        for (final r in permissionRows)
          TableRow(children: [Padding(padding: const EdgeInsets.all(10), child: Text(r.$1)), Center(child: tick(r.$2)), Center(child: tick(r.$3)), Center(child: tick(r.$4))]),
      ])),
    ]);
  }
}
