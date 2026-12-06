import 'package:flutter/material.dart';

import 'api.dart';
import 'kayan.dart';

/// The till's alert centre: the transfers the office is sending to this
/// warehouse, and what became of each one. Read only - the receipt is approved
/// in the office by a manager account (owner decision, 1068 v5 3.2 and 3.4).
Future<void> showKayanAlerts(BuildContext context, Api api) => showDialog<void>(
      context: context,
      builder: (_) => _KayanAlerts(api: api),
    );

class _KayanAlerts extends StatefulWidget {
  const _KayanAlerts({required this.api});
  final Api api;
  @override
  State<_KayanAlerts> createState() => _KayanAlertsState();
}

class _KayanAlertsState extends State<_KayanAlerts> {
  KayanNoticeFeed feed = const KayanNoticeFeed();
  /// The till's own notices from the connection state: the read failing (5.7)
  /// and the customer copy being older than 24 hours (5.8, 409 row 165).
  Map<String, dynamic> notes = const {};
  bool loading = true;
  String error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { loading = true; error = ''; });
    try {
      final next = await fetchKayanNotices(widget.api);
      Map<String, dynamic> local = const {};
      try {
        final state = await widget.api.get('/kayan/state', timeout: const Duration(seconds: 8));
        if (state is Map && state['notices'] is Map) local = Map<String, dynamic>.from(state['notices'] as Map);
      } on Object {
        // the connection card carries the same news; the centre still opens
      }
      if (!mounted) return;
      setState(() { feed = next; notes = local; loading = false; });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() { loading = false; error = e is ApiError ? e.message : 'مش قادر أقرا مركز التنبيهات دلوقتي.'; });
    }
  }

  Color _tone(BuildContext context, String state) => switch (state) {
        'WAITING' => Colors.orange,
        'RECEIVED' => Colors.green,
        'PARTIAL' => Colors.blue,
        'CANCELLED' => Theme.of(context).colorScheme.error,
        _ => Theme.of(context).hintColor,
      };

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(children: [
        const Icon(Icons.notifications_active_outlined),
        const SizedBox(width: 8),
        const Expanded(child: Text('مركز التنبيهات')),
        IconButton(tooltip: 'تحديث', onPressed: loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      content: SizedBox(
        width: 520,
        height: 420,
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : error.isNotEmpty
                ? Center(child: Text(error, textAlign: TextAlign.center))
                : feed.notices.isEmpty
                    ? const Center(child: Text('مفيش تحويلات جاية لمخزن المحل دلوقتي.'))
                    : ListView(
                        children: [
                          if (notes['refreshFailed'] == true)
                            _localNote(context, Icons.cloud_off, PairedText.refreshFailed),
                          if (notes['customersStale'] == true)
                            _localNote(context, Icons.schedule, PairedText.stale24h),
                          ..._transferCards(context),
                        ],
                      ),
      ),
      actions: [
        Text(feed.stale ? 'آخر نسخة من المروه، والاتصال مقطوع دلوقتي' : 'الاعتماد بيتم في المروه من حساب المسؤول',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(width: 8),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('تم')),
      ],
    );
  }

  /// A note the till raises about itself, in the owner's own two lines.
  Widget _localNote(BuildContext context, IconData icon, String text) => Card(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
          ]),
        ),
      );

  List<Widget> _transferCards(BuildContext context) => [
        for (final n in feed.notices) ...[
          _card(context, n),
          const Divider(height: 12),
        ],
      ];

  Widget _card(BuildContext context, KayanNotice n) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.swap_horiz, size: 18, color: _tone(context, n.state)),
          const SizedBox(width: 6),
          Expanded(child: Text('تحويل ${n.documentNumber ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold))),
          Container(
            key: Key('noticeState-${n.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: _tone(context, n.state).withValues(alpha: 0.14)),
            child: Text(n.stateAr, style: TextStyle(fontSize: 12, color: _tone(context, n.state))),
          ),
        ]),
        if ((n.bodyAr ?? '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(n.bodyAr!)),
        for (final line in n.lines) Padding(padding: const EdgeInsets.only(top: 2), child: Text('• ${line.label}', style: const TextStyle(fontSize: 13))),
        if ((n.messageAr ?? '').isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(n.messageAr!, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error))),
      ]);
}
