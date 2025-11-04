import 'package:flutter/material.dart';
import 'package:test_flutter_app/models/recognition_model.dart';

class DetectionPainter extends CustomPainter {
  final List<Recognition> recognitions;
  final double originalWidth;
  final double originalHeight;
  final double renderWidth;
  final double renderHeight;
  final double offsetX;
  final double offsetY;

  DetectionPainter({
    required this.recognitions,
    required this.originalWidth,
    required this.originalHeight,
    required this.renderWidth,
    required this.renderHeight,
    required this.offsetX,
    required this.offsetY,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final Paint boxPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..color = Colors.redAccent;

    final Paint bgPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.redAccent;

    // Skala dari gambar asli → render size
    final scaleX = renderWidth / originalWidth;
    final scaleY = renderHeight / originalHeight;

    for (var r in recognitions) {
      // 1. Dari model (320) → original
      final origLeft = r.location.left * (originalWidth / 320);
      final origTop = r.location.top * (originalHeight / 320);
      final origRight = r.location.right * (originalWidth / 320);
      final origBottom = r.location.bottom * (originalHeight / 320);

      // 2. Dari original → render size
      final renderLeft = origLeft * scaleX + offsetX;
      final renderTop = origTop * scaleY + offsetY;
      final renderRight = origRight * scaleX + offsetX;
      final renderBottom = origBottom * scaleY + offsetY;

      final rect = Rect.fromLTRB(
        renderLeft,
        renderTop,
        renderRight,
        renderBottom,
      );
      canvas.drawRect(rect, boxPaint);

      // Label
      final text = '${r.label} ${(r.score * 100).toStringAsFixed(1)}%';
      final textPainter = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();

      final labelHeight = textPainter.height + 6;
      final labelY = renderTop - labelHeight;
      final clampedY = labelY < 0 ? renderTop : labelY;

      canvas.drawRect(
        Rect.fromLTWH(renderLeft, clampedY, textPainter.width + 8, labelHeight),
        bgPaint,
      );
      textPainter.paint(canvas, Offset(renderLeft + 4, clampedY + 3));
    }
  }

  @override
  bool shouldRepaint(covariant DetectionPainter old) => true;
}
