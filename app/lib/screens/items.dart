import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../api.dart';
import '../party_pick.dart';
import '../exporter.dart';
import '../images.dart';
import '../kayan.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';
import 'table.dart';
import 'price_bulk.dart';

final _noApi = Api('http://unused');

/// أنواع حركات كارت الصنف بالعربي (مشتركة بين الشاشة والتصدير عشان متختلفش)
const cardMoveTypes = {'RECEIVE': 'استلام', 'SALE': 'بيع', 'RETURN': 'مرتجع بيع', 'ADJUST': 'جرد/تسوية', 'WRITE_OFF': 'إعدام', 'PURCHASE': 'شراء', 'PURCHASE_RETURN': 'مرتجع شراء'};

String cardSaleSearchText(Map<String, dynamic> l) => 'فاتورة ${fmtInvNo(l['saleNumber'])} ${l['saleNumber']} ${l['seller'] ?? ''} ${l['customer'] ?? ''} ${fmtWhen(l['at'])}';
String cardMoveSearchText(Map<String, dynamic> m) => '${cardMoveTypes['${m['type']}'] ?? m['type']} ${m['note'] ?? ''} ${m['party'] ?? ''} ${fmtWhen(m['at'])}';
bool cardHit(String q, String s) => q.isEmpty || s.contains(q);

const cardExportHeaders = ['التاريخ', 'النوع', 'التفاصيل', 'الكمية', 'الإجمالي (جنيه)'];

/// كارت الصنف كصفوف تصدير: نفس الصفوف الظاهرة على الشاشة بعد الفترة والبحث (أحمد ٢١:٠٤)
List<List<String>> cardExportRows(Map<String, dynamic> c, {String q = ''}) {
  final w = '${c['item']['unitType']}' == 'WEIGHT';
  String money(dynamic v) => (((v as num?) ?? 0) / 100).toStringAsFixed(2);
  return [
    for (final l in (c['salesLines'] as List)) if (cardHit(q, cardSaleSearchText(l as Map<String, dynamic>)))
      [fmtWhen(l['at']), 'بيع', 'فاتورة ${fmtInvNo(l['saleNumber'])}${'${l['seller'] ?? ''}'.isNotEmpty ? ' - البائع: ${l['seller']}' : ''}', fmtQty(w, l['qty']), money(l['amountPiasters'])],
    for (final m in (c['moves'] as List)) if (cardHit(q, cardMoveSearchText(m as Map<String, dynamic>)))
      [fmtWhen(m['at']), '${cardMoveTypes['${m['type']}'] ?? m['type']}', '${m['note'] ?? ''}${m['note'] != null ? ' - ' : ''}الرصيد بعدها: ${fmtQty(w, m['balance'])}', fmtQty(w, m['qty']), ''],
  ];
}

