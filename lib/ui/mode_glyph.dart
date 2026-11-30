/// The mimic/grimoire mode glyphs: a chest and an open book.
///
/// Material has no treasure chest. The nearest, `inventory_2`, is a
/// cardboard carton with a strip of tape down it — which is what it looked
/// like on the tablet. The desktop hit the same wall from the other side
/// ("emoji chests render as a briefcase blob") and drew its own, so this
/// draws the same shapes on the same 96x80 grid: a domed lid over a body
/// with an accent hasp, and two pages meeting at a spine.
library;

import 'package:flutter/material.dart';

/// A chest (Mimic) or an open book (Grimoire), in the bar's colours.
class ModeGlyph extends StatelessWidget {
  const ModeGlyph({
    super.key,
    required this.chest,
    required this.color,
    required this.accent,
    this.size = 22,
  });

  /// True draws the chest, false the open book.
  final bool chest;
  final Color color;
  final Color accent;

  /// Height in logical pixels; the glyph keeps the desktop's 96:80 ratio.
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size * 96 / 80,
        height: size,
        child: CustomPaint(
          painter: _ModePainter(chest: chest, color: color, accent: accent),
        ),
      );
}

class _ModePainter extends CustomPainter {
  const _ModePainter({
    required this.chest,
    required this.color,
    required this.accent,
  });

  final bool chest;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    // everything below is in the desktop's 96x80 space
    final k = size.height / 80;
    canvas.scale(k);

    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = accent;

    if (chest) {
      // domed lid
      canvas.drawRRect(
        RRect.fromLTRBR(10, 12, 86, 46, const Radius.circular(16)),
        line,
      );
      // body
      canvas.drawRect(const Rect.fromLTRB(10, 40, 86, 72), line);
      // the line where lid meets body
      canvas.drawLine(const Offset(10, 40), const Offset(86, 40), line);
      // hasp
      canvas.drawRect(const Rect.fromLTRB(41, 34, 55, 54), fill);
    } else {
      // two pages meeting at the spine
      canvas.drawPath(
        Path()
          ..moveTo(8, 18)
          ..lineTo(45, 8)
          ..lineTo(45, 62)
          ..lineTo(8, 72)
          ..close(),
        line,
      );
      canvas.drawPath(
        Path()
          ..moveTo(88, 18)
          ..lineTo(51, 8)
          ..lineTo(51, 62)
          ..lineTo(88, 72)
          ..close(),
        line,
      );
      canvas.drawLine(const Offset(48, 8), const Offset(48, 66),
          line..strokeWidth = 5);
      final rule = Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(16, 30), const Offset(38, 24), rule);
      canvas.drawLine(const Offset(58, 24), const Offset(80, 30), rule);
    }
  }

  @override
  bool shouldRepaint(_ModePainter old) =>
      old.chest != chest || old.color != color || old.accent != accent;
}
