import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'party_search.dart';

/// خانة اختيار صنف: حقل عادي بيفتح حوار بحث بالاسم أو الباركود.
///
/// الحوار بيفلتر اللي محمّل على الشاشة فورًا، ولو مش كفاية بيسأل السيرفر (`/items?q=`)
/// علشان المحل اللي فيه آلاف الأصناف يلاقي الصنف من غير ما الشاشة تحمّلهم كلهم.
/// والكود اللي بيتكتب كامل بيتجاب من `/items/barcode/:code` مباشرة، فينفع قارئ الباركود
/// ولو الصنف مش في القايمة المحمّلة.
class ItemPickField extends StatelessWidget {
  const ItemPickField({super.key, required this.items, required this.value, required this.onPick,
    this.api, this.label = 'الصنف', this.enabled = true, this.helper, this.exclude = const [], this.onPickItem});
  final List<dynamic> items;
  final int? value;
  final ValueChanged<int?> onPick;
  /// لما يتحدد صنف كامل (مش مجرد رقمه): الشاشة اللي بتحتاج الاسم والسعر والتكلفة على طول،
  /// وكمان الصنف اللي جه من بحث السيرفر ومش في القايمة المحمّلة.
  final ValueChanged<Map<String, dynamic>>? onPickItem;
  final Api? api;
  final String label;
  final bool enabled;
  final String? helper;
  /// أصناف موجودة في الفاتورة بالفعل: مابيتعرضوش تاني.
  final List<int> exclude;

  String get _selectedName {
    for (final i in items) {
      if (i is Map && i['id'] == value) return '${i['name']}';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: !enabled ? null : () async {
        final picked = await showItemPicker(context, items: items, api: api, title: label, exclude: exclude);
        if (picked == null) return;
        if (onPickItem != null) { onPickItem!(picked); return; }
        onPick(picked['id'] as int?);
      },
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, helperText: helper, isDense: true, suffixIcon: const Icon(Icons.search)),
        child: Text(_selectedName.isEmpty ? 'دوس واختار أو اكتب اسم/باركود' : _selectedName, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _selectedName.isEmpty ? Theme.of(context).hintColor : null)),
      ),
    );
  }
}

/// حوار اختيار صنف: بحث بالاسم (بيتجاهل الهمزات والتشكيل) أو بالباركود، والسيرفر بيكمّل لو محمّلش.
Future<Map<String, dynamic>?> showItemPicker(BuildContext context,
    {required List<dynamic> items, Api? api, String? title, List<int> exclude = const []}) {
  return showDialog<Map<String, dynamic>?>(context: context, builder: (ctx) =>
      _ItemPickerDialog(items: items, api: api, title: title ?? 'اختار الصنف', exclude: exclude));
}

class _ItemPickerDialog extends StatefulWidget {
  const _ItemPickerDialog({required this.items, this.api, required this.title, this.exclude = const []});
  final List<dynamic> items;
  final Api? api;
  final String title;
  final List<int> exclude;
  @override
  State<_ItemPickerDialog> createState() => _ItemPickerDialogState();
}

class _ItemPickerDialogState extends State<_ItemPickerDialog> {
  final _q = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  List<Map<String, dynamic>> _rows = [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _rows = _local('');
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() { _debounce?.cancel(); _q.dispose(); _focus.dispose(); super.dispose(); }

  /// اللي محمّل على الشاشة: مطابقة أي جزء من الاسم، أو أي جزء من الباركود.
  List<Map<String, dynamic>> _local(String q) {
    final nq = partyNorm(q);
    final digits = asciiDigits(q).replaceAll(RegExp(r'[^0-9]'), '');
    final out = <Map<String, dynamic>>[];
    for (final raw in widget.items) {
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      final id = m['id'];
      if (id is int && widget.exclude.contains(id)) continue;
      if (q.trim().isEmpty) { out.add(m); continue; }
      final name = partyNorm('${m['name'] ?? ''}');
      final code = asciiDigits('${m['barcode'] ?? ''}');
      if ((nq.isNotEmpty && name.contains(nq)) || (digits.length >= 3 && code.contains(digits))) out.add(m);
    }
    return out.take(50).toList();
  }

  void _changed(String q) {
    setState(() { _rows = _local(q); _error = null; });
    _debounce?.cancel();
    if (widget.api == null) return;
    final text = q.trim();
    if (text.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 250), () => _ask(text));
  }

