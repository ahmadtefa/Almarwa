import 'package:flutter/material.dart';
import '../api.dart';
import '../money.dart';
import '../theme.dart';
import 'ui.dart';

/// «سجل العمليات»: العمليات الحساسة، لصاحب المحل بس. للقراءة فقط، مفيش تعديل ولا حذف.
class AuditScreen extends StatefulWidget {
  const AuditScreen({super.key, required this.api});
  final Api api;
  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  static const actions = {
    'sale_void': 'إلغاء فاتورة',
    'price_override': 'تغيير سعر أثناء البيع',
    'discount_over': 'خصم فوق المسموح',
    'return': 'مرتجع',
    'item_price': 'تغيير سعر/تكلفة صنف',
    'stock_writeoff': 'إعدام مخزون',
    'stocktake_diff': 'فرق جرد',
    'drawer_in': 'إيداع في الدرج',
    'drawer_out': 'سحب من الدرج',
    'drawer_open': 'فتح الدرج',
    'party_payment_reverse': 'عكس دفعة على حساب',
    'party_purchase_reverse': 'عكس بضاعة على حساب',
    'party_opening_balance': 'رصيد افتتاحي على حساب',
    'party_opening_reverse': 'عكس رصيد افتتاحي',
    'party_supplier_refund': 'مبلغ مسترد من مورد',
    'party_supplier_refund_reverse': 'عكس مبلغ مسترد',
    'sale_zero_cost': 'بيع صنف بتكلفة صفر',
    'user_create': 'إضافة مستخدم',
    'owner_password_reset': 'إعادة تعيين كلمة مرور المالك من الجهاز',
    'user_update': 'تعديل مستخدم',
    'user_badge': 'كارت دخول',
    'backup_restore': 'استرجاع نسخة احتياطية',
    'login_fail': 'محاولة دخول فاشلة',
    'perm_denied': 'محاولة بدون صلاحية',
  };
  List<dynamic> rows = [];
  List<dynamic> users = [];
  int? userId;
  String? action;
  DateTime? from, to;
  String search = '';
  /// آخر مرة فشلت كتابة سطر في السجل — بتظهر للمالك بدل ما تضيع في صمت
  Map<String, dynamic>? auditProblem;
  bool loading = true;

  /// بحث نصي في العمليات المعروضة (اسم العملية، المستخدم، رقم الفاتورة، التفاصيل).
  List<dynamic> get shown {
    final t = search.trim();
    if (t.isEmpty) return rows;
    return rows.where((r) {
      final label = actions[r['action']] ?? '${r['action']}';
      final hay = '$label ${r['userName'] ?? ''} ${r['ref'] ?? ''} ${r['detail'] ?? ''}';
      return hay.contains(t);
    }).toList();
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() => loading = true);
    final q = <String>[
      if (userId != null) 'userId=$userId',
      if (action != null) 'action=$action',
      if (from != null) 'from=${from!.toIso8601String().substring(0, 10)}',
      if (to != null) 'to=${to!.toIso8601String().substring(0, 10)}',
    ];
    final r = await guard(context, () => widget.api.get('/audit${q.isEmpty ? '' : '?${q.join('&')}'}'));
    List<dynamic> u = [];
    try { u = await widget.api.get('/users'); } on ApiError { /* قائمة المستخدمين للمالك متاحة دايماً */ }
    Map<String, dynamic>? problem;
    try {
      final st = await widget.api.get('/audit/status');
      if (st is Map && st['ok'] == false) problem = (st['lastFailure'] as Map?)?.cast<String, dynamic>();
    } on ApiError { /* الشاشة بتشتغل حتى لو الحالة مش متاحة */ }
    if (!mounted) return;
    setState(() { rows = r is List ? r : []; users = u; loading = false; auditProblem = problem; });
  }

  Future<void> _pick(bool isFrom) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(2024), lastDate: now);
    if (d != null) { setState(() => isFrom ? from = d : to = d); _load(); }
  }

  /// وقت الفشل بصيغة مقروءة: اليوم والساعة
  static String whenText(dynamic iso) {
    final d = DateTime.tryParse('${iso ?? ''}');
    if (d == null) return '—';
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)}/${l.year} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    String d(DateTime? x) => x == null ? 'كل الأيام' : x.toIso8601String().substring(0, 10);
    return Column(children: [
      // السجل «أفضل مجهود» كان بيبلع أي فشل؛ دلوقتي المالك بيشوفه هنا: السجل ناقص ومحتاج يتصلح
      if (auditProblem != null) Container(
        key: const Key('auditProblemLine'),
        width: double.infinity,
        color: Brand.danger.withValues(alpha: 0.10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Icon(Icons.error_outline, size: 18, color: Brand.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(
            'السجل مش بيسجل كل العمليات: آخر محاولة فشلت ${whenText(auditProblem!['at'])} '
            '(«${actions[auditProblem!['action']] ?? auditProblem!['action']}»). البيع شغال عادي، '
            'بس السجل ناقص — راجع مساحة القرص، ولو المشكلة فضلت ابعت ملف server.log للدعم الفني.',
            style: TextStyle(fontSize: 12.5, color: Brand.danger, fontWeight: FontWeight.w600))),
        ]),
      ),
      Padding(padding: const EdgeInsets.all(8), child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(width: 240, child: TextField(
          key: const Key('auditSearch'),
          decoration: const InputDecoration(labelText: 'بحث (عملية، مستخدم، رقم فاتورة)', prefixIcon: Icon(Icons.search), isDense: true),
          onChanged: (v) => setState(() => search = v),
        )),
        DropdownButton<int?>(key: const Key('auditUser'), value: userId, hint: const Text('كل المستخدمين'), items: [
          const DropdownMenuItem(value: null, child: Text('كل المستخدمين')),
          for (final u in users) DropdownMenuItem(value: u['id'] as int, child: Text('${u['fullName']}')),
        ], onChanged: (v) { setState(() => userId = v); _load(); }),
        DropdownButton<String?>(key: const Key('auditAction'), value: action, hint: const Text('كل العمليات'), items: [
          const DropdownMenuItem(value: null, child: Text('كل العمليات')),
          for (final e in actions.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
        ], onChanged: (v) { setState(() => action = v); _load(); }),
        OutlinedButton(key: const Key('auditFrom'), onPressed: () => _pick(true), child: Text('من: ${d(from)}')),
        OutlinedButton(key: const Key('auditTo'), onPressed: () => _pick(false), child: Text('لـ: ${d(to)}')),
      ])),
      Expanded(child: loading
        ? const Center(child: CircularProgressIndicator())
        : shown.isEmpty
          ? Center(child: Text(rows.isEmpty ? 'مفيش عمليات مسجلة في الفترة دي.' : 'مفيش عمليات مطابقة للبحث «$search». امسح البحث أو غيّر الكلمة.'))
          : ListView.builder(itemCount: shown.length, itemBuilder: (c, i) {
              final r = shown[i];
              final amount = r['amountPiasters'];
              return Card(key: Key('auditRow-$i'), margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3), child: ListTile(
                title: Text('${actions[r['action']] ?? r['action']}${r['ref'] != null ? ' - فاتورة ${r['ref']}' : ''}'),
                subtitle: Text('${r['userName']}  -  ${fmtWhen(r['at'])}${r['detail'] != null ? '\n${r['detail']}' : ''}'),
                trailing: amount != null ? Text(fmtMoney(amount), style: const TextStyle(fontWeight: FontWeight.bold)) : null,
              ));
            })),
    ]);
  }
}
