import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/session_lock.dart';

/// قفل الجلسة بالخمول: تنبيه قبل القفل بدقيقة، وقفل يطلب كلمة السر، والمدخلات ما بتضيعش.
void main() {
  http.Response js(Object o, [int code = 200]) =>
      http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json; charset=utf-8'});

  Api apiWith(void Function(Map<String, dynamic> body) onLogin) => Api('http://x', client: MockClient((r) async {
    if (r.url.path == '/auth/login') {
      onLogin(jsonDecode(r.body) as Map<String, dynamic>);
      return js({'token': 'new-token', 'role': 'CASHIER', 'name': 'كاشير', 'perms': ['sell']});
    }
    return js({});
  }));

  testWidgets('تنبيه قبل القفل بدقيقة، وبعدها قفل بيطلب كلمة السر، والفاتورة المفتوحة ما بتضيعش', (t) async {
    SharedPreferences.setMockInitialValues({'lastUsername': 'cash1'});
    Map<String, dynamic>? sent;
    final api = apiWith((b) => sent = b);
    await t.pumpWidget(MaterialApp(home: SessionLock(api: api, idleMinutes: 5,
      child: const Scaffold(body: Padding(padding: EdgeInsets.all(12), child: Column(children: [
        TextField(key: Key('cartLine'), controller: null),
      ]))))));

    // المستخدم بيكتب في الفاتورة
    await t.enterText(find.byKey(const Key('cartLine')), 'زيت ٢ × ٤٥');
    await t.pump();

    // ٤ دقايق خمول: تنبيه بس، مفيش قفل
    await t.pump(const Duration(minutes: 4, seconds: 10));
    expect(find.byKey(const Key('idleWarning')), findsOneWidget);
    expect(find.byKey(const Key('sessionLock')), findsNothing);

    // زرار «أكمل» بيرجّع العدّاد ويشيل التنبيه
    await t.tap(find.byKey(const Key('idleStay')));
    await t.pump();
    expect(find.byKey(const Key('idleWarning')), findsNothing);

    // وبعد ٥ دقايق كاملة: قفل
    await t.pump(const Duration(minutes: 5, seconds: 10));
    expect(find.byKey(const Key('sessionLock')), findsOneWidget);

    // اللي اتكتب في الفاتورة لسه موجود تحت القفل
    final field = t.widget<TextField>(find.byKey(const Key('cartLine')));
    expect(field.controller?.text ?? (t.state<EditableTextState>(find.byType(EditableText).first).widget.controller.text), 'زيت ٢ × ٤٥');

    // الدخول بكلمة السر بيرفع القفل، والمدخلات زي ما هي
    await t.enterText(find.byKey(const Key('lockPass')), 'Cash-2026-y');
    await t.tap(find.byKey(const Key('lockGo')));
    await t.pumpAndSettle();
    expect(sent?['username'], 'cash1');
    expect(sent?['password'], 'Cash-2026-y');
    expect(find.byKey(const Key('sessionLock')), findsNothing);
    expect(api.token, 'new-token');
    expect(find.text('زيت ٢ × ٤٥'), findsOneWidget);
  });

  testWidgets('كلمة سر غلط: القفل بيفضل ويقول السبب', (t) async {
    SharedPreferences.setMockInitialValues({'lastUsername': 'cash1'});
    final api = Api('http://x', client: MockClient((r) async {
      if (r.url.path == '/auth/login') return http.Response(jsonEncode({'message': 'اسم المستخدم أو كلمة السر غير صحيحة.', 'fix': 'جرّب تاني.'}), 401,
        headers: {'content-type': 'application/json; charset=utf-8'});
      return js({});
    }));
    await t.pumpWidget(MaterialApp(home: SessionLock(api: api, idleMinutes: 5, child: const Scaffold(body: Text('الشاشة')))));
    await t.pump(const Duration(minutes: 6));
    expect(find.byKey(const Key('sessionLock')), findsOneWidget);
    await t.enterText(find.byKey(const Key('lockPass')), 'غلط');
    await t.tap(find.byKey(const Key('lockGo')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('sessionLock')), findsOneWidget);
    expect(find.byKey(const Key('lockError')), findsOneWidget);
  });
}
