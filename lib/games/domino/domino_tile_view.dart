import 'dart:math';

import 'package:flutter/material.dart';

class DominoTile {
  const DominoTile(this.left, this.right);
  final int left;
  final int right;
  int get total => left + right;
  bool get isDouble => left == right;
  bool matches(int value) => left == value || right == value;
  DominoTile flipped() => DominoTile(right, left);
  @override
  String toString() => '$left|$right';
}

class DominoTileView extends StatelessWidget {
  const DominoTileView({
    super.key,
    required this.tile,
    this.compact = false,
    this.playable = false,
    this.lastPlayed = false,
    this.horizontal = false,
    this.scale = 1,
  });
  final DominoTile tile;
  final bool compact;
  final bool playable;
  final bool lastPlayed;
  final bool horizontal;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final baseLongSide = compact ? 54.0 : 78.0;
    final baseShortSide = compact ? 29.0 : 45.0;
    final longSide = baseLongSide * scale;
    final shortSide = baseShortSide * scale;
    final width = horizontal ? longSide : shortSide;
    final height = horizontal ? shortSide : longSide;
    final pipSize = (compact ? 3.2 : 4.0) * scale;
    final borderColor = lastPlayed
        ? const Color(0xFFFFD166)
        : playable
            ? const Color(0xFF38D9A9)
            : const Color(0xFF8E9A94);
    final faces = <Widget>[
      Expanded(child: _PipFace(value: tile.left, pipSize: pipSize)),
      Container(
        width: horizontal ? 1.2 : null,
        height: horizontal ? null : 1.2,
        margin: horizontal
            ? const EdgeInsets.symmetric(vertical: 4)
            : const EdgeInsets.symmetric(horizontal: 4),
        color: const Color(0xFF81958D),
      ),
      Expanded(child: _PipFace(value: tile.right, pipSize: pipSize)),
    ];
    return Semantics(
      label:
          'قطعة ${tile.left} و${tile.right}${playable ? '، متاحة للعب' : ''}',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: width,
        height: height,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFFFFFCF2), Color(0xFFE2E9DD)],
          ),
          borderRadius: BorderRadius.circular(compact ? 7 : 10),
          border: Border.all(
            color: borderColor,
            width: playable || lastPlayed ? 2.3 : 1.1,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: lastPlayed
                  ? const Color(0x66FFD166)
                  : playable
                      ? const Color(0x5500D6A0)
                      : const Color(0x66000000),
              blurRadius: playable || lastPlayed ? 10 : 5,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: horizontal
            ? Row(textDirection: TextDirection.ltr, children: faces)
            : Column(children: faces),
      ),
    );
  }
}

class _PipFace extends StatelessWidget {
  const _PipFace({required this.value, required this.pipSize});
  final int value;
  final double pipSize;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _PipPainter(value: value, pipSize: pipSize),
        child: const SizedBox.expand(),
      );
}

class _PipPainter extends CustomPainter {
  const _PipPainter({required this.value, required this.pipSize});
  final int value;
  final double pipSize;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF102824);
    final radius = min(pipSize, size.shortestSide * .09);
    final l = size.width * .27;
    final r = size.width * .73;
    final t = size.height * .27;
    final cy = size.height * .5;
    final b = size.height * .73;
    final cx = size.width * .5;
    final points = <Offset>[];
    switch (value) {
      case 1:
        points.add(Offset(cx, cy));
        break;
      case 2:
        points.addAll(<Offset>[Offset(l, t), Offset(r, b)]);
        break;
      case 3:
        points.addAll(<Offset>[Offset(l, t), Offset(cx, cy), Offset(r, b)]);
        break;
      case 4:
        points.addAll(
            <Offset>[Offset(l, t), Offset(r, t), Offset(l, b), Offset(r, b)]);
        break;
      case 5:
        points.addAll(<Offset>[
          Offset(l, t),
          Offset(r, t),
          Offset(cx, cy),
          Offset(l, b),
          Offset(r, b)
        ]);
        break;
      case 6:
        points.addAll(<Offset>[
          Offset(l, t),
          Offset(r, t),
          Offset(l, cy),
          Offset(r, cy),
          Offset(l, b),
          Offset(r, b)
        ]);
        break;
    }
    for (final p in points) {
      canvas.drawCircle(p, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PipPainter oldDelegate) =>
      oldDelegate.value != value || oldDelegate.pipSize != pipSize;
}
