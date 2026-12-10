import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// آخر محاولة إرسال من التلّ للمكتب: وقتها، ونجحت ولا لأ، والسبب لو فشلت.
///
/// بيتحفظ على التلّ نفسه، مش مقروء من المكتب: المحاولة اللي تهم أكتر هي اللي
/// ماوصلتش أصلاً، والمكتب مايقدرش يبلّغ عن طلب مااستلمهوش.
class SendAttempt {
  const SendAttempt({required this.at, required this.ok, this.reason});

  final DateTime at;
  final bool ok;
  final String? reason;

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'ok': ok,
        if (reason != null && reason!.trim().isNotEmpty) 'reason': reason!.trim(),
      };

  static SendAttempt? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at'] ?? ''}');
    if (at == null) return null;
    final reason = '${json['reason'] ?? ''}'.trim();
    return SendAttempt(at: at, ok: json['ok'] == true, reason: reason.isEmpty ? null : reason);
  }
}

/// مكان حفظ آخر محاولة. الواجهة صغيرة عشان الاختبار يشتغل من غير جهاز.
abstract class SendAttemptStore {
  Future<SendAttempt?> read();
  Future<void> write(SendAttempt attempt);
}

/// التخزين الحقيقي على التلّ.
class PrefsSendAttemptStore implements SendAttemptStore {
  const PrefsSendAttemptStore();

  static const _key = 'lastSendAttempt';

  @override
  Future<SendAttempt?> read() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key);
      if (raw == null || raw.isEmpty) return null;
      return SendAttempt.fromJson(jsonDecode(raw));
    } catch (error) {
      // القراءة نفسها مالهاش لازمة لو فشلت، بس الفشل بيتسجل مش بيتبلع.
      debugPrint('LAST SEND: قراءة آخر محاولة إرسال فشلت: $error');
      return null;
    }
  }

  @override
  Future<void> write(SendAttempt attempt) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, jsonEncode(attempt.toJson()));
    } catch (error) {
      // لو الحفظ نفسه فشل، السطر الحالي في الذاكرة لسه بيقول الحقيقة.
      debugPrint('LAST SEND: حفظ آخر محاولة إرسال فشل: $error');
    }
  }
}

/// الوقت اللي بيتكتب في السطر: ساعة:دقيقة، 24 ساعة.
String clockText(DateTime? d) {
  if (d == null) return 'لسه ماحصلش';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}';
}

/// السطر اللي بيتعرض على الشاشة: «آخر محاولة إرسال: 10:52 / نجحت»
/// أو «... / فشلت — السبب».
String lastSendLine(SendAttempt? attempt, {DateTime? now}) {
  if (attempt == null) return 'آخر محاولة إرسال: لسه ماحصلتش';
  final at = clockText(attempt.at);
  final verdict = attempt.ok ? 'نجحت' : 'فشلت';
  final reason = (attempt.reason ?? '').trim();
  if (attempt.ok || reason.isEmpty) return 'آخر محاولة إرسال: $at / $verdict';
  return 'آخر محاولة إرسال: $at / $verdict — $reason';
}

/// سبب فشل الإرسال بكلام التلّ: انقطاع الاتصال ليه كلامه، وأي خطأ تاني بيتبعت
/// زي ما هو عشان مايتوهش.
String sendFailureReason(Object error) {
  if (isOfflineError(error)) return 'مفيش اتصال بالمروه';
  if (error is ApiError) {
    final message = error.message.trim();
    if (message.isNotEmpty) return message;
  }
  return error.toString();
}