class ItemsScreen extends StatefulWidget {
  const ItemsScreen({super.key, required this.api});
  final Api api;
  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen> {
  List<dynamic> items = [], cats = [];
  int? filterCat;
  /// Paired with the office: the catalogue is the office's, and every edit door
  /// here is closed with the owner's words (1068 v5, 1.2-1.4). Standalone Lite
  /// is untouched.
  bool paired = false;
  final q = TextEditingController();
  String shopName = '';
  String? logo;

  @override
  void initState() {
    super.initState();
    _load();
    widget.api.get('/settings').then((s) { if (mounted && s is Map) setState(() => shopName = '${s['brandName'] ?? s['shopName']}'); }).catchError((_) {});
    widget.api.get('/settings/logo').then((s) { if (mounted && s is Map) logo = s['data'] as String?; }).catchError((_) {});
    widget.api.get('/kayan/state').then((s) { if (mounted && s is Map && s['paired'] == true) setState(() => paired = true); }).catchError((_) {});
  }

  /// Every matching item: pages of 500 until a short page, so no row is cut off.
  Future<List<dynamic>?> _all() async {
    final base = 'q=${Uri.encodeComponent(q.text.trim())}${filterCat != null ? '&categoryId=$filterCat' : ''}';
    final out = <dynamic>[];
    for (var off = 0; off <= 200000; off += 500) {
      final r = await guard(context, () => widget.api.get('/items?limit=500&offset=$off&$base'));
      if (r == null) return out.isEmpty ? null : out;
      final page = r as List;
      out.addAll(page);
      if (page.length < 500) break;
    }
    return out;
  }

  Future<void> _load() async {
    final r = await _all();
    final c = await guard(context, () => widget.api.get('/categories'));
    if (!mounted) return;
    setState(() {
      if (r != null) items = r;
      if (c != null) cats = c as List;
      if (filterCat != null && !cats.any((x) => x['id'] == filterCat)) filterCat = null;
    });
  }

  Future<void> _cats() async {
    await showDialog(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: const Text('التصنيفات'),
      content: SizedBox(width: 320, child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final c in cats)
          ListTile(title: Text(c['name']), trailing: IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'حذف (الأصناف تفضل من غير تصنيف)', onPressed: () async {
            final r = await guard(context, () => widget.api.delete('/categories/${c['id']}'));
            if (r != null) { await _load(); setD(() {}); }
          })),
        TextButton.icon(onPressed: () async {
          final n = await ask(context, 'تصنيف جديد', label: 'الاسم');
          if (n == null) return;
          final r = await guard(context, () => widget.api.post('/categories', {'name': n}));
          if (r != null) { await _load(); setD(() {}); }
        }, icon: const Icon(Icons.add), label: const Text('تصنيف جديد')),
      ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم'))],
    )));
  }

  /// شرائح سعر الكمية: من ١٢ قطعة بسعر، ومن ٢٤ بسعر أقل. القايمة الفاضية = السعر العادي.
  Future<void> _editTiers(Map<String, dynamic> it) async {
    final rows = <List<TextEditingController>>[
      for (final t in ((it['priceTiers'] as List?) ?? const []))
        [TextEditingController(text: '${t['minQty']}'), TextEditingController(text: fmtMoney(t['pricePiasters'] as int).replaceAll(',', ''))],
    ];
    String? err;
    final ok = await showDialog<bool>(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      scrollable: true,
      title: Text('شرائح سعر الكمية — ${it['name']}'),
      content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('الكمية اللي توصلها الشريحة بتبيع بالسعر ده بدل سعر الرف. سيبها فاضية لو الصنف مالوش شرائح.'),
        const SizedBox(height: 8),
        for (var n = 0; n < rows.length; n++)
          Row(children: [
            Expanded(child: TextField(key: Key('tierQty-$n'), controller: rows[n][0], keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'من كمية'))),
            const SizedBox(width: 8),
            Expanded(child: TextField(key: Key('tierPrice-$n'), controller: rows[n][1], keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'سعر القطعة'))),
            IconButton(key: Key('tierDel-$n'), icon: const Icon(Icons.close), onPressed: () => setD(() => rows.removeAt(n))),
          ]),
        if (err != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(err!, style: TextStyle(color: Theme.of(ctx).colorScheme.error))),
        Align(alignment: Alignment.centerRight, child: TextButton.icon(key: const Key('tierAdd'), icon: const Icon(Icons.add),
          label: const Text('شريحة'), onPressed: () => setD(() => rows.add([TextEditingController(), TextEditingController()])))),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('tierSave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ'))],
    )));
    if (ok != true || !mounted) return;
    final tiers = <Map<String, int>>[];
    for (var n = 0; n < rows.length; n++) {
      if (rows[n][0].text.trim().isEmpty && rows[n][1].text.trim().isEmpty) continue;
      final q = int.tryParse(rows[n][0].text.trim()), pr = parseMoney(rows[n][1].text.trim());
      if (q == null || pr == null) { toast(context, 'شريحة رقم ${n + 1}: اكتب الكمية والسعر بالأرقام. سيب الشريحة فاضية لو مش عايزها.', error: true); return; }
      tiers.add({'minQty': q, 'pricePiasters': pr});
    }
    final r = await guard(context, () => widget.api.put('/items/${it['id']}/tiers', {'tiers': tiers}));
    if (r != null) { toast(context, tiers.isEmpty ? 'اتشالت شرائح الكمية: الصنف رجع لسعره العادي.' : 'اتحفظت شرائح الكمية.'); await _load(); }
  }

  /// The refusal a paired till shows instead of an edit form.
  Future<void> _refuse(String text) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('الأصناف في الوضع المتوصل'),
        content: Text(text),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم'))],
      ),
    );
  }

  Future<void> _edit([Map<String, dynamic>? it]) async {
    if (paired) return _refuse(it == null ? PairedText.addItem : PairedText.priceEdit);
    final name = TextEditingController(text: it?['name']), bc = TextEditingController(text: it?['barcode'] ?? ''),
        shelf = TextEditingController(text: it?['shelf'] ?? ''), scaleCode = TextEditingController(text: it?['scaleCode'] ?? ''),
        code = TextEditingController(text: it?['code'] ?? ''),
        price = TextEditingController(text: it == null ? '' : fmtMoney(it['pricePiasters']).replaceAll(',', '')),
        cost = TextEditingController(text: it == null ? '' : fmtMoney(it['costPiasters']).replaceAll(',', '')),
        ws = TextEditingController(text: it == null || (it['wholesalePricePiasters'] ?? 0) == 0 ? '' : fmtMoney(it['wholesalePricePiasters']).replaceAll(',', '')),
        min = TextEditingController(text: '${it?['minStock'] ?? 0}'),
        mSale = TextEditingController(text: it?['marginSalePct'] == null ? '' : '${it!['marginSalePct']}'),
        mWholesale = TextEditingController(text: it?['marginWholesalePct'] == null ? '' : '${it!['marginWholesalePct']}'),
        mInst = TextEditingController(text: it?['marginInstMonthlyPct'] == null ? '' : '${it!['marginInstMonthlyPct']}');
    // نسب الإعدادات كافتراضي: بتظهر كتلميح، وبتتعدل للصنف لوحده من غير ما تتغير في الإعدادات
    num setSale = 25, setWholesale = 15, setInst = 5;
    var setMonths = 6;
    if (widget.api.can('cost')) {
      final st = await guard(context, () => widget.api.get('/settings'));
      if (st is Map) {
        setSale = num.tryParse('${st['marginSalePct'] ?? 25}') ?? 25;
        setWholesale = num.tryParse('${st['marginWholesalePct'] ?? 15}') ?? 15;
        setInst = num.tryParse('${st['marginInstMonthlyPct'] ?? 5}') ?? 5;
        setMonths = int.tryParse('${st['instDefaultMonths'] ?? 6}') ?? 6;
      }
    }
    var weight = it?['unitType'] == 'WEIGHT';
    var expiry = it?['hasExpiry'] == true;
    int? cat = it?['categoryId'];
    int? supplier = it?['supplierId'];
    List<dynamic>? suppliers; // only for a user who may see suppliers; others leave the item's supplier untouched
    if (widget.api.can('purchase')) { final sr = await guard(context, () => widget.api.get('/parties?kind=SUPPLIER')); if (sr is List) suppliers = sr; }
    if (!mounted) return;
    // أي تغيير في التكلفة أو النسب بيعيد حساب الأسعار المعروضة، والقيم بتفضل قابلة للتعديل بالإيد
    int costNow() => parseMoney(cost.text.isEmpty ? '0' : cost.text) ?? 0;
    int saleNow() => priceFromCost(costNow(), _pctOf(mSale.text, setSale));
    int wsNow() => priceFromCost(costNow(), _pctOf(mWholesale.text, setWholesale));
    // سعر التقسيط على سعر البيع (الكاش) اللي في الخانة، مش على التكلفة
    int instNow() => instalmentPrice(parseMoney(price.text.isEmpty ? '0' : price.text) ?? 0, _pctOf(mInst.text, setInst), setMonths);
    // السعر اللي صاحب المحل كتبه بإيده مايتغيّرش لما يعدّل نسبة أو تكلفة: بيتحسب لوحده بس لو هو ما كتبش فيه.
    // الخطر اللي كان موجود: التعبئة البرمجية للخانة كانت بتتقرا كأنها كتابة من المستخدم (لأن الخانة بقت
    // مليانة)، فيتجمد سعر الجملة على أول رقم في التكلفة: تكلفة 500 بتتكتب 5 ثم 0 ثم 0، فيقف عند 5.75.
    // الحل: العلم بيتحدد من onChanged بتاع الخانة نفسها — ودي بتتنادى على كتابة المستخدم بس،
    // مش على تغيير الـcontroller من الكود.
    var priceTouched = false, wsTouched = false;
    void recalc([void Function()? refresh]) {
      final c = parseMoney(cost.text.isEmpty ? '0' : cost.text) ?? 0;
      if (!priceTouched) price.text = fmtMoney(priceFromCost(c, _pctOf(mSale.text, setSale))).replaceAll(',', '');
      if (!wsTouched) ws.text = fmtMoney(priceFromCost(c, _pctOf(mWholesale.text, setWholesale))).replaceAll(',', '');
      refresh?.call();
    }
    var units = <Map<String, dynamic>>[for (final u in (it?['units'] as List? ?? [])) Map<String, dynamic>.from(u as Map)];
    var unitsChanged = false;
    Uint8List? newPic; // picked, already shrunk
    var removePic = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
        title: Text(it == null ? 'صنف جديد' : 'تعديل صنف'),
        content: SizedBox(width: 340, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            if (newPic != null) ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(newPic!, width: 64, height: 64, fit: BoxFit.cover, key: const Key('picPreview')))
            else if (!removePic && it != null) ItemThumb(api: widget.api, itemId: it['id'], version: it['imageV'] as int?, size: 64)
            else ItemThumb(api: _noApi, itemId: 0, version: null, size: 64),
            const SizedBox(width: 12),
            Expanded(child: Wrap(spacing: 8, children: [
              OutlinedButton.icon(key: const Key('pickPic'), icon: const Icon(Icons.image), label: const Text('صورة الصنف'), onPressed: () async {
                try {
                  final raw = await pickImageBytes();
                  if (raw == null) return;
                  final small = await shrinkImage(raw);
                  setD(() { newPic = small; removePic = false; });
                } catch (_) {
                  if (ctx.mounted) toast(ctx, 'تعذر قراءة الصورة. اختار ملف PNG أو JPG سليم.', error: true);
                }
              }),
              if (newPic != null || (it?['imageV'] != null && !removePic)) TextButton(key: const Key('removePic'), onPressed: () => setD(() { newPic = null; removePic = true; }), child: const Text('شيل الصورة')),
            ])),
          ]),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'الاسم')),
          TextField(controller: bc, decoration: const InputDecoration(labelText: 'الباركود (اختياري - أي طول، حتى 4 أرقام)')),
          DropdownButtonFormField<int?>(
            initialValue: cat,
            decoration: const InputDecoration(labelText: 'التصنيف'),
            items: [const DropdownMenuItem<int?>(value: null, child: Text('بدون تصنيف')), for (final c in cats) DropdownMenuItem<int?>(value: c['id'] as int, child: Text(c['name']))],
            onChanged: (v) => setD(() => cat = v),
          ),
          if (suppliers != null) PartyPickField(
            key: const Key('supplierField'),
            label: 'المورد المعتاد',
            helper: 'بيظهر في قايمة طلب البضاعة.',
            parties: suppliers,
            value: suppliers.any((x) => x['id'] == supplier) ? supplier : null,
            kind: 'SUPPLIER', api: widget.api,
            onPick: (v) => setD(() => supplier = v),
          ),
          CheckboxListTile(
            key: const Key('expiryBox'),
            value: expiry,
            onChanged: (v) => setD(() => expiry = v ?? false),
            title: const Text('له تاريخ صلاحية'),
            subtitle: const Text('الاستلام هيطلب التاريخ، والبيع يطلع الأقرب انتهاء الأول.'),
          ),
          CheckboxListTile(
            key: const Key('weightBox'),
            value: weight,
            onChanged: it == null ? (v) => setD(() => weight = v ?? false) : null,
            title: const Text('بيع بالوزن (السعر للكيلو)'),
            subtitle: it == null ? null : const Text('مينفعش يتغير بعد الإضافة'),
          ),
          TextField(controller: price, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: weight ? 'سعر بيع الكيلو' : 'سعر البيع'),
            onChanged: (_) { priceTouched = true; setD(() {}); }), // تعديل السعر بإيدك بيغيّر سعر التقسيط المعروض فورًا
          if (it != null)
            Align(alignment: Alignment.centerRight, child: OutlinedButton.icon(
              key: const Key('editTiers'), icon: const Icon(Icons.stairs_outlined), label: const Text('شرائح سعر الكمية'),
              onPressed: () => _editTiers(it),
            )),
          TextField(key: const Key('wholesaleField'), controller: ws, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: weight ? 'سعر الكيلو للجملة (اختياري)' : 'سعر الجملة (اختياري)',
              helperText: 'بتتحسب لوحدها من التكلفة × نسبة الجملة. لو كتبت فيها بإيدك، البرنامج مابيغيّرهاش. سيبها فاضية لو الصنف مالوش سعر جملة: البيع بالجملة يرجع لسعر القطاعي.'),
            // كتابة المستخدم بإيده — حتى لو مسح الخانة — بتوقف الحساب التلقائي. التعبئة من الكود مش بتوصل هنا.
            onChanged: (_) => setD(() => wsTouched = true)),
          if (!weight) ListTile(
            key: const Key('unitsTile'),
            contentPadding: EdgeInsets.zero,
            title: const Text('وحدات بيع تانية (كرتونة، دستة...)'),
            subtitle: Text(units.isEmpty ? 'مفيش. الصنف بيتباع بالقطعة.' : [for (final u in units) '${u['name']} = ${u['factor']} قطعة بـ ${fmtMoney(u['pricePiasters'])}'].join('\n')),
            trailing: TextButton(key: const Key('editUnits'), onPressed: () async {
              final r = await _unitsDialog(units);
              if (r != null) setD(() { units = r; unitsChanged = true; });
            }, child: const Text('تعديل')),
          ),
          TextField(controller: cost, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: weight ? 'تكلفة الكيلو' : 'سعر التكلفة', helperText: 'أول ما تكتبها، البرنامج بيحسب سعر البيع والجملة والتقسيط من النسب.'),
            onChanged: (_) { priceTouched = false; recalc(() => setD(() {})); }),
          if (widget.api.can('cost')) ...[
            const SizedBox(height: 10),
            Container(key: const Key('marginBox'), padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(8)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('الأسعار من التكلفة', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(child: TextField(key: const Key('marginSale'), controller: mSale, keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'بيع %', hintText: '$setSale', isDense: true), onChanged: (_) => recalc(() => setD(() {})))),
                  const SizedBox(width: 6),
                  Expanded(child: TextField(key: const Key('marginWholesale'), controller: mWholesale, keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'جملة %', hintText: '$setWholesale', isDense: true), onChanged: (_) => recalc(() => setD(() {})))),
                  const SizedBox(width: 6),
                  Expanded(child: TextField(key: const Key('marginInst'), controller: mInst, keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'تقسيط %', hintText: '$setInst', isDense: true), onChanged: (_) => recalc(() => setD(() {})))),
                ]),
                const SizedBox(height: 6),
                Text('سعر البيع: ${fmtMoney(saleNow())}', key: const Key('autoSalePrice')),
                Text('سعر الجملة: ${fmtMoney(wsNow())}', key: const Key('autoWholesalePrice')),
                Text('سعر التقسيط ($setMonths شهور): ${fmtMoney(instNow())}', key: const Key('instPricePreview'), style: const TextStyle(fontWeight: FontWeight.bold)),
              ])),
          ],
          TextField(controller: min, decoration: InputDecoration(labelText: weight ? 'حد الطلب (جرام)' : 'حد الطلب (تنبيه نقص)')),
          TextField(key: const Key('shelfField'), controller: shelf, decoration: const InputDecoration(labelText: 'المكان (رف / درج - اختياري)')),
          // The code is what matches this item to the office's item when it has
          // no barcode, so a sale can be booked there without a hand mapping.
          TextField(key: const Key('itemCodeField'), controller: code, textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'كود الصنف (اختياري)', hintText: 'نفس الكود اللي في المروه، لو الصنف مش عليه باركود')),
          if (weight) ...[const SizedBox(height: 8), TextField(key: const Key('scaleCodeField'), controller: scaleCode, keyboardType: TextInputType.number, textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'كود الميزان (اختياري)', hintText: 'الأرقام اللي الميزان بيطبعها للصنف ده'))],
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      )),
    );
    if (ok != true || !mounted) return;
    final p = parseMoney(price.text), c = parseMoney(cost.text.isEmpty ? '0' : cost.text);
    if (p == null || c == null) { toast(context, 'السعر غير صحيح. اكتب أرقام فقط مثل 25 أو 25.50.', error: true); return; }
    final wsPrice = ws.text.trim().isEmpty ? 0 : parseMoney(ws.text);
    if (wsPrice == null) { toast(context, 'سعر الجملة غير صحيح. اكتب أرقام فقط مثل 18 أو 18.50، أو سيبها فاضية.', error: true); return; }
    final body = {'name': name.text, 'code': code.text.trim(), 'barcode': bc.text.trim(), 'pricePiasters': p, 'costPiasters': c, 'wholesalePricePiasters': wsPrice, 'minStock': int.tryParse(min.text) ?? 0,
      'hasExpiry': expiry, 'categoryId': cat, 'shelf': shelf.text.trim(), if (suppliers != null) 'supplierId': supplier, if (weight) 'scaleCode': scaleCode.text.trim(), if (it == null) 'unitType': weight ? 'WEIGHT' : 'PIECE',
      // النسب اللي الصنف اتعمل بيها؛ فاضية = ياخد نسبة الإعدادات
      // مصدر السعر: محسوب من النسبة (AUTO) أو محدد بإيد (MANUAL). أي تعديل يدوي على السعر يخليه MANUAL.
      'priceSource': priceTouched ? 'MANUAL' : '${it?['priceSource'] ?? 'AUTO'}',
      if (widget.api.can('cost')) ...{
        'marginSalePct': mSale.text.trim().isEmpty ? null : int.tryParse(mSale.text.trim()),
        'marginWholesalePct': mWholesale.text.trim().isEmpty ? null : int.tryParse(mWholesale.text.trim()),
        'marginInstMonthlyPct': mInst.text.trim().isEmpty ? null : int.tryParse(mInst.text.trim()),
      }};
    final r = await guard(context, () => it == null ? widget.api.post('/items', body) : widget.api.put('/items/${it['id']}', body));
    if (r != null) {
      final id = (it?['id'] ?? (r as Map)['id']) as int;
      if (newPic != null) {
        await guard(context, () => widget.api.put('/items/$id/image', {'data': base64Encode(newPic!)}));
      } else if (removePic && it?['imageV'] != null) {
        await guard(context, () => widget.api.delete('/items/$id/image'));
      }
      if (unitsChanged && !weight) {
        await guard(context, () => widget.api.put('/items/$id/units', {'units': [for (final u in units) {'name': u['name'], 'factor': u['factor'], 'pricePiasters': u['pricePiasters'], if ((u['barcode'] ?? '') != '') 'barcode': u['barcode']}]}));
      }
      widget.api.images.forget(id);
      _load();
    }
  }

  /// Small editor for extra selling units. Each: name, how many pieces inside, price, optional barcode.
  Future<List<Map<String, dynamic>>?> _unitsDialog(List<Map<String, dynamic>> start) async {
    final rows = [for (final u in start) {'n': TextEditingController(text: u['name']), 'f': TextEditingController(text: '${u['factor']}'), 'p': TextEditingController(text: fmtMoney(u['pricePiasters']).replaceAll(',', '')), 'b': TextEditingController(text: u['barcode'] ?? '')}];
    List<Map<String, dynamic>>? out;
    await showDialog(context: context, builder: (_) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true, 
      title: const Text('وحدات البيع'),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('مثال: كرتونة = 12 قطعة بسعر 54. المخزون بيفضل بالقطعة.', style: TextStyle(fontSize: 12)),
        for (var k = 0; k < rows.length; k++) Row(children: [
          Expanded(flex: 3, child: TextField(controller: rows[k]['n'], decoration: const InputDecoration(labelText: 'الاسم'))),
          const SizedBox(width: 6),
          Expanded(flex: 2, child: TextField(controller: rows[k]['f'], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'عدد القطع'))),
          const SizedBox(width: 6),
          Expanded(flex: 2, child: TextField(controller: rows[k]['p'], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'السعر'))),
          const SizedBox(width: 6),
          Expanded(flex: 3, child: TextField(controller: rows[k]['b'], decoration: const InputDecoration(labelText: 'باركود (اختياري)'))),
          IconButton(tooltip: 'شيل', icon: const Icon(Icons.delete_outline), onPressed: () => setD(() => rows.removeAt(k))),
        ]),
        TextButton.icon(key: const Key('addUnit'), onPressed: () => setD(() => rows.add({'n': TextEditingController(), 'f': TextEditingController(), 'p': TextEditingController(), 'b': TextEditingController()})), icon: const Icon(Icons.add), label: const Text('وحدة جديدة')),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(key: const Key('unitsOk'), onPressed: () {
          final res = <Map<String, dynamic>>[];
          for (final r in rows) {
            final f = int.tryParse(r['f']!.text.trim()), p = parseMoney(r['p']!.text);
            if (r['n']!.text.trim().isEmpty || f == null || f < 2 || p == null || p <= 0) {
              toast(ctx, 'كمّل بيانات كل وحدة: الاسم، وعدد القطع (2 أو أكتر)، والسعر.', error: true);
              return;
            }
            res.add({'name': r['n']!.text.trim(), 'factor': f, 'pricePiasters': p, 'barcode': r['b']!.text.trim()});
          }
          out = res;
          Navigator.pop(ctx);
        }, child: const Text('تم')),
      ],
    )));
    return out;
  }

  Future<void> _label(Map<String, dynamic> it) async {
    final pp = await PrintPrefs.load();
    if (!mounted) return;
    final n = await showDialog<String>(context: context, builder: (ctx) {
      final c = TextEditingController(text: '${pp.labelCopies}'); // last count used, so a shelf is not retyped
      return AlertDialog(scrollable: true,
        title: Text('ملصق باركود - ${it['name']}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('الملصق فيه: الاسم «${it['name']}» والسعر ${fmtMoney(it['pricePiasters'])} والباركود تحتهم.', key: const Key('labelPreview')),
          const SizedBox(height: 12),
          TextField(key: const Key('labelCopies'), controller: c, autofocus: true, keyboardType: TextInputType.number,
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold), textAlign: TextAlign.center,
            decoration: const InputDecoration(labelText: 'عدد النسخ المطبوعة من نفس الملصق')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [for (final q in [1, 6, 12, 24, 48]) ActionChip(key: Key('copies-$q'), label: Text('$q'), onPressed: () => c.text = '$q')]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton.icon(key: const Key('labelPrint'), onPressed: () => Navigator.pop(ctx, c.text), icon: const Icon(Icons.print), label: const Text('اطبع')),
        ],
      );
    });
    final copies = int.tryParse(n ?? '');
    if (copies == null || copies < 1 || copies > 500) {
      if (n != null && mounted) toast(context, 'العدد غير صحيح. اكتب رقم من 1 إلى 500.', error: true);
      return;
    }
    pp.labelCopies = copies; await pp.save();
    var code = (it['barcode'] as String?) ?? '';
    if (code.isEmpty) {
      // الصنف ملوش باركود: السيرفر بيديه كود قصير (6 أرقام افتراضياً) ويحفظه على الصنف، عشان يمسح في الكاشير على طول
      final r = await guard(context, () => widget.api.post('/items/${it['id']}/label-code'));
      if (r is! Map || !mounted) return;
      code = '${r['barcode'] ?? ''}';
      if (code.isEmpty) { toast(context, 'مقدرناش نجهّز باركود للملصق. جرّب تاني.', error: true); return; }
      _load();
    }
    try {
      await printLabels([LabelItem(it['name'], code, it['pricePiasters'], copies)], prefs: pp);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متصلة وجرّب تاني.', error: true);
    }
  }

  /// Item card: every movement with running balance, each sale with who sold it.
  Future<void> _card(Map<String, dynamic> it) async {
    var c = await guard(context, () => widget.api.get('/items/${it['id']}/card'));
    if (c == null || !mounted) return;
    // سجل تغييرات السعر: التلقائي (بعد استلام) واليدوي، عشان صاحب المحل يشوف مين غيّر السعر وليه
    List<dynamic> priceLog = const [];
    if (widget.api.can('cost')) {
      final pl = await guard(context, () => widget.api.get('/items/${it['id']}/price-log'));
      if (pl is List) priceLog = pl;
    }
    if (!mounted) return;
    final w = '${c['item']['unitType']}' == 'WEIGHT';
    const types = cardMoveTypes;
    var q = '';
    final fromC = TextEditingController(text: '${c['from']}'), toC = TextEditingController(text: '${c['to']}');
    await showDialog(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      // فلترة بالتاريخ من-إلى: الكارت نفسه يتجلب من السيرفر بالفترة الجديدة (أحمد ٢١:٠٢)
      Future<void> refetch() async {
        final nc = await guard(ctx, () => widget.api.get('/items/${it['id']}/card?from=${Uri.encodeComponent(fromC.text.trim())}&to=${Uri.encodeComponent(toC.text.trim())}'));
        if (nc != null) setS(() => c = nc);
      }
      // بحث كارت الصنف: برقم الفاتورة، اسم البائع، نوع الحركة، الملاحظة أو التاريخ
      final sales = [for (final l in (c['salesLines'] as List)) if (cardHit(q, cardSaleSearchText(l))) l];
      final moves = [for (final m in (c['moves'] as List)) if (cardHit(q, cardMoveSearchText(m))) m];
      // تصدير الكارت بيحترم الفترة والبحث الظاهرين على الشاشة (أحمد ٢١:٠٤)
      Future<void> exportCard(bool asPdf) async {
        final rows = cardExportRows(c, q: q);
        final name = 'كارت-${c['item']['name']}-من-${c['from']}-إلى-${c['to']}';
        if (asPdf) {
          final bytes = await buildTablePdf(shop: shopName, logo: decodeLogo(logo), title: 'كارت الصنف: ${c['item']['name']}', period: 'من ${c['from']} إلى ${c['to']}', headers: cardExportHeaders, rows: rows);
          if (ctx.mounted) await saveExportFile(ctx, title: 'حفظ كارت الصنف PDF', fileName: '$name.pdf', bytes: bytes, ext: 'pdf', saved: 'اتحفظ كارت الصنف.');
        } else {
          if (ctx.mounted) await saveExportFile(ctx, title: 'حفظ كارت الصنف إكسل', fileName: '$name.xlsx', bytes: buildXlsx(sheetName: 'كارت الصنف', headers: cardExportHeaders, rows: rows), ext: 'xlsx', saved: 'اتحفظ كارت الصنف. افتحه بالإكسل.');
        }
      }
      // ألوان واضحة في الفاتح والغامق: أخضر للبيع، أزرق للشراء (أحمد ٢١:٠٢)
      final dark = Theme.of(ctx).brightness == Brightness.dark;
      final saleC = dark ? Colors.green.shade300 : Colors.green.shade800;
      final buyC = dark ? Colors.lightBlue.shade200 : Colors.blue.shade800;
      Color moveC(String t) => (t == 'SALE' || t == 'RETURN') ? saleC : (t == 'PURCHASE' || t == 'PURCHASE_RETURN' || t == 'RECEIVE') ? buyC : (dark ? Colors.grey.shade400 : Colors.grey.shade700);
      Widget dot(Color c, String label) => Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.circle, size: 10, color: c), const SizedBox(width: 4), Text(label, style: TextStyle(fontSize: 12, color: c))]);
      return AlertDialog(scrollable: true,
        title: Text('كارت الصنف: ${c['item']['name']}'),
        // كارت أكبر وخط أوضح (أحمد ٢١:٠٢)
        content: SizedBox(width: 820, height: 620, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('الرصيد الحالي: ${fmtQty(w, c['item']['stock'])}${c['item']['shelf'] != null ? '  -  ${c['item']['shelf']}' : ''}  -  الفترة: ${c['from']} إلى ${c['to']}', key: const Key('cardHead'), style: const TextStyle(fontSize: 16)),
          Text('اتباع: ${fmtQty(w, c['totals']['soldQty'])} بـ ${fmtMoney(c['totals']['salesPiasters'])}  -  اتشرى: ${fmtQty(w, c['totals']['purchasedQty'])}', style: const TextStyle(fontSize: 16)),
          if (widget.api.can('cost') && c['item']['costPiasters'] != null)
            Text('متوسط التكلفة: ${fmtMoney(c['item']['costPiasters'])}${w ? ' للكيلو' : ''}', key: const Key('cardAvgCost'), style: const TextStyle(fontSize: 16)),
          if (widget.api.can('cost')) Text('الربح في الفترة: ${fmtMoney(c['totals']['profitPiasters'])}', style: const TextStyle(fontSize: 16)),
          // آخر تغييرات السعر: التلقائي بعد الاستلام واليدوي، وكل واحد بسببه
          if (priceLog.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('آخر تغييرات السعر', key: const Key('cardPriceLog'), style: const TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final p in priceLog.take(8)) Padding(padding: const EdgeInsetsDirectional.only(end: 14),
                child: Text('${fmtMoney(p['oldPiasters'])} ← ${fmtMoney(p['newPiasters'])} · ${p['source'] == 'AUTO' ? 'تلقائي' : p['source'] == 'BULK' ? 'تعديل جماعي' : 'بالإيد'}${(p['note'] ?? '') != '' ? ' · ${p['note']}' : ''} · ${fmtWhen(p['at'])}',
                  key: Key('priceLog-${p['id']}'), style: TextStyle(fontSize: 12, color: mutedText(context)))),
            ])),
          ],
          Row(children: [
            // التواريخ بتتختار من التقويم، مش كتابة بإيد — والفلتر بيطبّق على طول
            SizedBox(width: 150, child: OutlinedButton.icon(key: const Key('cardFrom'),
              icon: const Icon(Icons.event, size: 16),
              label: Text(fromC.text.isEmpty ? 'من تاريخ' : fromC.text, style: const TextStyle(fontSize: 13)),
              onPressed: () async {
                final now = DateTime.now();
                final start = DateTime.tryParse(fromC.text) ?? now.subtract(const Duration(days: 30));
                final d = await showDatePicker(context: context, initialDate: start, firstDate: DateTime(2020), lastDate: now.add(const Duration(days: 1)));
                if (d == null) return;
                fromC.text = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
                setS(() {});
                refetch();
              })),
            const SizedBox(width: 8),
            SizedBox(width: 150, child: OutlinedButton.icon(key: const Key('cardTo'),
              icon: const Icon(Icons.event, size: 16),
              label: Text(toC.text.isEmpty ? 'لحد تاريخ' : toC.text, style: const TextStyle(fontSize: 13)),
              onPressed: () async {
                final now = DateTime.now();
                final start = DateTime.tryParse(toC.text) ?? now;
                final d = await showDatePicker(context: context, initialDate: start, firstDate: DateTime(2020), lastDate: now.add(const Duration(days: 1)));
                if (d == null) return;
                toC.text = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
                setS(() {});
                refetch();
              })),
            const SizedBox(width: 8),
            OutlinedButton(key: const Key('cardApplyDates'), onPressed: refetch, child: const Text('عرض')),
            const SizedBox(width: 12),
            Expanded(child: TextField(key: const Key('cardSearch'), autofocus: true, onChanged: (v) => setS(() => q = v.trim()),
              decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: 'ابحث: رقم فاتورة، بائع، عميل، مورد، نوع حركة...'))),
          ]),
          Padding(padding: const EdgeInsets.only(top: 4), child: Row(key: const Key('cardLegend'), children: [dot(saleC, 'بيع'), const SizedBox(width: 16), dot(buyC, 'شراء واستلام'), const SizedBox(width: 16), dot(dark ? Colors.grey.shade400 : Colors.grey.shade700, 'جرد وتسويات')])),
          const Divider(),
          Expanded(child: ListView(children: [
            if (sales.isEmpty && moves.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('مفيش حاجة في الكارت تطابق البحث ده. جرّب كلمة تانية.', key: Key('cardNoResults'))),
            for (final l in sales) ListTile(dense: true, key: Key('cardSale-${l['saleNumber']}'),
              leading: Icon(Icons.point_of_sale, size: 20, color: saleC),
              title: Text('فاتورة ${fmtInvNo(l['saleNumber'])}  -  ${fmtQty(w, l['qty'])}  -  ${fmtMoney(l['amountPiasters'])}', style: TextStyle(color: saleC, fontSize: 16)),
              subtitle: Text('${fmtWhen(l['at'])}${'${l['seller']}'.isNotEmpty ? '  -  البائع: ${l['seller']}' : ''}', style: const TextStyle(fontSize: 14))),
            for (final m in moves) ListTile(dense: true,
              leading: Icon(Icons.swap_vert, size: 20, color: moveC('${m['type']}')),
              title: Text('${types['${m['type']}'] ?? m['type']}  -  ${fmtQty(w, m['qty'])}  -  الرصيد بعدها: ${fmtQty(w, m['balance'])}', style: TextStyle(color: moveC('${m['type']}'), fontSize: 16)),
              subtitle: Text('${fmtWhen(m['at'])}${m['note'] != null ? '  -  ${m['note']}' : ''}', style: const TextStyle(fontSize: 14))),
          ])),
        ])),
        actions: [
          TextButton.icon(key: const Key('cardExportExcel'), onPressed: (sales.isEmpty && moves.isEmpty) ? null : () => exportCard(false), icon: const Icon(Icons.table_view, size: 18), label: const Text('إكسل')),
          TextButton.icon(key: const Key('cardExportPdf'), onPressed: (sales.isEmpty && moves.isEmpty) ? null : () => exportCard(true), icon: const Icon(Icons.picture_as_pdf_outlined, size: 18), label: const Text('PDF')),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
        ],
      );
    }));
  }

  Future<void> _delete(Map<String, dynamic> it) async {
    if (paired) return _refuse(PairedText.removeItem);
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('حذف «${it['name']}»؟'),
      content: const Text('الحذف بينفع بس لصنف ملهوش أي حركة (بيع، شراء، جرد). اللي عليه حركة يتوقف بدل ما يتحذف.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(key: const Key('deleteConfirm'), style: FilledButton.styleFrom(backgroundColor: Colors.red), onPressed: () => Navigator.pop(ctx, true), child: const Text('احذف'))],
    ));
    if (ok != true || !mounted) return;
    final r = await guard(context, () => widget.api.delete('/items/${it['id']}'));
    if (r != null) { toast(context, 'اتحذف الصنف.'); _load(); }
  }

  static const _headers = ['الاسم', 'الباركود', 'التصنيف', 'سعر البيع', 'التكلفة', 'الرصيد', 'حد الطلب', 'الوحدة', 'المكان'];

  Future<void> _saveCsv(String csv, String fileName) async {
    try {
      final bytes = utf8.encode(csv);
      final path = await FilePicker.platform.saveFile(dialogTitle: 'حفظ ملف الأصناف', fileName: fileName, bytes: kIsWeb ? bytes : null, type: FileType.custom, allowedExtensions: ['csv']);
      if (path != null && !kIsWeb) await File(path).writeAsBytes(bytes);
      if (path != null && mounted) toast(context, 'اتحفظ الملف. افتحه بالإكسل.');
    } catch (_) {
      if (mounted) toast(context, 'تعذر حفظ الملف. اختار مكان تاني وجرّب تاني.', error: true);
    }
  }

  Future<void> _export() async {
    final r = await guard(context, () => widget.api.get('/items/export'));
    if (r == null || !mounted) return;
    await _saveCsv('${(r as Map)['csv']}', 'الأصناف.csv');
    if (mounted) toast(context, 'اتصدّر ${r['count']} صنف.');
  }

  /// تصدير إكسل/PDF للأصناف المعروضة على الشاشة (البحث والتصنيف بيتحسبوا) - أحمد ٢١:٠٤
  List<String> get _sheetHeaders => ['الاسم', 'الباركود', 'التصنيف', 'الوحدة', 'الرصيد', 'سعر البيع (جنيه)', if (widget.api.can('cost')) 'التكلفة (جنيه)', 'حد الطلب', 'المكان'];

  List<List<String>> _sheetRows() => [for (final i in items) [
        '${i['name']}',
        '${i['barcode'] ?? ''}',
        '${i['category']?['name'] ?? ''}',
        i['unitType'] == 'WEIGHT' ? 'كجم' : 'قطعة',
        fmtQty(i['unitType'] == 'WEIGHT', i['stock']),
        (((i['pricePiasters'] as num?) ?? 0) / 100).toStringAsFixed(2),
        if (widget.api.can('cost')) (((i['costPiasters'] as num?) ?? 0) / 100).toStringAsFixed(2),
        '${i['reorderLevel'] ?? ''}',
        '${i['shelf'] ?? ''}',
      ]];

  Future<void> _exportSheet(bool asPdf) async {
    if (asPdf) {
      final bytes = await buildTablePdf(shop: shopName, logo: decodeLogo(logo), title: 'الأصناف', period: 'الآن', headers: _sheetHeaders, rows: _sheetRows());
      if (mounted) await saveExportFile(context, title: 'حفظ الأصناف PDF', fileName: 'الأصناف.pdf', bytes: bytes, ext: 'pdf', saved: 'اتحفظ ملف الأصناف.');
    } else {
      await saveExportFile(context, title: 'حفظ الأصناف إكسل', fileName: 'الأصناف.xlsx', bytes: buildXlsx(sheetName: 'الأصناف', headers: _sheetHeaders, rows: _sheetRows()), ext: 'xlsx', saved: 'اتحفظ ملف الأصناف. افتحه بالإكسل.');
    }
  }

  Future<void> _template() => _saveCsv(
    '${_headers.join(',')}\nكرتونة شاي,6221001,مشروبات,25.00,20.00,12,6,قطعة,رف 1\nلبن,6221002,ألبان,18.50,15.00,,10,قطعة,تلاجة\n',
    'قالب-الأصناف.csv');

  /// Pick a CSV, preview every row as جديد / تحديث / خطأ, then import in one go.
  Future<void> _import() async {
    if (paired) return _refuse(PairedText.addItem);
    String? csv;
    try {
      final f = await FilePicker.platform.pickFiles(dialogTitle: 'اختار ملف الأصناف (CSV)', type: FileType.custom, allowedExtensions: ['csv', 'txt'], withData: true);
      final b = f?.files.firstOrNull?.bytes;
      if (b == null) return;
      csv = utf8.decode(b, allowMalformed: true);
    } catch (_) {
      if (mounted) toast(context, 'تعذر قراءة الملف. احفظه من إكسل بصيغة CSV UTF-8 وجرّب تاني.', error: true);
      return;
    }
    if (csv.trim().isEmpty) { toast(context, 'الملف فاضي. اختار ملف فيه أصناف.', error: true); return; }
    final pv = await guard(context, () => widget.api.post('/items/import/preview', {'csv': csv}));
    if (pv == null || !mounted) return;
    final rows = (pv as Map)['rows'] as List, sum = pv['summary'] as Map;
    final usable = (sum['new'] as int) + (sum['update'] as int);
    var saveErrors = false;
    final go = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(scrollable: true,
      title: const Text('معاينة الاستيراد'),
      content: SizedBox(width: 620, height: 420, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('إجمالي ${sum['total']} سطر: جديد ${sum['new']}، تحديث ${sum['update']}، خطأ ${sum['error']}. مفيش حاجة اتخزنت لحد دلوقتي.',
          key: const Key('importSummary'), style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        CheckboxListTile(key: const Key('importSaveErrors'), value: saveErrors, dense: true, contentPadding: EdgeInsets.zero,
          onChanged: (v) => setD(() => saveErrors = v ?? false),
          title: const Text('احفظ الأسطر السليمة وسيب اللي فيها خطأ', style: TextStyle(fontSize: 13))),
        const Divider(),
        Expanded(child: ListView.builder(itemCount: rows.length, itemBuilder: (_, k) {
          final x = rows[k] as Map;
          final st = '${x['status']}';
          final label = st == 'NEW' ? 'جديد' : st == 'UPDATE' ? 'تحديث' : 'خطأ';
          final color = st == 'ERROR' ? Colors.red : st == 'NEW' ? Colors.green : Colors.orange;
          return ListTile(dense: true,
            key: Key('impRow-$k'),
            leading: Icon(st == 'ERROR' ? Icons.error_outline : st == 'NEW' ? Icons.add_circle_outline : Icons.sync, color: color, size: 18),
            title: Text('${x['name'] ?? ''}${x['barcode'] != null ? '  -  ${x['barcode']}' : ''}'),
            subtitle: Text(x['error'] != null ? '${x['error']}'
              : 'سطر ${x['row']}  -  ${label}${x['pricePiasters'] != null ? '  -  ${fmtMoney(x['pricePiasters'])}' : ''}${x['currentStock'] != null ? '  -  الرصيد الحالي ${x['currentStock']}' : ''}'),
          );
        })),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('importGo'), onPressed: usable == 0 ? null : () => Navigator.pop(ctx, true),
          child: Text('استيراد $usable صنف')),
      ],
    )));
    if (go != true || !mounted) return;
    final r = await guard(context, () => widget.api.post('/items/import/commit', {'csv': csv}));
    if (r == null || !mounted) return;
    final m = r as Map;
    final skipped = m['skipped'] as int;
    toast(context, 'الاستيراد خلص: ${m['created']} جديد و ${m['updated']} اتحدّث${skipped > 0 ? '، و $skipped سطر اتساب فيه خطأ' : ''}.');
    _load();
  }

  List<Widget> _itemCells(dynamic i, bool owner, bool edit, bool narrow) {
    final weight = i['unitType'] == 'WEIGHT';
    final stock = ((i['stock'] as num?) ?? 0).toInt();
    final min = ((i['minStock'] as num?) ?? 0).toInt();
    final out = stock <= 0, low = !out && stock <= min && min > 0;
    return [
      Row(children: [
        ItemThumb(api: widget.api, itemId: i['id'], version: i['imageV'] as int?),
        const SizedBox(width: 8),
        Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${i['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          Text('${i['barcode'] ?? 'بدون باركود'}${i['shelf'] != null ? ' - ${i['shelf']}' : ''}${i['category'] != null ? ' - ${i['category']['name']}' : ''}${i['priceChangedAt'] != null ? ' - آخر تغيير للسعر ${fmtWhen(i['priceChangedAt'])}' : ''}',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: mutedText(context))),
        ])),
      ]),
      // التكلفة قبل سعر البيع، زي ترتيب الأعمدة
      if (!narrow && widget.api.can('cost'))
        MoneyCell(i['costPiasters'] == null ? '—' : '${fmtMoney(i['costPiasters'])}${weight ? ' / كجم' : ''}'),
      if (!narrow && widget.api.can('cost'))
        MoneyCell('${fmtMoney(stockValueOf(i))}', key: Key('stockValue-${i['id']}')),
      // على الموبايل الأرقام بتتحط تحت بعض في خانة واحدة بدل أعمدة
      narrow
        ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            MoneyCell('${fmtMoney(i['pricePiasters'])}${weight ? ' / كجم' : ''}', bold: true),
            if (((i['wholesalePricePiasters'] as num?) ?? 0) > 0)
              Text('جملة ${fmtMoney(i['wholesalePricePiasters'])}', maxLines: 1, style: TextStyle(fontSize: 11, color: mutedText(context))),
            if (widget.api.can('cost') && i['costPiasters'] != null)
              Text('تكلفة ${fmtMoney(i['costPiasters'])}', maxLines: 1, style: TextStyle(fontSize: 11, color: mutedText(context))),
            Text('رصيد ${fmtQty(weight, stock)}', maxLines: 1, style: TextStyle(fontSize: 11, color: out ? toneColorOf(context, Tone.bad) : mutedText(context))),
          ])
        : MoneyCell('${fmtMoney(i['pricePiasters'])}${weight ? ' / كجم' : ''}', bold: true),
      if (!narrow)
        MoneyCell((((i['wholesalePricePiasters'] as num?) ?? 0) > 0) ? '${fmtMoney(i['wholesalePricePiasters'])}${weight ? ' / كجم' : ''}' : '—'),
      if (!narrow) Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text('${fmtQty(weight, stock)}${weight ? ' كجم' : ''}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: out ? toneColorOf(context, Tone.bad) : null, fontFeatures: const [FontFeature.tabularFigures()])),
        if (out) const StatusBadge('خلص', Tone.bad, dense: true) else if (low) const StatusBadge('تحت الحد', Tone.warn, dense: true),
      ]),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (widget.api.can('stock_manage')) IconButton(key: Key('card-${i['id']}'), padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 34, minHeight: 34), visualDensity: VisualDensity.compact, tooltip: 'كارت الصنف', icon: const Icon(Icons.article_outlined), onPressed: () => _card(i as Map<String, dynamic>)),
        if (edit) IconButton(padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 34, minHeight: 34), visualDensity: VisualDensity.compact, tooltip: 'طباعة ملصق باركود', icon: const Icon(Icons.label_outline), onPressed: () => _label(i as Map<String, dynamic>)),
        if (owner) IconButton(key: Key('delete-${i['id']}'), padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 34, minHeight: 34), visualDensity: VisualDensity.compact, tooltip: 'حذف الصنف', color: toneColorOf(context, Tone.bad), icon: const Icon(Icons.delete_outline), onPressed: () => _delete(i as Map<String, dynamic>)),
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.api.role == 'OWNER', edit = widget.api.can('items_edit');
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(children: [
        Builder(builder: (context) {
          final search = TextField(controller: q, decoration: const InputDecoration(labelText: 'بحث بالاسم أو الباركود'), onSubmitted: (_) => _load());
          final tools = <Widget>[
            DropdownButton<int?>(
              key: const Key('catFilter'),
              value: filterCat,
              hint: const Text('كل التصنيفات'),
              items: [const DropdownMenuItem<int?>(value: null, child: Text('كل التصنيفات')), for (final c in cats) DropdownMenuItem<int?>(value: c['id'] as int, child: Text(c['name']))],
              onChanged: (v) { setState(() => filterCat = v); _load(); },
            ),
            if (owner) TextButton(onPressed: _cats, child: const Text('التصنيفات')),
            if (edit && !paired) TextButton.icon(key: const Key('importItems'), onPressed: _import, icon: const Icon(Icons.upload_file), label: const Text('استيراد الأصناف')),
            if (edit) TextButton.icon(key: const Key('exportItems'), onPressed: _export, icon: const Icon(Icons.download), label: const Text('تصدير الأصناف')),
            if (edit) TextButton.icon(key: const Key('exportItemsXlsx'), onPressed: items.isEmpty ? null : () => _exportSheet(false), icon: const Icon(Icons.table_view), label: const Text('إكسل')),
            if (edit) TextButton.icon(key: const Key('exportItemsPdf'), onPressed: items.isEmpty ? null : () => _exportSheet(true), icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('PDF')),
            if (edit && !paired) TextButton.icon(key: const Key('bulkPrice'), onPressed: items.isEmpty ? null : () async { if (await showBulkPrice(context, widget.api, [for (final i in items) i['id'] as int])) _load(); }, icon: const Icon(Icons.price_change_outlined), label: const Text('الأسعار')),
            if (edit) TextButton(key: const Key('templateItems'), onPressed: _template, child: const Text('قالب فاضي')),
            if (edit && !paired) FilledButton.icon(key: const Key('addItem'), onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('صنف جديد')),
          ];
          if (MediaQuery.sizeOf(context).width < 700) { // phone: search on its own line, buttons wrap under it
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [search, Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: tools)]);
          }
          // Wrap مهما عرضت الشاشة: الأزرار كتير ومتتكفّلش بعرض ثابت
          return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [ConstrainedBox(constraints: const BoxConstraints(minWidth: 220, maxWidth: 360), child: search), ...tools]);
        }),
        if (paired) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('الأصناف والأسعار بتيجي من المروه، والتعديل هنا مقفول.', key: const Key('itemsPairedNote'), style: const TextStyle(fontSize: 12))),
        Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('عدد الأصناف المعروضة: ${items.length}', key: const Key('itemsCount'), style: const TextStyle(fontSize: 12))),
        Expanded(child: LayoutBuilder(builder: (context, box) {
          final narrow = box.maxWidth < 600;
          final nAct = (widget.api.can('stock_manage') ? 1 : 0) + (edit ? 1 : 0) + (owner ? 1 : 0);
          return Card(child: AlTable(
            rowHeight: 60,
            numbered: !narrow,
            cols: [AlCol('الصنف', flex: narrow ? 5 : 5),
              // التكلفة بتظهر لمين عنده صلاحية التكلفة بس، زي أي مكان تاني في البرنامج
              if (!narrow && widget.api.can('cost')) const AlCol('سعر التكلفة', flex: 3, align: TextAlign.center),
              // قيمة المخزون = التكلفة × الرصيد (بنفس معادلة تقرير قيمة المخزون: الوزن بالجرام ÷ ١٠٠٠)
              if (!narrow && widget.api.can('cost')) const AlCol('قيمة المخزون', flex: 3, align: TextAlign.center),
              const AlCol('سعر البيع', flex: 3, align: TextAlign.center),
              if (!narrow) const AlCol('سعر الجملة', flex: 3, align: TextAlign.center),
              if (!narrow) const AlCol('الرصيد', width: 84, align: TextAlign.center),
              AlCol('إجراء', width: (narrow ? 40.0 : 44.0) * nAct + 8, align: TextAlign.center)],
            rowKeys: [for (final i in items) Key('item-${i['id']}')],
            onTap: edit ? (k) => _edit(items[k] as Map<String, dynamic>) : null,
            emptyText: 'مفيش أصناف مطابقة. غيّر البحث أو التصنيف.',
            rows: [for (final i in items) _itemCells(i, owner, edit, narrow)],
          ));
        })),
      ]),
    );
  }
}

/// قيمة المخزون لصنف واحد بالقرش: التكلفة × الرصيد، والوزن بالجرام بيتقسم على ١٠٠٠
/// (نفس معادلة /reports/stock-value بالظبط، عشان مجموع العمود يساوي إجمالي التقرير).
int stockValueOf(Map i) {
  final cost = ((i['costPiasters'] as num?) ?? 0).toInt();
  final stock = ((i['stock'] as num?) ?? 0).toInt();
  if (cost <= 0 || stock <= 0) return 0;
  return i['unitType'] == 'WEIGHT' ? ((stock * cost) / 1000).round() : stock * cost;
}

/// نسبة الصنف لو مكتوبة، وإلا نسبة الإعدادات.
num _pctOf(String typed, num fallback) {
  final n = num.tryParse(typed.trim());
  return n == null || n < 0 ? fallback : n;
}
