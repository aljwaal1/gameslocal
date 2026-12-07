import 'package:flutter/material.dart';

enum ChessPieceKind {
  king('ملك'),
  queen('وزير'),
  rook('قلعة'),
  bishop('فيل'),
  knight('حصان'),
  pawn('بيدق');

  const ChessPieceKind(this.arabicName);
  final String arabicName;

  static ChessPieceKind fromSymbol(String symbol) => switch (symbol) {
        '♔' || '♚' => king,
        '♕' || '♛' => queen,
        '♖' || '♜' => rook,
        '♗' || '♝' => bishop,
        '♘' || '♞' => knight,
        '♙' || '♟' => pawn,
        _ => throw ArgumentError.value(symbol, 'symbol'),
      };
}

/// A fixed vector silhouette, independent of Android's fallback chess fonts.
class ChessPieceView extends StatelessWidget {
  const ChessPieceView({super.key, required this.symbol, required this.light});

  final String symbol;
  final bool light;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _PiecePainter(
          kind: ChessPieceKind.fromSymbol(symbol),
          light: light,
        ),
        child: const SizedBox.expand(),
      );
}

class _PiecePainter extends CustomPainter {
  const _PiecePainter({required this.kind, required this.light});

  final ChessPieceKind kind;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 40;
    if (scale <= 0) return;
    canvas.save();
    canvas.translate(
        (size.width - scale * 40) / 2, (size.height - scale * 40) / 2);
    canvas.scale(scale);

    final edge = Paint()
      ..color = light ? const Color(0xFF26364A) : const Color(0xFFCEE1E3)
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.6;
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: light
            ? const [Color(0xFFFFFEF8), Color(0xFFFFE5AD)]
            : const [Color(0xFF45536D), Color(0xFF101727)],
      ).createShader(const Rect.fromLTWH(6, 3, 28, 33));
    final accent = Paint()
      ..color = light ? const Color(0xFF675636) : const Color(0xFFABC3CF)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.35;

    void draw(Path p) {
      canvas.drawPath(p, fill);
      canvas.drawPath(p, edge);
    }

    final silhouette = switch (kind) {
      ChessPieceKind.king => Path()
        ..moveTo(17, 5)
        ..lineTo(17, 2)
        ..lineTo(23, 2)
        ..lineTo(23, 5)
        ..lineTo(27, 5)
        ..lineTo(27, 9)
        ..lineTo(23, 9)
        ..lineTo(23, 12)
        ..cubicTo(32, 8, 36, 16, 29, 23)
        ..quadraticBezierTo(26, 26, 27, 31)
        ..lineTo(13, 31)
        ..quadraticBezierTo(14, 26, 11, 23)
        ..cubicTo(4, 16, 8, 8, 17, 12)
        ..lineTo(17, 9)
        ..lineTo(13, 9)
        ..lineTo(13, 5)
        ..close(),
      ChessPieceKind.queen => Path()
        ..moveTo(7, 12)
        ..lineTo(14, 17)
        ..lineTo(13, 8)
        ..lineTo(18, 14)
        ..lineTo(20, 5)
        ..lineTo(23, 14)
        ..lineTo(28, 8)
        ..lineTo(27, 17)
        ..lineTo(33, 12)
        ..lineTo(28, 26)
        ..lineTo(28, 31)
        ..lineTo(12, 31)
        ..lineTo(12, 26)
        ..close(),
      ChessPieceKind.rook => Path()
        ..moveTo(8, 8)
        ..lineTo(14, 8)
        ..lineTo(14, 13)
        ..lineTo(17, 13)
        ..lineTo(17, 8)
        ..lineTo(23, 8)
        ..lineTo(23, 13)
        ..lineTo(26, 13)
        ..lineTo(26, 8)
        ..lineTo(32, 8)
        ..lineTo(32, 17)
        ..lineTo(27, 21)
        ..lineTo(28, 31)
        ..lineTo(12, 31)
        ..lineTo(13, 21)
        ..lineTo(8, 17)
        ..close(),
      ChessPieceKind.bishop => Path()
        ..moveTo(20, 6)
        ..cubicTo(27, 10, 31, 16, 27, 21)
        ..quadraticBezierTo(23, 26, 28, 31)
        ..lineTo(12, 31)
        ..quadraticBezierTo(17, 26, 13, 21)
        ..cubicTo(9, 16, 13, 10, 20, 6)
        ..close(),
      ChessPieceKind.knight => Path()
        ..moveTo(12, 31)
        ..quadraticBezierTo(12, 25, 20, 20)
        ..lineTo(16, 20)
        ..lineTo(10, 24)
        ..lineTo(6, 20)
        ..lineTo(13, 11)
        ..lineTo(15, 5)
        ..lineTo(20, 9)
        ..cubicTo(29, 10, 34, 17, 31, 31)
        ..close(),
      ChessPieceKind.pawn => Path()
        ..moveTo(16, 19)
        ..cubicTo(8, 15, 12, 6, 20, 6)
        ..cubicTo(28, 6, 32, 15, 24, 19)
        ..quadraticBezierTo(23, 26, 29, 31)
        ..lineTo(11, 31)
        ..quadraticBezierTo(17, 26, 16, 19)
        ..close(),
    };
    draw(silhouette);
    if (kind == ChessPieceKind.queen) {
      for (final point in const [
        Offset(7, 11),
        Offset(13, 7),
        Offset(20, 4),
        Offset(28, 7),
        Offset(33, 11),
      ]) {
        draw(Path()..addOval(Rect.fromCircle(center: point, radius: 1.5)));
      }
    } else if (kind == ChessPieceKind.bishop) {
      canvas.drawLine(const Offset(23, 12), const Offset(18, 18), accent);
    } else if (kind == ChessPieceKind.knight) {
      canvas.drawLine(const Offset(16, 14), const Offset(17.5, 14), accent);
    }
    draw(
      Path()
        ..addRRect(RRect.fromRectAndRadius(
          const Rect.fromLTRB(7, 29, 33, 35),
          const Radius.circular(2),
        )),
    );
    canvas.drawLine(const Offset(11, 32), const Offset(29, 32), accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PiecePainter oldDelegate) =>
      oldDelegate.light != light || oldDelegate.kind != kind;
}