  /// السيرفر: الكود الكامل بيتجاب من مسار الباركود، وغير كده بحث بالاسم.
  Future<void> _ask(String text) async {
    final api = widget.api!;
    setState(() { _loading = true; });
    try {
      final digits = asciiDigits(text).replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.isNotEmpty && digits == text && digits.length >= 4) {
        try {
          final one = await api.get('/items/barcode/$digits');
          if (one is Map && one['id'] != null) {
            if (!mounted) return;
            final m = Map<String, dynamic>.from(one);
            setState(() { _rows = [m, ..._rows.where((r) => r['id'] != m['id'])]; _loading = false; });
            return;
          }
        } catch (_) { /* مش باركود معروف: نكمل بحث بالاسم */ }
      }
      final found = await api.get('/items?limit=50&q=${Uri.encodeComponent(text)}');
      if (!mounted) return;
      final list = (found is List ? found : (found is Map ? (found['items'] ?? const []) : const [])) as List;
      final byId = <int, Map<String, dynamic>>{};
      for (final r in _rows) { final id = r['id']; if (id is int) byId[id] = r; }
      for (final r in list) { if (r is Map && r['id'] is int) byId[r['id'] as int] = Map<String, dynamic>.from(r); }
      setState(() { _rows = byId.values.take(50).toList(); _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e is ApiError ? e.message : 'تعذّر البحث في الأصناف. اتأكد إن الجهاز متصل بالسيرفر وجرّب تاني.'; });
    }
  }

  void _pick(Map<String, dynamic> m) => Navigator.pop(context, m);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          key: const Key('itemPickQuery'),
          controller: _q, focusNode: _focus, autofocus: true,
          decoration: InputDecoration(labelText: 'اسم الصنف أو الباركود', hintText: 'اكتب حتة من الاسم، أو امسح الباركود',
            prefixIcon: const Icon(Icons.search), suffixIcon: _loading ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : null),
          onChanged: _changed,
          onSubmitted: (v) {
            final text = v.trim();
            if (_rows.isEmpty) { if (text.isNotEmpty) _ask(text); return; }
            // باركود كامل أو نتيجة واحدة: اختيار على طول من غير ما يحتاج يدوس
            final digits = asciiDigits(text).replaceAll(RegExp(r'[^0-9]'), '');
            final exact = _rows.where((r) => '${r['barcode'] ?? ''}' == digits).toList();
            if (exact.length == 1) return _pick(exact.first);
            if (_rows.length == 1) return _pick(_rows.first);
          },
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerRight,
          child: Text(_error!, key: const Key('itemPickError'), style: TextStyle(color: Theme.of(context).colorScheme.error)))),
        const SizedBox(height: 8),
        Flexible(child: SizedBox(height: 360, child: _rows.isEmpty
          ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('مفيش صنف بالاسم أو الباركود ده.\nاكتب حتة من اسم الصنف، أو امسح الباركود بتاعه، أو ضيفه من شاشة الأصناف الأول.',
            key: const Key('itemPickEmpty'), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor))))
          : ListView.builder(shrinkWrap: true, itemCount: _rows.length, itemBuilder: (ctx, i) {
              final m = _rows[i];
              final code = '${m['barcode'] ?? ''}';
              final price = m['pricePiasters'];
              return ListTile(
                key: Key('itemPick-${m['id']}'),
                dense: true,
                title: Text('${m['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text([if (code.isNotEmpty) code, if (price is int) 'سعر ${(price / 100).toStringAsFixed(2)}'].join('  -  '),
                  style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5)),
                onTap: () => _pick(m),
              );
            }))),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء'))],
    );
  }
}
