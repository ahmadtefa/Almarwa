import 'package:flutter/material.dart';

import '../money.dart';
import '../pending.dart';
import '../theme.dart';
import 'table.dart';

/// شاشة «المستني»: كل فاتورة اتدفعت والسيرفر مكانش واصل، بالترتيب، وإجمالي كل واحدة.
/// الفواتير دي متسجلة على الجهاز بمفتاحها، فمحاولة تانية مش بتسجلها مرتين.
class PendingSalesScreen extends StatefulWidget {
  const PendingSalesScreen({super.key, required this.queue, required this.onRetry, required this.onRetryAll, required this.onForget});
  final List<PendingSale> queue;
  final Future<void> Function(PendingSale) onRetry;
  final Future<void> Function() onRetryAll;
  final Future<void> Function(PendingSale) onForget;

  @override
  State<PendingSalesScreen> createState() => _PendingSalesScreenState();
}

class _PendingSalesScreenState extends State<PendingSalesScreen> {
  String? _busy; // «all» أو مفتاح الصف اللي بيتحاول دلوقتي

  String _time(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _retry(PendingSale p) async {
    setState(() => _busy = p.payload['clientKey'] as String?);
    try { await widget.onRetry(p); } finally { if (mounted) setState(() => _busy = null); }
  }

  Future<void> _retryAll() async {
    setState(() => _busy = 'all');
    try { await widget.onRetryAll(); } finally { if (mounted) setState(() => _busy = null); }
  }

  Future<void> _forget(PendingSale p) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true,
      title: const Text('تشيل الفاتورة دي من الطابور؟'),
      content: Text('فاتورة ${fmtMoney(p.totalPiasters)} هتتشال من الجهاز ومش هتتسجل على السيرفر خالص.\n'
          'اعملها بس لو اتأكدت إنها مش هتتحسب، وإلا سيبها وحاول تاني.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لا، سيبها')),
        FilledButton(key: const Key('forgetConfirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('شيلها')),
      ],
    ));
    if (ok == true) { await widget.onForget(p); if (mounted) setState(() {}); }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = widget.queue;
    return Scaffold(
      appBar: AppBar(title: Text('فواتير مستنية الترحيل (${q.length})')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(10)),
            child: Text('دي فواتير اتدفعت والسيرفر مكانش واصل. البرنامج بيحاول يسجلها لوحده كل 15 ثانية '
                'بنفس المفتاح، فمفيش خطر إنها تتسجل مرتين. اللي مكتوب جنبها «محتاجة مراجعة» السيرفر رفضها، '
                'وحد لازم يبص عليها قبل ما تتحسب.',
                style: TextStyle(color: cs.onSecondaryContainer)),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: Text('الإجمالي المستني: ${fmtMoney(q.fold<int>(0, (a, p) => a + p.totalPiasters))}',
                key: const Key('pendingTotal'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
            SizedBox(height: 48, child: FilledButton.icon(
              key: const Key('retryAll'),
              onPressed: q.isEmpty || _busy != null ? null : _retryAll,
              icon: _busy == 'all'
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.cloud_upload_outlined),
              label: const Text('حاول الكل'),
            )),
          ]),
          const SizedBox(height: 12),
          Expanded(child: Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: q.isEmpty
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.cloud_done_outlined, size: 56, color: cs.outline),
                const SizedBox(height: 8),
                Text('مفيش فواتير مستنية. كله متسجل.', style: TextStyle(fontSize: 18, color: cs.onSurfaceVariant)),
              ])))
            : AlTable(
                rowKeys: [for (var i = 0; i < q.length; i++) Key('pending$i')],
                cols: const [
                  AlCol('الوقت', flex: 2),
                  AlCol('الأصناف', flex: 2, align: TextAlign.center),
                  AlCol('الإجمالي', flex: 3, align: TextAlign.center),
                  AlCol('الحالة', flex: 5),
                  AlCol('', flex: 4),
                ],
                rowHeight: 60,
                rows: [
                  for (final p in q) [
                    Text(_time(p.at), style: const TextStyle(fontSize: 14)),
                    Text('${p.lineCount}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 14)),
                    MoneyCell(fmtMoney(p.totalPiasters), bold: true),
                    p.error == null
                        ? const Text('مستنية السيرفر', style: TextStyle(fontSize: 13, color: Brand.textSecondary))
                        : Text('محتاجة مراجعة: ${p.error}', maxLines: 2, style: const TextStyle(fontSize: 13, color: Brand.danger)),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (_busy == p.payload['clientKey'])
                        const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      else
                        TextButton(onPressed: _busy == null ? () => _retry(p) : null, child: const Text('حاول تاني')),
                      IconButton(tooltip: 'شيلها من الطابور', onPressed: _busy == null ? () => _forget(p) : null,
                        icon: Icon(Icons.delete_outline, color: cs.error)),
                    ]),
                  ],
                ],
              ))),
        ]),
      ),
    );
  }
}
