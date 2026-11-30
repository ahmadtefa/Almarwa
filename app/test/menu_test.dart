import 'package:almarwa_lite/menu_prefs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('menu position and hidden state are remembered', () async {
    final m = MenuPrefs();
    expect(m.top, false);
    await m.setTop(true); await m.toggleHidden();
    final m2 = MenuPrefs(); await m2.load();
    expect(m2.top, true); expect(m2.hidden, true);
  });
  testWidgets('top bar selects pages; handle toggles the side menu', (t) async {
    var sel = -1;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Directionality(textDirection: TextDirection.rtl, child: Column(children: [
      TopMenuBar(items: const [('البيع', Icons.home), ('الأصناف', Icons.list)], selected: 0, onSelect: (n) => sel = n),
      const SizedBox(height: 50, child: MenuHandle()),
    ])))));
    await t.tap(find.byKey(const Key('nav-الأصناف'))); expect(sel, 1);
    final before = menuPrefs.hidden;
    await t.tap(find.byKey(const Key('menuToggle'))); await t.pump();
    expect(menuPrefs.hidden, !before);
  });
}
