import 'package:flutter/material.dart';
import '../api.dart';
import '../license_banner.dart';
import '../money.dart';
import '../theme.dart';
import 'ui.dart';

/// The first hour of a new shop: three steps, each one saved on its own, and the shop is only
/// "set up" when it has a real password, its own name, and at least one item to sell.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key, required this.api, required this.onDone});
  final Api api;
  final VoidCallback onDone;
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final oldPw = TextEditingController();
  final newPw = TextEditingController();
  final newPw2 = TextEditingController();
  final shopName = TextEditingController();
  final shopAddr = TextEditingController();
  final shopPhone = TextEditingController();
  final itemName = TextEditingController();
  final itemPrice = TextEditingController();
  bool loading = true;
  bool pwdDone = false;
  Map<String, dynamic>? lic;
  bool shopDone = false;
  int itemsCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await widget.api.get('/setup/status') as Map<String, dynamic>;
      // the trial is the same bar the shop sees after setup: it must not vanish for the first hour
      try { lic = await widget.api.get('/license') as Map<String, dynamic>; } catch (_) {}
      if (!mounted) return;
      setState(() {
        pwdDone = !(s['ownerMustChangePassword'] as bool? ?? false);
        itemsCount = (s['itemsCount'] as int?) ?? 0;
        shopName.text = (s['shopName'] as String?) ?? '';
        shopDone = shopName.text.trim().isNotEmpty;
        loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _savePassword() async {
    if (newPw.text.length < 8) {
      toast(context, 'كلمة المرور قصيرة. اكتب 8 حروف أو أرقام على الأقل.', error: true);
      return;
    }
    if (newPw.text != newPw2.text) {
      toast(context, 'كلمتين المرور مش زي بعض. اكتبهم تاني بنفس الشكل.', error: true);
      return;
    }
    try {
      await widget.api.post('/auth/change-password', {'oldPassword': oldPw.text, 'newPassword': newPw.text});
      if (!mounted) return;
      setState(() => pwdDone = true);
      toast(context, 'اتحفظت كلمة المرور. خد بالك منها، دي اللي هتدخل بيها.');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _saveShop() async {
    if (shopName.text.trim().length < 2) {
      toast(context, 'اسم المحل قصير. اكتب الاسم زي ما تحب يطلع على الفاتورة.', error: true);
      return;
    }
    try {
      await widget.api.put('/setup/shop', {'shopName': shopName.text.trim(), 'shopAddress': shopAddr.text.trim(), 'shopPhone': shopPhone.text.trim()});
      if (!mounted) return;
      setState(() => shopDone = true);
      toast(context, 'اتحفظت بيانات المحل، وهتطلع على الفاتورة.');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _addItem() async {
    final n = itemName.text.trim();
    final p = parseMoney(itemPrice.text);
    if (n.isEmpty) {
      toast(context, 'اسم الصنف مطلوب. اكتب اسم زي «شيبسي كبير».', error: true);
      return;
    }
    if (p == null || p <= 0) {
      toast(context, 'سعر البيع غير صحيح. اكتب أرقام فقط مثل 10 أو 10.50.', error: true);
      return;
    }
    try {
      await widget.api.post('/items', {'name': n, 'pricePiasters': p});
      if (!mounted) return;
      setState(() {
        itemsCount += 1;
        itemName.clear();
        itemPrice.clear();
      });
      toast(context, 'اتضاف الصنف. زوّد غيره أو ابدأ البيع.');
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _finish() async {
    try {
      await widget.api.post('/setup/finish', {});
      widget.onDone();
    } on ApiError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Widget _step(int n, String title, String hint, List<Widget> body, {required bool done}) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CircleAvatar(radius: 14, backgroundColor: done ? Brand.money : cs.primary,
              child: done ? const Icon(Icons.check, size: 16, color: Colors.white) : Text('$n', style: const TextStyle(color: Colors.white, fontSize: 13))),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
          ]),
          const SizedBox(height: 6),
          Text(hint, style: TextStyle(fontSize: 13, color: cs.onSurface.withValues(alpha: 0.85))),
          const SizedBox(height: 12),
          ...body,
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = pwdDone && shopDone && itemsCount > 0;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: loading
                  ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const SizedBox(height: 8),
                      const Text('إعداد المحل', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      const Text('ثلاث خطوات صغيرة، وبعدها تقدر تبيع على طول.', style: TextStyle(fontSize: 14)),
                      if (licenseBannerText(lic).isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(key: const Key('setupTrial'),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: Colors.amber.shade100, borderRadius: BorderRadius.circular(8)),
                          child: Text(licenseBannerText(lic), style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w600))),
                      ],
                      const SizedBox(height: 16),
                      _step(1, 'كلمة مرور صاحب المحل', pwdDone ? 'اتغيرت كلمة المرور الافتراضية. تمام.' : 'كلمة المرور الافتراضية أي حد يعرفها، فاختار واحدة من عندك.', [
                        if (!pwdDone) ...[
                          TextField(key: const Key('setupOldPw'), controller: oldPw, obscureText: true,
                            decoration: const InputDecoration(labelText: 'كلمة المرور الحالية', hintText: 'الافتراضية اللي جت مع البرنامج، لو لسه ما غيرتهاش')),
                          const SizedBox(height: 8),
                          TextField(key: const Key('setupNewPw'), controller: newPw, obscureText: true,
                            decoration: const InputDecoration(labelText: 'كلمة المرور الجديدة', hintText: '8 حروف أو أرقام على الأقل')),
                          const SizedBox(height: 8),
                          TextField(key: const Key('setupNewPw2'), controller: newPw2, obscureText: true,
                            decoration: const InputDecoration(labelText: 'اكتبها تاني')),
                          const SizedBox(height: 10),
                          Align(alignment: AlignmentDirectional.centerStart,
                            child: FilledButton(key: const Key('setupSavePw'), onPressed: _savePassword, child: const Text('احفظ كلمة المرور'))),
                        ],
                      ], done: pwdDone),
                      _step(2, 'بيانات المحل', 'الاسم بيطلع على الفاتورة والتقارير. العنوان والتليفون اختياريين.', [
                        TextField(key: const Key('setupShopName'), controller: shopName,
                          decoration: const InputDecoration(labelText: 'اسم المحل', hintText: 'المروه لايت')),
                        const SizedBox(height: 8),
                        TextField(key: const Key('setupShopAddr'), controller: shopAddr,
                          decoration: const InputDecoration(labelText: 'العنوان (اختياري)', hintText: 'ملوي - المنيا')),
                        const SizedBox(height: 8),
                        TextField(key: const Key('setupShopPhone'), controller: shopPhone, keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(labelText: 'تليفون المحل (اختياري)')),
                        const SizedBox(height: 10),
                        Align(alignment: AlignmentDirectional.centerStart,
                          child: FilledButton(key: const Key('setupSaveShop'), onPressed: _saveShop, child: const Text('احفظ بيانات المحل'))),
                      ], done: shopDone),
                      _step(3, 'أول الأصناف', itemsCount > 0 ? 'في $itemsCount صنف جاهز للبيع.' : 'برنامج من غير أصناف مش ممكن تبيع بيه. أضف صنف واحد على الأقل، أو استورد ملف الأصناف بعد كده من شاشة الأصناف.', [
                        TextField(key: const Key('setupItemName'), controller: itemName,
                          decoration: const InputDecoration(labelText: 'اسم الصنف', hintText: 'شيبسي كبير')),
                        const SizedBox(height: 8),
                        TextField(key: const Key('setupItemPrice'), controller: itemPrice, keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'سعر البيع', hintText: '10.00')),
                        const SizedBox(height: 10),
                        Align(alignment: AlignmentDirectional.centerStart,
                          child: OutlinedButton.icon(key: const Key('setupAddItem'), onPressed: _addItem,
                            icon: const Icon(Icons.add), label: const Text('أضف الصنف'))),
                      ], done: itemsCount > 0),
                      const SizedBox(height: 4),
                      FilledButton(
                        key: const Key('setupFinish'),
                        onPressed: ready ? _finish : null,
                        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                        child: const Text('ابدأ البيع', style: TextStyle(fontSize: 18)),
                      ),
                      if (!ready) ...[
                        const SizedBox(height: 8),
                        Text(
                          !pwdDone ? 'لسه محتاج تحفظ كلمة مرور جديدة.' : !shopDone ? 'لسه محتاج تكتب اسم المحل.' : 'لسه محتاج تضيف صنف واحد على الأقل.',
                          textAlign: TextAlign.center, style: const TextStyle(fontSize: 13),
                        ),
                      ],
                      const SizedBox(height: 20),
                    ]),
            ),
          ),
        ),
      ),
    );
  }
}
