import 'package:flutter/material.dart';

import '../core/spec.dart';

/// Zones and boxes drawn over a picture, all in 0-1 coordinates.
class SceneOverlay extends CustomPainter {
  SceneOverlay({required this.zones, required this.boxes, this.hot = false});

  final List<Zone> zones;
  final List<(String, double, Rect)> boxes;
  final bool hot; // an alert just fired

  static const _zone = Color(0xFFFBBF24), _box = Color(0xFF38BDF8), _alert = Color(0xFFF87171);

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(Offset p) => Offset(p.dx * size.width, p.dy.clamp(0, 1) * size.height);
    final zoneColor = hot ? _alert : _zone;
    for (final z in zones) {
      final stroke = Paint()
        ..color = zoneColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      if (z.isLine) {
        canvas.drawLine(at(z.points.first), at(z.points.last), stroke..strokeWidth = 3);
        continue;
      }
      final path = Path()..addPolygon([for (final p in z.points) at(p)], true);
      canvas.drawPath(path, Paint()..color = zoneColor.withValues(alpha: .14));
      canvas.drawPath(path, stroke);
    }
    for (final (label, score, r) in boxes) {
      final box = Rect.fromLTRB(
        r.left * size.width,
        r.top * size.height,
        r.right * size.width,
        r.bottom * size.height, //
      );
      canvas.drawRect(
        box,
        Paint()
          ..color = _box
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final text = TextPainter(
        text: TextSpan(
          text: '$label ${(score * 100).round()}%',
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Color(0xFF05202E),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final top = (box.top - text.height - 4).clamp(0.0, size.height);
      final left = box.left.clamp(0.0, (size.width - text.width - 8).clamp(0.0, size.width));
      canvas.drawRect(Rect.fromLTWH(left, top, text.width + 8, text.height + 4), Paint()..color = _box);
      text.paint(canvas, Offset(left + 4, top + 2));
    }
  }

  @override
  bool shouldRepaint(SceneOverlay old) => true;
}
