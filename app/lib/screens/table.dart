import 'package:flutter/material.dart';

import '../theme.dart';

/// One look for every list in the program: a real header row, numbered rows, zebra lines, money in one place,
/// and colour that means something. Colour never carries the meaning alone: every coloured number has a word
/// next to it (عليه / مسدد), so the screen still reads on a bad monitor or for someone who cannot tell red from green.

/// A column: a title, a share of the width (or a fixed width) and how its numbers line up.
class AlCol {
  const AlCol(this.title, {this.flex = 3, this.width, this.align = TextAlign.start});
  final String title;
  final int flex;
  final double? width;
  final TextAlign align;
}

/// Tones, not colours: the same meaning looks the same on every screen.
enum Tone { ok, bad, warn, mute }

Color toneColor(Tone t) => switch (t) {
      Tone.ok => Brand.ok,
      Tone.bad => Brand.danger,
      Tone.warn => Brand.warn,
      Tone.mute => Brand.mute,
    };

/// A short word in a coloured chip: «مسدد»، «عليه»، «ملغاة».
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.text, this.tone, {super.key, this.dense = false});
  final String text;
  final Tone tone;
  final bool dense;
  @override
  Widget build(BuildContext context) {
    final c = toneColor(tone);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 2 : 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6), border: Border.all(color: c.withValues(alpha: 0.35))),
      child: Text(text, style: TextStyle(fontSize: dense ? 11 : 12, fontWeight: FontWeight.w700, color: c)),
    );
  }
}

/// Money in a table cell: same font, aligned figures, one colour rule.
class MoneyCell extends StatelessWidget {
  const MoneyCell(this.text, {super.key, this.tone, this.bold = false, this.align = TextAlign.center});
  final String text;
  final Tone? tone;
  final bool bold;
  final TextAlign align;
  @override
  Widget build(BuildContext context) => Text(text, textAlign: align, maxLines: 1, overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 14, fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
        color: tone == null ? null : toneColor(tone!), fontFeatures: const [FontFeature.tabularFigures()]));
}

/// The table itself: header, numbered rows, zebra, a hover highlight and an optional totals row.
class AlTable extends StatelessWidget {
  const AlTable({super.key, required this.cols, required this.rows, this.numbered = true, this.rowKeys,
    this.onTap, this.selectedIndex = -1, this.footer, this.emptyText, this.rowHeight = 48});
  final List<AlCol> cols;
  final List<List<Widget>> rows;
  final bool numbered;
  final List<Key>? rowKeys;
  final void Function(int index)? onTap;
  final int selectedIndex;
  final List<Widget>? footer;
  final String? emptyText;
  final double rowHeight;

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      _head(),
      Expanded(child: rows.isEmpty
        ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(emptyText ?? 'مفيش حاجة هنا.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54))))
        : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(context, i))),
      if (footer != null) _footerRow(),
    ]);
  }

  Widget _cell(AlCol c, Widget child) => c.width != null ? SizedBox(width: c.width, child: child) : Expanded(flex: c.flex, child: child);

  Widget _head() => Container(
        height: 40,
        color: Brand.soft,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          if (numbered) const SizedBox(width: 36, child: Text('#', textAlign: TextAlign.center, style: _headStyle)),
          for (final c in cols) _cell(c, Text(c.title, textAlign: c.align, maxLines: 1, overflow: TextOverflow.ellipsis, style: _headStyle)),
        ]),
      );

  Widget _row(BuildContext context, int i) {
    final selected = i == selectedIndex;
    return Material(
      key: rowKeys != null && i < rowKeys!.length ? rowKeys![i] : null,
      color: selected ? Brand.soft.withValues(alpha: 0.75) : (i.isEven ? Colors.white : Brand.zebra),
      child: InkWell(
        hoverColor: Brand.soft.withValues(alpha: 0.5),
        onTap: onTap == null ? null : () => onTap!(i),
        child: Container(
          height: rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Brand.hair)),
          ),
          child: Row(children: [
            if (numbered) SizedBox(width: 36, child: Text('${i + 1}', textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Colors.black45, fontFeatures: [FontFeature.tabularFigures()]))),
            for (var k = 0; k < cols.length; k++) _cell(cols[k], rows[i][k]),
          ]),
        ),
      ),
    );
  }

  Widget _footerRow() => Container(
        height: 44,
        color: Brand.soft,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          if (numbered) const SizedBox(width: 36),
          for (var k = 0; k < cols.length; k++) _cell(cols[k], footer![k]),
        ]),
      );

  static const _headStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Brand.navy);
}
