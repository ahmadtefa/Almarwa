import 'package:flutter/material.dart';

import '../scroll_area.dart';
import '../theme.dart';

/// One look for every list in the program: a real header row, numbered rows, zebra lines, money in one place,
/// and colour that means something. Colour never carries the meaning alone: every coloured number has a word
/// next to it (عليه / مسدد), so the screen still reads on a bad monitor or for someone who cannot tell red from green.
/// The same colours and the same contrast are used in the light and the dark theme.

/// A column: a title, a share of the width (or a fixed width) and how its numbers line up.
class AlCol {
  const AlCol(this.title, {this.flex = 3, this.width, this.align = TextAlign.start});
  final String title;
  final int flex;
  final double? width;
  final TextAlign align;
}

/// Tones, not colours: the same meaning looks the same on every screen.
/// green = earned or settled, red = a debt or a loss, orange = something to watch, grey = cancelled or idle.
enum Tone { ok, bad, warn, mute }

bool _isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

/// The colour for a tone, in the shade that stays readable on the current theme.
Color toneColor(Tone t, {bool dark = false}) => dark
    ? switch (t) {
        Tone.ok => const Color(0xFF4ADE80),
        Tone.bad => const Color(0xFFF87171),
        Tone.warn => const Color(0xFFFBBF24),
        Tone.mute => const Color(0xFFC7D3E3),
      }
    : switch (t) {
        Tone.ok => Brand.ok,
        Tone.bad => Brand.danger,
        Tone.warn => Brand.warn,
        // الرمادي الفاتح كان بيتقرا بصعوبة على الشاشة وعلى الطبعات؛ بقى أغمق وبيتحسب في تست التباين
        Tone.mute => const Color(0xFF4B5563),
      };

/// The same, decided from the widget's own theme.
Color toneColorOf(BuildContext c, Tone t) => toneColor(t, dark: _isDark(c));

/// Small print under a name: readable on the light page and on the dark one.
Color mutedText(BuildContext c) => _isDark(c) ? const Color(0xFFB9C6D8) : Brand.textSecondary;

/// Even smaller print: row numbers, hints.
Color faintText(BuildContext c) => _isDark(c) ? const Color(0xFFB9C6D8) : const Color(0xFF4B5563);

/// The header strip of a table.
Color headBg(BuildContext c) => _isDark(c) ? const Color(0xFF1F3A5C) : Brand.soft;

/// Header text.
Color headFg(BuildContext c) => _isDark(c) ? Colors.white : Brand.navy;

/// A row's background: plain and zebra, in both themes.
Color rowBg(BuildContext c, int i) {
  if (_isDark(c)) return i.isEven ? const Color(0xFF16263C) : const Color(0xFF1A2C45);
  return i.isEven ? Colors.white : Brand.zebra;
}

/// A short word in a coloured chip: «مسدد»، «عليه»، «ملغاة».
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.text, this.tone, {super.key, this.dense = false});
  final String text;
  final Tone tone;
  final bool dense;
  @override
  Widget build(BuildContext context) {
    final c = toneColorOf(context, tone);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: dense ? 2 : 3),
      decoration: BoxDecoration(color: c.withValues(alpha: _isDark(context) ? 0.18 : 0.12), borderRadius: BorderRadius.circular(6), border: Border.all(color: c.withValues(alpha: 0.45))),
      child: Text(text, style: TextStyle(fontSize: dense ? 11 : 12, fontWeight: FontWeight.w700, color: c)),
    );
  }
}

/// Money in a table cell: same font, aligned figures, one colour rule.
class MoneyCell extends StatelessWidget {
  const MoneyCell(this.text, {super.key, this.tone, this.bold = false, this.align = TextAlign.center, this.size = 14});
  final String text;
  final Tone? tone;
  final bool bold;
  final TextAlign align;
  final double size;
  @override
  Widget build(BuildContext context) => Text(text, textAlign: align, maxLines: 1, overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: size, fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
        color: tone == null ? null : toneColorOf(context, tone!), fontFeatures: const [FontFeature.tabularFigures()]));
}

/// A big figure at the top of a screen: what it is, the number, and (when it has one) a short word that says
/// what the colour means. Big and tabular so two screens side by side read at a glance.
class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value, this.tone, this.word, this.icon, this.keyName});
  final String label;
  final String value;
  final Tone? tone;
  final String? word;
  final IconData? icon;
  final String? keyName;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    // a narrow card (a phone, or a squeezed column) drops the word and the icon rather than overflow:
    // the colour still means the same thing, and the number stays readable
    final narrow = box.maxWidth.isFinite && box.maxWidth < 150;
    final c = tone == null ? Theme.of(context).colorScheme.onSurface : toneColorOf(context, tone!);
    return Card(
      key: keyName == null ? null : Key(keyName!),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            if (icon != null && !narrow) ...[Icon(icon, size: 16, color: mutedText(context)), const SizedBox(width: 6)],
            Flexible(child: Text(label, maxLines: narrow ? 2 : 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: mutedText(context)))),
          ]),
          const SizedBox(height: 4),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart,
                child: Text(value, maxLines: 1,
                    style: TextStyle(fontSize: narrow ? 20 : 26, fontWeight: FontWeight.w800, color: c, fontFeatures: const [FontFeature.tabularFigures()])))),
            if (word != null && !narrow) ...[
              const SizedBox(width: 8),
              Padding(padding: const EdgeInsets.only(bottom: 3), child: StatusBadge(word!, tone ?? Tone.mute, dense: true)),
            ],
          ]),
        ]),
      ),
    );
  });
}

