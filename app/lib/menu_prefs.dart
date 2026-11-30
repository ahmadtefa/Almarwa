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
class TopMenuBar extends StatelessWidget {
  const TopMenuBar({super.key, required this.items, required this.selected, required this.onSelect, this.leading, this.trailing = const []});
  final List<(String, IconData)> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final Widget? leading;
  final List<Widget> trailing;
  @override
  Widget build(BuildContext context) => Material(
        key: const Key('topMenu'),
        color: Brand.navy,
        child: SizedBox(height: 56, child: Row(children: [
          if (leading != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: leading),
          Expanded(child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8), children: [
            for (var n = 0; n < items.length; n++)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: Material(
                color: n == selected ? Brand.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  key: Key('nav-${items[n].$1}'), borderRadius: BorderRadius.circular(8), onTap: () => onSelect(n),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
                    Icon(items[n].$2, color: Colors.white, size: 18), const SizedBox(width: 6),
                    Text(items[n].$1, style: const TextStyle(color: Colors.white)),
                  ])),
                ),
              )),
          ])),
          ...trailing,
          const SizedBox(width: 6),
        ])),
      );
}
