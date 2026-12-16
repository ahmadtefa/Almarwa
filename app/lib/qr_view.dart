import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// كود QR بسيط من نص (لينك تحميل الشهادة مثلاً)، من غير أي صورة خارجية.
class QrView extends StatelessWidget {
  const QrView({super.key, required this.data, this.size = 180});
  final String data;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size, height: size,
        child: CustomPaint(painter: _QrPainter(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M)),),
      );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.code);
  final QrCode code;
  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(code);
    final n = image.moduleCount;
    final cell = size.width / n;
    final bg = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, bg);
    final fg = Paint()..color = Colors.black;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (image.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + 0.4, cell + 0.4), fg);
      }
    }
  }
  @override
  bool shouldRepaint(covariant _QrPainter old) => old.code != code;
}
