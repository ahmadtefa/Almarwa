import 'package:flutter/material.dart';
import '../api.dart';
import '../pass_field.dart';
import '../print_actions.dart';
import 'ui.dart';
import 'table.dart';

const roleLabel = {'OWNER': 'مالك', 'MANAGER': 'مدير', 'CASHIER': 'كاشير'};

/// Jobs the owner picks from. Each comes with ready permissions (same sets as the server), which can be ticked or unticked per user.
const jobLabel = {'CASHIER': 'كاشير', 'ACCOUNTANT': 'محاسب', 'MANAGER': 'مدير', 'STOREKEEPER': 'أمين مخزن', 'OWNER': 'مالك'};
const permLabel = {
  'sell': 'البيع والتعليق', 'return': 'مرتجع في الحد المسموح', 'return_unlimited': 'مرتجع بلا حد', 'discount_unlimited': 'خصم بلا حد',
  'credit_sale': 'بيع آجل لعميل', 'cost': 'يشوف التكلفة والربح', 'items_edit': 'الأصناف: إضافة وتعديل', 'stock_manage': 'المخزون: استلام وجرد وتسوية',
  'stock_receive': 'استلام بدون فاتورة', 'stock_count': 'جرد المخزون', 'stock_writeoff': 'إعدام بدون فاتورة',
  'price_edit': 'تغيير السعر أثناء البيع', 'purchase': 'فواتير الشراء والموردين', 'void_inv': 'إلغاء فاتورة',
  'reports': 'التقارير والمصروفات والحسابات', 'shifts_all': 'قفل ورديات الكل',
  'company_stores': 'يشوف مخازن المروه (عرض فقط)',
};
const jobPresets = <String, List<String>>{
  'CASHIER': ['sell', 'return'],
  'ACCOUNTANT': ['reports', 'cost', 'shifts_all'],
  'MANAGER': ['sell', 'return', 'return_unlimited', 'discount_unlimited', 'credit_sale', 'cost', 'items_edit', 'stock_manage', 'reports', 'shifts_all'],
  'STOREKEEPER': ['items_edit', 'stock_manage', 'stock_receive', 'stock_count', 'stock_writeoff', 'cost'],
};

/// Job dropdown, then the ready-made ticks. Picking another job resets the ticks; the owner can still tick or untick.
class JobPerms extends StatelessWidget {
  const JobPerms({super.key, required this.job, required this.perms, required this.onChanged});
  final String job;
  final Set<String> perms;
  final void Function(String job, Set<String> perms) onChanged;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
    DropdownButtonFormField<String>(
      key: const Key('jobPick'),
      initialValue: job,
      decoration: const InputDecoration(labelText: 'الوظيفة'),
      items: [for (final e in jobLabel.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
      onChanged: (v) { final j = v ?? job; onChanged(j, {...?jobPresets[j]}); },
    ),
    if (job == 'OWNER') const Padding(padding: EdgeInsets.all(8), child: Text('المالك معاه كل الصلاحيات.', style: TextStyle(fontSize: 12)))
    else ...[
      const Padding(padding: EdgeInsets.only(top: 6), child: Text('الصلاحيات اتحددت حسب الوظيفة. شيل أو زوّد اللي تحبه.', style: TextStyle(fontSize: 12))),
      // A cashier never sees cost or profit (the owner's rule, refused by the server too), so the
      // tick is not offered for one.
      for (final e in permLabel.entries)
        if (!(job == 'CASHIER' && e.key == 'cost'))
        CheckboxListTile(
          key: Key('perm-${e.key}'), dense: true, controlAffinity: ListTileControlAffinity.leading, contentPadding: EdgeInsets.zero,
          title: Text(e.value), value: perms.contains(e.key),
          onChanged: (v) => onChanged(job, v == true ? {...perms, e.key} : ({...perms}..remove(e.key))),
        ),
    ],
  ]);
}

/// What is sent as the user's ticks. A cashier never carries the cost tick: the server refuses it,
/// and an account made before the rule must still be editable.
List<String> permsFor(String job, Set<String> perms) => job == 'CASHIER' ? (perms.toList()..remove('cost')) : perms.toList();

