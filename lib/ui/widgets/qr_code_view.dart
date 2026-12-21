import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

/// 矢量二维码绘制组件（基于纯 Dart `qr` 包），供「生成长图」海报底栏使用。
class QrCodeView extends StatelessWidget {
  const QrCodeView({
    super.key,
    required this.data,
    this.size = 76,
    this.foreground = const Color(0xFF111111),
    this.background = const Color(0xFFFFFFFF),
    this.padding = 4,
  });

  final String data;
  final double size;
  final Color foreground;
  final Color background;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final trimmed = data.trim();
    if (trimmed.isEmpty) return SizedBox(width: size, height: size);
    final qr = QrCode.fromData(
      data: trimmed,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final image = QrImage(qr);
    return Container(
      width: size,
      height: size,
      color: background,
      padding: EdgeInsets.all(padding),
      child: CustomPaint(
        painter: _QrPainter(image: image, color: foreground),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter({required this.image, required this.color});

  final QrImage image;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    if (count <= 0) return;
    final cell = size.width / count;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(col * cell, row * cell, cell + 0.25, cell + 0.25),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.color != color;
}
