import 'dart:convert';
import 'package:almarwa_lite/api.dart';
import 'package:almarwa_lite/screens/users.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response js(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> user(int id, String name, String role, {bool mustChange = false}) => {
      'id': id, 'username': name, 'fullName': name, 'role': role, 'job': role, 'perms': <String>[],
      'active': true, 'mustChangePassword': mustChange, 'hasBadge': false,
    };

void main() {
  testWidgets('the users screen shows which account still signs in with the shipped password', (t) async {
    t.view.physicalSize = const Size(520, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final client = MockClient((req) async {
      if (req.url.path == '/users') {
        return js([
          user(1, 'admin', 'OWNER', mustChange: true),
          user(2, 'son', 'OWNER'),
          user(3, 'ali', 'CASHIER'),
        ]);
      }
      return js([]);
    });
    final api = Api('http://x', client: client)..token = 't';
    await t.pumpWidget(MaterialApp(locale: const Locale('ar'), home: Scaffold(body: UsersScreen(api: api))));
    await t.pumpAndSettle();

    // الحساب اللي لسه على الافتراضية بيبان، والحسابات التانية لأ
    expect(find.textContaining('لسه بكلمة المرور الافتراضية'), findsOneWidget);
    expect(find.textContaining('admin'), findsWidgets);
  });
}