String jobOf(Map<String, dynamic> u) => (u['job'] as String?) ?? (u['role'] == 'OWNER' ? 'OWNER' : u['role'] == 'MANAGER' ? 'MANAGER' : 'CASHIER');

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
    final un = TextEditingController(), fn = TextEditingController(), pw = TextEditingController(), pin = TextEditingController();
    var job = 'CASHIER';
    var perms = {...jobPresets['CASHIER']!};
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(scrollable: true, 
      title: const Text('مستخدم جديد'),
      content: SizedBox(width: 380, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('nuName'), controller: fn, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
        const SizedBox(height: 8),
        TextField(key: const Key('nuUser'), controller: un, decoration: const InputDecoration(labelText: 'اسم المستخدم', helperText: 'اكتب الاسم زي ما تحب، وتقدر تحط مسافات.')),
        const SizedBox(height: 8),
        PassField(key: const Key('nuPass'), controller: pw, label: 'كلمة مرور مؤقتة (10 على الأقل)'),
        const SizedBox(height: 8),
        TextField(key: const Key('nuPin'), controller: pin, keyboardType: TextInputType.number, maxLength: 8, decoration: const InputDecoration(labelText: 'PIN دخول سريع (6-8 أرقام)', helperText: 'اختياري. سيبه فاضي = من غير PIN.')),
        const SizedBox(height: 8),
        JobPerms(job: job, perms: perms, onChanged: (j, p) => set(() { job = j; perms = p; })),
        const SizedBox(height: 6),
        const Text('هيغيّر كلمة المرور في أول دخول. الكاشير ممكن يدخل بكارت بدل كلمة المرور.', style: TextStyle(fontSize: 12)),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')), FilledButton(key: const Key('nuSave'), onPressed: () => Navigator.pop(c, true), child: const Text('إضافة'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/users', {'username': un.text.trim(), 'password': pw.text, 'fullName': fn.text.trim(), 'job': job, if (job != 'OWNER') 'perms': permsFor(job, perms), if (pin.text.trim().isNotEmpty) 'pin': pin.text.trim()}));
    if (r != null) { if (mounted) toast(context, 'اتضاف المستخدم.'); _load(); }
  }

  Future<void> _edit(Map<String, dynamic> u) async {
    final fn = TextEditingController(text: u['fullName']), pw = TextEditingController(), pin = TextEditingController();
    var job = jobOf(u), active = u['active'] == true;
    var hasPin = u['hasPin'] == true;
    // The company's data is not the till's: this is off unless the owner or a
    // manager turns it on, and the server refuses it from a cashier.
    var seesCompany = u['seesCompanyData'] == true;
    var perms = <String>{for (final x in (u['perms'] as List? ?? [])) '$x'};
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(scrollable: true, 
      title: Text('تعديل ${u['username']}'),
      content: SizedBox(width: 380, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: fn, decoration: const InputDecoration(labelText: 'الاسم الكامل')),
        const SizedBox(height: 8),
        JobPerms(job: job, perms: perms, onChanged: (j, p) => set(() { job = j; perms = p; })),
        SwitchListTile(title: const Text('شغّال'), value: active, onChanged: (v) => set(() => active = v)),
        SwitchListTile(
          key: const Key('userSeesCompany'),
          title: const Text('يشوف بيانات الشركة'),
          subtitle: const Text('عملاء وأصناف المروه — للعرض بس، من غير تعديل.'),
          value: seesCompany,
          onChanged: (v) => set(() => seesCompany = v),
        ),
        // كلمة سر صاحب المحل بيديرها هو بس: حد تاني مش بيلاقي الخانة أصلاً
        if (u['role'] == 'OWNER' && u['id'] != widget.api.myId)
          const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text(
            'كلمة سر صاحب المحل مابتتغيّرش من هنا. صاحب المحل بس هو اللي يغيّرها من حسابه.',
            key: Key('ownerPasswordLocked'), style: TextStyle(fontSize: 12)))
        else
          PassField(controller: pw, label: 'كلمة مرور جديدة (سيبها فاضية لو مش هتغيّرها)'),
        const SizedBox(height: 4),
        TextField(key: const Key('userPin'), controller: pin, keyboardType: TextInputType.number, maxLength: 8, decoration: InputDecoration(
          labelText: 'PIN دخول سريع (6-8 أرقام)',
          helperText: hasPin ? 'معمول. اكتب أرقام عشان تغيّره، أو اضغط إلغاء.' : 'سيبه فاضي = من غير PIN.',
          suffixIcon: hasPin ? IconButton(tooltip: 'إلغاء الـ PIN', icon: const Icon(Icons.clear), onPressed: () { pin.clear(); set(() => hasPin = false); }) : null)),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.put('/users/${u['id']}', {'fullName': fn.text, 'job': job, if (job != 'OWNER') 'perms': permsFor(job, perms), 'active': active, 'seesCompanyData': seesCompany, if (pw.text.isNotEmpty) 'password': pw.text,
      if (pin.text.isNotEmpty || hasPin != (u['hasPin'] == true)) 'pin': pin.text.trim()}));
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
      await showDialog(context: context, builder: (c) => AlertDialog(scrollable: true, 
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
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(child: Text('المستخدمون', style: Theme.of(context).textTheme.titleLarge)),
        FilledButton.icon(key: const Key('newUser'), onPressed: _new, icon: const Icon(Icons.person_add), label: const Text('مستخدم جديد')),
      ]),
      const SizedBox(height: 8),
      LayoutBuilder(builder: (context, box) { final narrow = box.maxWidth < 600; return Card(child: SizedBox(height: 40.0 + 56.0 * users.length + 4, child: AlTable(
        rowHeight: 56,
        numbered: !narrow,
        cols: [const AlCol('المستخدم', flex: 5), if (!narrow) const AlCol('الحالة', width: 92, align: TextAlign.center), AlCol('إجراء', width: narrow ? 104 : 150, align: TextAlign.center)],
        rowKeys: [for (final u in users.cast<Map<String, dynamic>>()) Key('user-${u['username']}')],
        rows: [for (final u in users.cast<Map<String, dynamic>>()) [
          Row(children: [
            Icon(u['role'] == 'OWNER' ? Icons.star : u['role'] == 'MANAGER' ? Icons.manage_accounts : Icons.person, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${u['fullName']}  (${u['username']})', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              Text('${jobLabel[jobOf(u)]}${u['active'] == true ? '' : ' - موقوف'}${u['role'] == 'CASHIER' ? (u['hasBadge'] == true ? ' - له كارت' : ' - بدون كارت') : ''}${u['mustChangePassword'] == true ? ' - لسه بكلمة المرور الافتراضية (هيغيّرها في أول دخول)' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: u['mustChangePassword'] == true ? toneColorOf(context, Tone.warn) : mutedText(context))),
            ])),
          ]),
          if (!narrow) Center(child: u['active'] == true ? const StatusBadge('شغّال', Tone.ok, dense: true) : const StatusBadge('موقوف', Tone.mute, dense: true)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (u['role'] == 'CASHIER') (narrow ? IconButton(key: Key('card-${u['username']}'), tooltip: 'كارت', onPressed: () => _card(u), icon: const Icon(Icons.qr_code_2)) : TextButton.icon(key: Key('card-${u['username']}'), onPressed: () => _card(u), icon: const Icon(Icons.qr_code_2), label: const Text('كارت'))),
            IconButton(tooltip: 'تعديل', icon: const Icon(Icons.edit), onPressed: () => _edit(u)),
          ]),
        ]],
      )));
      }),
      const SizedBox(height: 16),
      Text('صلاحيات كل وظيفة (الجاهزة)', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Card(child: Table(columnWidths: const {0: FlexColumnWidth(4), 1: FlexColumnWidth(1), 2: FlexColumnWidth(1), 3: FlexColumnWidth(1), 4: FlexColumnWidth(1)}, children: [
        TableRow(decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer), children: [
          for (final h in ['الصلاحية', 'كاشير', 'محاسب', 'مدير', 'أمين مخزن'])
            Padding(padding: const EdgeInsets.all(10), child: Text(h, textAlign: h == 'الصلاحية' ? TextAlign.start : TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        ]),
        for (final e in permLabel.entries)
          TableRow(children: [
            Padding(padding: const EdgeInsets.all(10), child: Text(e.value)),
            for (final j in ['CASHIER', 'ACCOUNTANT', 'MANAGER', 'STOREKEEPER']) Center(child: Icon(jobPresets[j]!.contains(e.key) ? Icons.check : Icons.remove, size: 18, color: jobPresets[j]!.contains(e.key) ? toneColorOf(context, Tone.ok) : mutedText(context))),
          ]),
      ])),
      const SizedBox(height: 6),
      const Text('المالك فقط: المستخدمون والكروت، الإعدادات والنسخ الاحتياطي والتفعيل، حذف صنف.', style: TextStyle(fontSize: 12)),
    ]);
  }
}
