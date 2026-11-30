import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:typed_data';
import '../api.dart';
import '../images.dart';
import '../money.dart';
import '../print_actions.dart';
import '../printing_pdf.dart';
import 'ui.dart';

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

  Future<void> _load() async {
    final qs = 'limit=500&q=${Uri.encodeComponent(q.text.trim())}${filterCat != null ? '&categoryId=$filterCat' : ''}';
    final r = await guard(context, () => widget.api.get('/items?$qs'));
    final c = await guard(context, () => widget.api.get('/categories'));
    if (!mounted) return;
    setState(() {
      if (r != null) items = r as List;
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
        price = TextEditingController(text: it == null ? '' : fmtMoney(it['pricePiasters']).replaceAll(',', '')),
        cost = TextEditingController(text: it == null ? '' : fmtMoney(it['costPiasters']).replaceAll(',', '')),
        min = TextEditingController(text: '${it?['minStock'] ?? 0}');
    var weight = it?['unitType'] == 'WEIGHT';
    int? cat = it?['categoryId'];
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
          CheckboxListTile(
            key: const Key('weightBox'),
            value: weight,
            onChanged: it == null ? (v) => setD(() => weight = v ?? false) : null,
            title: const Text('بيع بالوزن (السعر للكيلو)'),
            subtitle: it == null ? null : const Text('مينفعش يتغير بعد الإضافة'),
          ),
          TextField(controller: price, decoration: InputDecoration(labelText: weight ? 'سعر بيع الكيلو' : 'سعر البيع')),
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
    final body = {'name': name.text, 'barcode': bc.text.trim(), 'pricePiasters': p, 'costPiasters': c, 'minStock': int.tryParse(min.text) ?? 0,
      'categoryId': cat, if (it == null) 'unitType': weight ? 'WEIGHT' : 'PIECE'};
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
    final n = await ask(context, 'عدد الملصقات - ${it['name']}', label: 'العدد', initial: '1', number: true);
    final copies = int.tryParse(n ?? '');
    if (copies == null || copies < 1 || copies > 500) {
      if (n != null && mounted) toast(context, 'العدد غير صحيح. اكتب رقم من 1 إلى 500.', error: true);
      return;
    }
    var code = (it['barcode'] as String?) ?? '';
    if (code.isEmpty) {
      // item has no barcode: give it a valid internal one, saved on the item so scanning works at the till
      code = internalBarcode(it['id'] as int);
      final r = await guard(context, () => widget.api.put('/items/${it['id']}', {'name': it['name'], 'barcode': code, 'pricePiasters': it['pricePiasters'], 'costPiasters': it['costPiasters'], 'minStock': it['minStock'], 'categoryId': it['categoryId']}));
      if (r == null) return;
      _load();
    }
    try {
      await printLabels([LabelItem(it['name'], code, it['pricePiasters'], copies)]);
    } catch (_) {
      if (mounted) toast(context, 'تعذرت الطباعة. تأكد إن الطابعة متوصلة وجرّب تاني.', error: true);
    }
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
            if (edit) FilledButton.icon(key: const Key('addItem'), onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('صنف جديد')),
          ];
          if (MediaQuery.sizeOf(context).width < 700) { // phone: search on its own line, buttons wrap under it
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [search, Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: tools)]);
          }
          return Row(children: [Expanded(child: search), const SizedBox(width: 8), ...tools]);
        }),
        if (items.length >= 500) const Padding(padding: EdgeInsets.all(6), child: Text('معروض أول 500 صنف. اكتب في البحث أو اختار تصنيف عشان توصل لباقي الأصناف.', style: TextStyle(fontSize: 12))),
        Expanded(child: ListView(children: [
          for (final i in items)
            ListTile(
              title: Text(i['name']),
              subtitle: Text('${i['barcode'] ?? 'بدون باركود'} - رصيد ${fmtQty(i['unitType'] == 'WEIGHT', i['stock'])}${i['unitType'] == 'WEIGHT' ? ' كجم' : ''}${i['category'] != null ? ' - ${i['category']['name']}' : ''}'),
              leading: ItemThumb(api: widget.api, itemId: i['id'], version: i['imageV'] as int?),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('${fmtMoney(i['pricePiasters'])}${i['unitType'] == 'WEIGHT' ? ' / كجم' : ''}'),
                if (edit) IconButton(tooltip: 'طباعة ملصق باركود', icon: const Icon(Icons.label_outline), onPressed: () => _label(i as Map<String, dynamic>)),
              ]),
              onTap: edit ? () => _edit(i as Map<String, dynamic>) : null,
            ),
        ])),
      ]),
    );
  }
}
