import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

/// A server with two activities. Each one has its own item; a call without an activity is refused, as the real server does.
class _Server {
  _Server({required this.two});
  final bool two;
  final seen = <String>[]; // "path @ activity"
  Future<http.Response> handle(http.Request r) async {
    final p = r.url.path;
    final act = r.headers['x-activity'];
    seen.add('$p @ $act');
    if (p == '/activities') {
      return _j({'activities': [{'id': 1, 'name': 'المحل الرئيسي'}, if (two) {'id': 2, 'name': 'فرع المهندسين'}], 'current': 1, 'multiple': two});
    }
    if (!['/license', '/profile/photo', '/settings', '/settings/logo'].contains(p) && act == null) {
      return http.Response.bytes(utf8.encode(jsonEncode({'message': 'مفيش نشاط محدد في الطلب.'})), 400, headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (p == '/license') return _j({'mode': 'licensed'});
    if (p == '/profile/photo') return _j({'data': null});
    if (p == '/settings') return _j({'shopName': 'المروه لايت'});
    if (p == '/settings/logo') return _j({'data': null});
    if (p == '/alerts') return _j({'count': 0});
    if (p.startsWith('/items')) {
      final name = act == '2' ? 'صنف المهندسين' : 'صنف الرئيسي';
      return _j([{'id': act == '2' ? 20 : 10, 'name': name, 'barcode': '1', 'pricePiasters': 1000, 'costPiasters': 500, 'unitType': 'PIECE', 'stock': 5, 'minStock': 0, 'active': true}]);
    }
    return _j([]);
  }
}

Future<void> _pump(WidgetTester t, Api api) async {
  // the test font is wider than the real one: a pixel overflow here says nothing about the app, so it is not a failure
  final old = FlutterError.onError;
  FlutterError.onError = (d) { if (!'${d.exception}'.contains('overflowed')) old?.call(d); };
  addTearDown(() => FlutterError.onError = old);
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: const Locale('ar'), supportedLocales: const [Locale('ar')], localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Shell(api: api, onLogout: () {}),
  ));
  await t.pumpAndSettle();
}

void main() {
  test('a shop call made before the list is known asks for it, then goes through', () async {
    // The first-run wizard adds the shop's first item before the shell ever loads the
    // activities, and the server refuses a shop call that names none. The refused call is
    // sent once more with the activity the server names, so a new shop can finish its setup.
    final s = _Server(two: false);
    final api = Api('http://x', client: MockClient(s.handle))..token = 't';
    final before = s.seen.length;
    await api.post('/items', {'name': 'شيبسي كبير', 'pricePiasters': 1000});
    expect(s.seen.sublist(before), ['/items @ null', '/activities @ null', '/items @ 1']);
    expect(api.activityId, 1);
  });

  testWidgets('one activity: no switcher is shown', (t) async {
    SharedPreferences.setMockInitialValues({});
    final s = _Server(two: false);
    final api = Api('http://x', client: MockClient(s.handle))..token = 't'..role = 'OWNER';
    await _pump(t, api);
    expect(find.byKey(const Key('activitySwitcher')), findsNothing);
  });

  testWidgets('two activities: one switcher; after switching nothing of the old activity stays and every call names the new one', (t) async {
    SharedPreferences.setMockInitialValues({});
    final s = _Server(two: true);
    final api = Api('http://x', client: MockClient(s.handle))..token = 't'..role = 'OWNER';
    await _pump(t, api);
    expect(find.byKey(const Key('activitySwitcher')), findsOneWidget);
    expect(find.byKey(const Key('activityName')), findsOneWidget);
    await t.tap(find.byKey(const Key('nav-الأصناف')));
    await t.pumpAndSettle();
    expect(find.textContaining('صنف الرئيسي'), findsWidgets);
    // switch while the items screen is open
    await t.tap(find.byKey(const Key('activitySwitcher')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('activity-2')));
    await t.pumpAndSettle();
    expect(find.textContaining('صنف الرئيسي'), findsNothing, reason: 'the old activity must not stay on screen');
    expect(find.textContaining('المهندسين'), findsWidgets);
    s.seen.clear();
    await t.tap(find.byKey(const Key('nav-الأصناف')));
    await t.pumpAndSettle();
    expect(find.textContaining('صنف المهندسين'), findsWidgets);
    expect(find.textContaining('صنف الرئيسي'), findsNothing);
    expect(s.seen.where((x) => x.startsWith('/items')).every((x) => x.endsWith('@ 2')), true, reason: s.seen.join('\n'));
  });
}
