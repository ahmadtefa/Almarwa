import 'camera_scan_api.dart';

/// نسخة الويندوز: مفيش محرك كاميرا، فالزرار مش بيظهر أصلاً.
Future<CameraEngine?> createCameraEngine() async => null;

/// على الويندوز مفيش كاميرا في البرنامج.
bool get cameraScanEnabled => false;

/// على الويندوز مفيش كاميرا، فمفيش صوت ليها.
void cameraBeep() {}
