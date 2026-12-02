import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../api.dart';
import '../images.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';
import 'price_bulk.dart';

final _noApi = Api('http://unused');

class ItemsScreen extends StatefulWidget {
  const ItemsScreen({super.key, required this.api});
  final Api api;
  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen> {
  List<dynamic> items = [], cats = [];
  int? filterCat;
  final q = TextEditingController();

  @override
  void initState() { super.initState(); _load(); }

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

  Future<void> _edit([Map<String, dynamic>? it]) async {
    final name = TextEditingController(text: it?['name']), bc = TextEditingController(text: it?['barcode'] ?? ''),
        shelf = TextEditingController(text: it?['shelf'] ?? ''), scaleCode = TextEditingController(text: it?['scaleCode'] ?? ''),
        price = TextEditingController(text: it == null ? '' : fmtMoney(it['pricePiasters']).replaceAll(',', '')),
        cost = TextEditingController(text: it == null ? '' : fmtMoney(it['costPiasters']).replaceAll(',', '')),
        ws = TextEditingController(text: it == null || (it['wholesalePricePiasters'] ?? 0) == 0 ? '' : fmtMoney(it['wholesalePricePiasters']).replaceAll(',', '')),
        min = TextEditingController(text: '${it?['minStock'] ?? 0}');
    var weight = it?['unitType'] == 'WEIGHT';
    var expiry = it?['hasExpiry'] == true;
    int? cat = it?['categoryId'];
    int? supplier = it?['supplierId'];
    List<dynamic>? suppliers; // only for a user who may see suppliers; others leave the item's supplier untouched
    if (widget.api.can('purchase')) { final sr = await guard(context, () => widget.api.get('/parties?kind=SUPPLIER')); if (sr is List) suppliers = sr; }
    if (!mounted) return;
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
          TextField(controller: bc, decoration: const InputDecoration(labelText: 'الباركود (اختياري)')),
          DropdownButtonFormField<int?>(
            initialValue: cat,
            decoration: const InputDecoration(labelText: 'التصنيف'),
            items: [const DropdownMenuItem<int?>(value: null, child: Text('بدون تصنيف')), for (final c in cats) DropdownMenuItem<int?>(value: c['id'] as int, child: Text(c['name']))],
            onChanged: (v) => setD(() => cat = v),
          ),
          if (suppliers != null) DropdownButtonFormField<int?>(
            key: const Key('supplierField'),
            isExpanded: true,
            initialValue: suppliers.any((x) => x['id'] == supplier) ? supplier : null,
            decoration: const InputDecoration(labelText: 'المورد المعتاد', helperText: 'بيظهر في قايمة طلب البضاعة.'),
            items: [const DropdownMenuItem<int?>(value: null, child: Text('من غير مورد')), for (final x in suppliers) DropdownMenuItem<int?>(value: x['id'] as int, child: Text('${x['name']}', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setD(() => supplier = v),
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
          TextField(controller: price, decoration: InputDecoration(labelText: weight ? 'سعر بيع الكيلو' : 'سعر البيع')),
          TextField(key: const Key('wholesaleField'), controller: ws, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: weight ? 'سعر الكيلو للجملة (اختياري)' : 'سعر الجملة (اختياري)',
              helperText: 'سيبها فاضية لو الصنف مالوش سعر جملة: البيع بالجملة يرجع لسعر القطاعي.')),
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
          TextField(controller: cost, decoration: InputDecoration(labelText: weight ? 'تكلفة الكيلو' : 'سعر التكلفة')),
          TextField(controller: min, decoration: InputDecoration(labelText: weight ? 'حد الطلب (جرام)' : 'حد الطلب (تنبيه نقص)')),
          TextField(key: const Key('shelfField'), controller: shelf, decoration: const InputDecoration(labelText: 'المكان (رف / درج - اختياري)')),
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
    final body = {'name': name.text, 'barcode': bc.text.trim(), 'pricePiasters': p, 'costPiasters': c, 'wholesalePricePiasters': wsPrice, 'minStock': int.tryParse(min.text) ?? 0,
      'hasExpiry': expiry, 'categoryId': cat, 'shelf': shelf.text.trim(), if (suppliers != null) 'supplierId': supplier, if (weight) 'scaleCode': scaleCode.text.trim(), if (it == null) 'unitType': weight ? 'WEIGHT' : 'PIECE'};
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
      // item has no barcode: give it a valid internal one, saved on the item so scanning works at the till
      code = internalBarcode(it['id'] as int);
      final r = await guard(context, () => widget.api.put('/items/${it['id']}', {'name': it['name'], 'barcode': code, 'pricePiasters': it['pricePiasters'], 'costPiasters': it['costPiasters'], 'minStock': it['minStock'], 'categoryId': it['categoryId']}));
      if (r == null) return;
      _load();
    }
    try {
      await printLabels([LabelItem(it['name'], code, it['pricePiasters'], copies)], prefs: pp);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متوصلة وجرّب تاني.', error: true);
    }
  }

  /// Item card: every movement with running balance, each sale with who sold it.
  Future<void> _card(Map<String, dynamic> it) async {
    final c = await guard(context, () => widget.api.get('/items/${it['id']}/card'));
    if (c == null || !mounted) return;
    final w = '${c['item']['unitType']}' == 'WEIGHT';
    const types = {'RECEIVE': 'استلام', 'SALE': 'بيع', 'RETURN': 'مرتجع بيع', 'ADJUST': 'جرد/تسوية', 'WRITE_OFF': 'إعدام', 'PURCHASE': 'شراء', 'PURCHASE_RETURN': 'مرتجع شراء'};
    await showDialog(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: Text('كارت الصنف: ${c['item']['name']}'),
      content: SizedBox(width: 560, height: 480, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('الرصيد الحالي: ${fmtQty(w, c['item']['stock'])}${c['item']['shelf'] != null ? '  -  ${c['item']['shelf']}' : ''}  -  الفترة: ${c['from']} إلى ${c['to']}', key: const Key('cardHead')),
        Text('اتباع: ${fmtQty(w, c['totals']['soldQty'])} بـ ${fmtMoney(c['totals']['salesPiasters'])}  -  اتشرى: ${fmtQty(w, c['totals']['purchasedQty'])}'),
        if (widget.api.can('cost') && c['item']['costPiasters'] != null)
          Text('متوسط التكلفة: ${fmtMoney(c['item']['costPiasters'])}${w ? ' للكيلو' : ''}', key: const Key('cardAvgCost')),
        if (widget.api.can('cost')) Text('الربح في الفترة: ${fmtMoney(c['totals']['profitPiasters'])}'),
        const Divider(),
        Expanded(child: ListView(children: [
          for (final l in (c['salesLines'] as List)) ListTile(dense: true, key: Key('cardSale-${l['saleNumber']}'),
            leading: const Icon(Icons.point_of_sale, size: 18),
            title: Text('فاتورة ${fmtInvNo(l['saleNumber'])}  -  ${fmtQty(w, l['qty'])}  -  ${fmtMoney(l['amountPiasters'])}'),
            subtitle: Text('${fmtWhen(l['at'])}${'${l['seller']}'.isNotEmpty ? '  -  البائع: ${l['seller']}' : ''}')),
          for (final m in (c['moves'] as List)) ListTile(dense: true,
            leading: const Icon(Icons.swap_vert, size: 18),
            title: Text('${types['${m['type']}'] ?? m['type']}  -  ${fmtQty(w, m['qty'])}  -  الرصيد بعدها: ${fmtQty(w, m['balance'])}'),
            subtitle: Text('${fmtWhen(m['at'])}${m['note'] != null ? '  -  ${m['note']}' : ''}')),
        ])),
      ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم'))],
    ));
  }

  Future<void> _delete(Map<String, dynamic> it) async {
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

  Future<void> _template() => _saveCsv(
    '${_headers.join(',')}\nكرتونة شاي,6221001,مشروبات,25.00,20.00,12,6,قطعة,رف 1\nلبن,6221002,ألبان,18.50,15.00,,10,قطعة,تلاجة\n',
    'قالب-الأصناف.csv');

  /// Pick a CSV, preview every row as جديد / تحديث / خطأ, then import in one go.
  Future<void> _import() async {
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
            if (edit) TextButton.icon(key: const Key('importItems'), onPressed: _import, icon: const Icon(Icons.upload_file), label: const Text('استيراد الأصناف')),
            if (edit) TextButton.icon(key: const Key('exportItems'), onPressed: _export, icon: const Icon(Icons.download), label: const Text('تصدير الأصناف')),
            if (edit) TextButton.icon(key: const Key('bulkPrice'), onPressed: items.isEmpty ? null : () async { if (await showBulkPrice(context, widget.api, [for (final i in items) i['id'] as int])) _load(); }, icon: const Icon(Icons.price_change_outlined), label: const Text('الأسعار')),
            if (edit) TextButton(key: const Key('templateItems'), onPressed: _template, child: const Text('قالب فاضي')),
            if (edit) FilledButton.icon(key: const Key('addItem'), onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('صنف جديد')),
          ];
          if (MediaQuery.sizeOf(context).width < 700) { // phone: search on its own line, buttons wrap under it
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [search, Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: tools)]);
          }
          return Row(children: [Expanded(child: search), const SizedBox(width: 8), ...tools]);
        }),
        Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('عدد الأصناف المعروضة: ${items.length}', key: const Key('itemsCount'), style: const TextStyle(fontSize: 12))),
        Expanded(child: ListView(children: [
          for (final i in items)
            ListTile(
              title: Text(i['name']),
              leading: ItemThumb(api: widget.api, itemId: i['id'], version: i['imageV'] as int?),
              subtitle: Text('${i['barcode'] ?? 'بدون باركود'} - رصيد ${fmtQty(i['unitType'] == 'WEIGHT', i['stock'])}${i['unitType'] == 'WEIGHT' ? ' كجم' : ''}${i['shelf'] != null ? ' - ${i['shelf']}' : ''}${i['category'] != null ? ' - ${i['category']['name']}' : ''}${i['priceChangedAt'] != null ? ' - آخر تغيير للسعر ${fmtWhen(i['priceChangedAt'])}' : ''}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('${fmtMoney(i['pricePiasters'])}${i['unitType'] == 'WEIGHT' ? ' / كجم' : ''}'),
                if (widget.api.can('stock_manage')) IconButton(key: Key('card-${i['id']}'), tooltip: 'كارت الصنف', icon: const Icon(Icons.article_outlined), onPressed: () => _card(i as Map<String, dynamic>)),
                if (edit) IconButton(tooltip: 'طباعة ملصق باركود', icon: const Icon(Icons.label_outline), onPressed: () => _label(i as Map<String, dynamic>)),
                if (owner) IconButton(key: Key('delete-${i['id']}'), tooltip: 'حذف الصنف', color: Colors.red, icon: const Icon(Icons.delete_outline), onPressed: () => _delete(i as Map<String, dynamic>)),
              ]),
              onTap: edit ? () => _edit(i as Map<String, dynamic>) : null,
            ),
        ])),
      ]),
    );
  }
}
