import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'theme.dart';

/// Where the main menu sits: on the right (side menu, can be hidden with one click) or on top.
/// Kept per PC, so the owner can set the cashier PC differently.
class MenuPrefs extends ChangeNotifier {
  bool top = false, hidden = false;
  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      top = p.getString('menuPos') == 'top';
      hidden = p.getBool('menuHidden') ?? false;
      notifyListeners();
    } catch (_) {}
  }
  Future<void> setTop(bool v) async { top = v; notifyListeners(); await _save(); }
  Future<void> toggleHidden() async { hidden = !hidden; notifyListeners(); await _save(); }
  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('menuPos', top ? 'top' : 'right');
      await p.setBool('menuHidden', hidden);
    } catch (_) {}
  }
}

final menuPrefs = MenuPrefs();

/// Thin strip beside the side menu: click to hide or show it.
class MenuHandle extends StatelessWidget {
  const MenuHandle({super.key});
  @override
  Widget build(BuildContext context) => InkWell(
        key: const Key('menuToggle'),
        onTap: menuPrefs.toggleHidden,
        child: Tooltip(
          message: menuPrefs.hidden ? 'إظهار القائمة' : 'إخفاء القائمة',
          child: Container(width: 18, color: Colors.black12, alignment: Alignment.center,
              // RTL: the menu is on the right, so the arrow points right (hide) / left (show)
              child: Icon(menuPrefs.hidden ? Icons.chevron_left : Icons.chevron_right, size: 18)),
        ),
      );
}

/// Menu as a bar on top: the same pages as buttons, plus the extra icons at the end.
class TopMenuBar extends StatefulWidget {
  const TopMenuBar({super.key, required this.items, required this.selected, required this.onSelect, this.leading, this.trailing = const []});
  final List<(String, IconData)> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final Widget? leading;
  final List<Widget> trailing;
  @override
  State<TopMenuBar> createState() => _TopMenuBarState();
}

class _TopMenuBarState extends State<TopMenuBar> {
  final _c = ScrollController();
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _c.addListener(_upd);
    WidgetsBinding.instance.addPostFrameCallback((_) => _upd());
  }

  /// There is more to see when the strip scrolls and we are not at its end yet (RTL: the end is the left side).
  void _upd() {
    if (!_c.hasClients) return;
    final p = _c.position;
    final m = p.maxScrollExtent > 8 && p.pixels < p.maxScrollExtent - 8;
    if (m != _more) setState(() => _more = m);
  }

  @override
  void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Material(
        key: const Key('topMenu'),
        color: Brand.navy,
        child: SizedBox(height: 56, child: Row(children: [
          if (widget.leading != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: widget.leading),
          Expanded(child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) { WidgetsBinding.instance.addPostFrameCallback((_) => _upd()); return false; },
            child: Stack(children: [
              ListView(controller: _c, scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8), children: [
                for (var n = 0; n < widget.items.length; n++)
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: Material(
                    color: n == widget.selected ? Brand.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      key: Key('nav-${widget.items[n].$1}'), borderRadius: BorderRadius.circular(8), onTap: () => widget.onSelect(n),
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
                        Icon(widget.items[n].$2, color: Colors.white, size: 18), const SizedBox(width: 6),
                        Text(widget.items[n].$1, style: const TextStyle(color: Colors.white)),
                      ])),
                    ),
                  )),
              ]),
              if (_more) PositionedDirectional(end: 0, top: 0, bottom: 0, child: Tooltip(
                message: 'فيه بنود تانية في القايمة',
                child: InkWell(
                  key: const Key('menuMore'),
                  // the lazy list learns its real extent only as children build, so one animateTo can land short; keep going until the end stays put
                  onTap: () async {
                    for (var tries = 0; tries < 25 && _c.hasClients && _c.position.pixels < _c.position.maxScrollExtent - 8; tries++)
                      await _c.animateTo(_c.position.maxScrollExtent, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(gradient: LinearGradient(colors: [Brand.navy.withValues(alpha: 0), Brand.navy])),
                    child: const Icon(Icons.chevron_left, color: Colors.white, size: 22),
                  ),
                ),
              )),
            ]),
          )),
          ...widget.trailing,
          const SizedBox(width: 6),
        ])),
      );
}
