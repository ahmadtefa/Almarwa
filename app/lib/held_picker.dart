import 'package:flutter/material.dart';
import 'cart.dart';
import 'money.dart';

String heldTime(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Lets the cashier pick any held sale to resume (no forced order). Returns the chosen index, or null.
Future<int?> pickHeld(BuildContext context, List<Cart> held) => showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('الفواتير المعلّقة'),
        content: SizedBox(width: 420, child: ListView.separated(
          shrinkWrap: true, itemCount: held.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final c = held[i];
            final names = c.lines.take(3).map((l) => l.name).join('، ');
            return ListTile(
              key: Key('held$i'), onTap: () => Navigator.pop(ctx, i),
              title: Text('${fmtMoney(c.total)} ج.م  •  ${c.lines.length} صنف'),
              subtitle: Text('${heldTime(c.heldAt)}  •  $names${c.lines.length > 3 ? ' ...' : ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.play_arrow),
            );
          },
        )),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ),
    );
