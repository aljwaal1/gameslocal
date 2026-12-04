import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Card artwork independent of the platform font's playing-card coverage.
class CardSuitGlyph extends StatelessWidget {
  const CardSuitGlyph({
    super.key,
    required this.suit,
    required this.size,
    required this.color,
    this.announce = false,
  });

  final String suit;
  final double size;
  final Color color;
  final bool announce;

  @override
  Widget build(BuildContext context) {
    final glyph = SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _CardSuitPainter(suit, color)),
    );
    return announce ? Semantics(label: suitName(suit), child: glyph) : glyph;
  }

  static String suitName(String suit) => switch (suit) {
        '♠' => 'بستوني',
        '♥' => 'قلوب',
        '♦' => 'ألماس',
        '♣' => 'سباتي',
        '★' => 'جوكر',
        _ => suit,
      };
}

class _CardSuitPainter extends CustomPainter {
  const _CardSuitPainter(this.suit, this.color);

  final String suit;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    canvas.drawPath(_suitPath(suit), Paint()..color = color);
    canvas.restore();
  }

  static Path _suitPath(String suit) {
    final path = Path();
    switch (suit) {
      case '♥':
        return path
          ..moveTo(50, 93)
          ..cubicTo(42, 87, 5, 59, 5, 35)
          ..cubicTo(5, 11, 34, 3, 50, 23)
          ..cubicTo(66, 3, 95, 11, 95, 35)
          ..cubicTo(95, 59, 58, 87, 50, 93)
          ..close();
      case '♦':
        return path
          ..moveTo(50, 4)
          ..lineTo(92, 50)
          ..lineTo(50, 96)
          ..lineTo(8, 50)
          ..close();
      case '♠':
        return path
          ..moveTo(50, 5)
          ..cubicTo(62, 18, 92, 35, 92, 55)
          ..cubicTo(92, 75, 73, 84, 55, 71)
          ..cubicTo(56, 83, 62, 88, 67, 94)
          ..lineTo(33, 94)
          ..cubicTo(38, 88, 44, 83, 45, 71)
          ..cubicTo(27, 84, 8, 75, 8, 55)
          ..cubicTo(8, 35, 38, 18, 50, 5)
          ..close();
      case '♣':
        return path
          ..addOval(Rect.fromCircle(center: const Offset(50, 27), radius: 21))
          ..addOval(Rect.fromCircle(center: const Offset(27, 56), radius: 21))
          ..addOval(Rect.fromCircle(center: const Offset(73, 56), radius: 21))
          ..moveTo(44, 48)
          ..lineTo(56, 48)
          ..cubicTo(54, 72, 57, 84, 68, 94)
          ..lineTo(32, 94)
          ..cubicTo(43, 84, 46, 72, 44, 48)
          ..close();
      case '★':
        for (var i = 0; i < 10; i++) {
          final angle = math.pi * (i / 5 - .5);
          final radius = i.isEven ? 47.0 : 20.0;
          final x = 50 + math.cos(angle) * radius;
          final y = 52 + math.sin(angle) * radius;
          if (i == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        return path..close();
      default:
        return path;
    }
  }

  @override
  bool shouldRepaint(covariant _CardSuitPainter oldDelegate) =>
      suit != oldDelegate.suit || color != oldDelegate.color;
}
