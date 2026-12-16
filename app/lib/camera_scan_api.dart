import 'package:flutter/widgets.dart';

/// محرك قراءة الباركود بالكاميرا. على الويندوز مفيش كاميرا في البرنامج: الكاشير بيمسح بالماسح زي ما هو.
abstract class CameraEngine {
  /// بيبدأ الكاميرا. بيرجّع سبب عربي واضح لو مش ممكن، أو null لو شغالة.
  Future<String?> start(void Function(String code) onCode);

  Future<void> stop();

  /// صورة الكاميرا الحية اللي بتتعرض جوه الشاشة.
  Widget preview();
}
