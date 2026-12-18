import 'package:flutter/material.dart';

import 'api.dart';
import 'party_search.dart';
import 'screens/table.dart';

/// خانة اختيار طرف (عميل/مورد) بشكل حقل عادي، وتفتح حوار بحث بيكتب فيه ويشوف النتيجة فورًا.
class PartyPickField extends StatelessWidget {
  const PartyPickField({super.key, required this.label, required this.parties, required this.value, required this.onPick,
    this.allLabel, this.kind = 'CUSTOMER', this.api, this.enabled = true, this.helper});
  final String label;
  final List<dynamic> parties;
  final int? value;
  final ValueChanged<int?> onPick;
  /// لو مش null: بيظهر خيار «الكل» في أول القايمة (شاشات الفلترة).
  final String? allLabel;
  final String kind;
  final Api? api;
  final bool enabled;
  final String? helper;

  String get _selectedName {
    if (value == null) return allLabel ?? '';
    for (final p in parties) {
      if (p is Map && p['id'] == value) return '${p['name']}';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: !enabled ? null : () async {
        final picked = await showPartyPicker(context, parties: parties, kind: kind, api: api, title: label, allowAll: allLabel != null);
        if (picked == null) return;
        onPick(picked['id'] as int?);
      },
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, helperText: helper, isDense: true, suffixIcon: const Icon(Icons.arrow_drop_down)),
        child: Text(_selectedName, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _selectedName.isEmpty ? Theme.of(context).hintColor : null)),
      ),
    );
  }
}

/// حوار اختيار طرف: بحث فوري، مطابقة أي جزء من الاسم أو التليفون، والأقرب في الاسم الأول.
/// لو مفيش نتيجة بيقول «مفيش … بالاسم ده» وبيoffer إنشاء طرف جديد على طول.
Future<Map<String, dynamic>?> showPartyPicker(BuildContext context,
    {required List<dynamic> parties, String kind = 'CUSTOMER', Api? api, String? title, bool allowAll = false}) {
  return showDialog<Map<String, dynamic>?>(context: context, builder: (ctx) => _PartyPickerDialog(
    parties: parties, kind: kind, api: api, title: title ?? (kind == 'SUPPLIER' ? 'اختار المورد' : 'اختار العميل'), allowAll: allowAll));
}

class _PartyPickerDialog extends StatefulWidget {
  const _PartyPickerDialog({required this.parties, required this.kind, required this.title, this.api, this.allowAll = false});
  final List<dynamic> parties;
  final String kind;
  final String title;
  final Api? api;
  final bool allowAll;

  @override
  State<_PartyPickerDialog> createState() => _PartyPickerDialogState();
}

class _PartyPickerDialogState extends State<_PartyPickerDialog> {
  final search = TextEditingController();
  late List<dynamic> all = [...widget.parties];

  @override
  void dispose() { search.dispose(); super.dispose(); }

  String get _word => widget.kind == 'SUPPLIER' ? 'مورد' : 'عميل';

  Future<void> _createNew() async {
    final api = widget.api;
    final name = TextEditingController();
    final phone = TextEditingController();
    final made = await showDialog<Map<String, dynamic>?>(context: context, builder: (c) => AlertDialog(scrollable: true,
      title: Text('$_word جديد'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('newPartyName'), controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'الاسم')),
        TextField(key: const Key('newPartyPhone'), controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'التليفون')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
        FilledButton(key: const Key('newPartySave'), onPressed: () async {
          final n = name.text.trim();
          if (n.isEmpty) return;
          if (api == null) { Navigator.pop(c); return; }
          try {
            final r = await api.post('/parties', {'name': n, 'kind': widget.kind, 'phone': phone.text.trim()});
            if (r is Map) Navigator.pop(c, Map<String, dynamic>.from(r));
          } on ApiError catch (e) {
            if (c.mounted) ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(e.message)));
          }
        }, child: const Text('احفظ')),
      ]));
    name.dispose(); phone.dispose();
    if (made == null || !mounted) return;
    setState(() => all = [...all, made]);
    Navigator.pop(context, made);
  }

  @override
  Widget build(BuildContext context) {
    final hits = searchParties(all, search.text);
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('partyPickSearch'), controller: search, autofocus: true,
          decoration: const InputDecoration(labelText: 'دوّر بالاسم أو التليفون', prefixIcon: Icon(Icons.search, size: 18), isDense: true),
          onChanged: (_) => setState(() {})),
        const SizedBox(height: 8),
        if (widget.allowAll) ListTile(dense: true, key: const Key('partyPickAll'), title: const Text('الكل'),
          onTap: () => Navigator.pop(context, <String, dynamic>{'id': null})),
        if (hits.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Column(children: [
            Text('مفيش $_word بالاسم ده', key: const Key('partyPickEmpty'), style: TextStyle(color: mutedText(context))),
            const SizedBox(height: 8),
            OutlinedButton.icon(key: const Key('partyPickNew'), onPressed: widget.api == null ? null : _createNew,
              icon: const Icon(Icons.add, size: 18), label: Text('$_word جديد')),
          ]))
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView.builder(shrinkWrap: true, itemCount: hits.length, itemBuilder: (_, i) {
              final p = hits[i].party;
              final phone = '${p['phone'] ?? ''}';
              return ListTile(key: Key('partyPick-${p['id']}'), dense: true,
                title: Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: phone.isEmpty ? null : Text(phone, style: TextStyle(fontSize: 12, color: mutedText(context))),
                trailing: ((p['discountPct'] as int?) ?? 0) > 0 ? Text('خصم ${p['discountPct']}%', style: const TextStyle(fontSize: 11)) : null,
                onTap: () => Navigator.pop(context, p));
            }),
          ),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء'))],
    );
  }
}