/// The strip of figures above a table: as many cards as the screen has figures, wrapping on a phone.
class StatStrip extends StatelessWidget {
  const StatStrip({super.key, required this.cards});
  final List<Widget> cards;
  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      // two per line on a phone, all on one line when there is room; a very narrow column gets one per line
      final max = box.maxWidth.isFinite ? box.maxWidth : MediaQuery.sizeOf(context).width;
      final perLine = max < 260 ? 1 : (max < 420 ? 2 : (max < 720 ? 3 : cards.length));
      final w = (max - (perLine - 1) * 8) / perLine;
      return Wrap(spacing: 8, runSpacing: 8, children: [for (final c in cards) SizedBox(width: w, child: c)]);
    });
  }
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

  // أقل عرض مقروء للعمود المرن، وأعمدة الأرقام والحواف
  static const double _numW = 36, _pad = 8, _minFlex = 96;

  /// عرض كل عمود: الأعمدة الثابتة بعرضها، والباقي بيتقسم على المساحة. لو المساحة مش كفاية،
  /// كل عمود مرن ياخد أقل عرض مقروء والجدول بيتسحب أفقي — بدل ما العمود الأخير على الشمال يتقصّ.
  List<double> _widths(double avail) {
    final minFlex = avail < 600 ? 72.0 : _minFlex; // على الموبايل العمود بيقبل يبقى أضيق
    final fixed = cols.where((c) => c.width != null).fold<double>(0, (a, c) => a + c.width!);
    final flexCols = cols.where((c) => c.width == null).toList();
    final room = avail - (numbered ? _numW : 0) - _pad * 2 - fixed;
    final flexSum = flexCols.fold<int>(0, (a, c) => a + c.flex);
    if (flexCols.isEmpty) return [for (final c in cols) c.width ?? minFlex];
    if (room >= flexCols.length * minFlex && flexSum > 0) return [for (final c in cols) c.width ?? (room * c.flex / flexSum)];
    return [for (final c in cols) c.width ?? minFlex];
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final avail = box.maxWidth.isFinite ? box.maxWidth : 1200.0;
      final w = _widths(avail);
      final total = w.fold<double>(0, (a, b) => a + b) + (numbered ? _numW : 0) + _pad * 2;
      final table = Column(children: [
        _head(context, w),
        Expanded(child: rows.isEmpty
          ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(emptyText ?? 'مفيش حاجة هنا.', textAlign: TextAlign.center, style: TextStyle(color: mutedText(context)))))
          : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => _row(context, i, w))),
        if (footer != null) _footerRow(context, w),
      ]);
      if (total <= avail + 0.5) return table;
      return HScroll(child: SizedBox(width: total, child: table));
    });
  }

  Widget _cell(double width, Widget child) => SizedBox(width: width, child: child);

  Widget _head(BuildContext context, List<double> w) => Container(
        height: 40,
        color: headBg(context),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          if (numbered) SizedBox(width: _numW, child: Text('#', textAlign: TextAlign.center, style: _headStyle(context))),
          for (var k = 0; k < cols.length; k++) _cell(w[k], FittedBox(fit: BoxFit.scaleDown, alignment: cols[k].align == TextAlign.center ? Alignment.center : AlignmentDirectional.centerStart,
            child: Text(cols[k].title, textAlign: cols[k].align, maxLines: 1, style: _headStyle(context)))),
        ]),
      );

  Widget _row(BuildContext context, int i, List<double> w) {
    final selected = i == selectedIndex;
    final sel = Theme.of(context).colorScheme.primaryContainer;
    return Material(
      key: rowKeys != null && i < rowKeys!.length ? rowKeys![i] : null,
      color: selected ? sel.withValues(alpha: 0.75) : rowBg(context, i),
      child: InkWell(
        hoverColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.06),
        onTap: onTap == null ? null : () => onTap!(i),
        child: Container(
          height: rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.6))),
          ),
          child: Row(children: [
            if (numbered) SizedBox(width: _numW, child: Text('${i + 1}', textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: faintText(context), fontFeatures: const [FontFeature.tabularFigures()]))),
            for (var k = 0; k < cols.length; k++) _cell(w[k], rows[i][k]),
          ]),
        ),
      ),
    );
  }

  Widget _footerRow(BuildContext context, List<double> w) => Container(
        height: 44,
        color: headBg(context),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          if (numbered) const SizedBox(width: _numW),
          for (var k = 0; k < cols.length; k++) _cell(w[k], footer![k]),
        ]),
      );

  TextStyle _headStyle(BuildContext context) => TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: headFg(context));
}
