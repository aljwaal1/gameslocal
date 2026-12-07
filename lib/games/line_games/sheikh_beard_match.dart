import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Presentation only: positions, owners, points and turns come from the
/// existing deterministic line game, including its network snapshots.
class SheikhBeardMatch extends StatelessWidget {
  const SheikhBeardMatch({
    super.key,
    required this.players,
    required this.colors,
    required this.scores,
    required this.points,
    required this.owners,
    required this.guides,
    required this.claimed,
    required this.turnId,
    required this.myId,
    required this.onMove,
    this.result,
    this.botLevel,
  });

  final List<Map<String, String>> players;
  final List<Color> colors;
  final Map<String, int> scores;
  final List<Offset> points;
  final List<int> owners;
  final List<List<int>> guides;
  final Map<String, String> claimed;
  final String turnId;
  final String myId;
  final ValueChanged<int> onMove;
  final String? result;
  final String? botLevel;

  static const _text = Color(0xFFE5F5F6);
  static const _muted = Color(0xFFADCCD2);
  static const _gold = Color(0xFFFFD47A);

  bool get _canPlay => result == null && players.length >= 2 && turnId == myId;

  @override
  Widget build(BuildContext context) {
    // Status stays next to the board on short screens, never above and below.
    return LayoutBuilder(builder: (context, constraints) {
      final landscape = constraints.maxWidth >= 480 &&
          constraints.maxWidth > constraints.maxHeight * 1.5;
      final board = Expanded(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: _board(),
          ),
        ),
      );
      final status = _status();
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF10272F), Color(0xFF0A1823)],
          ),
        ),
        child: SafeArea(
          top: false,
          child: landscape
              ? Row(children: [
                  board,
                  SizedBox(
                    width: math.min(constraints.maxWidth * .42, 300),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: LayoutBuilder(
                          builder: (context, bounds) => FittedBox(
                            fit: BoxFit.scaleDown,
                            child:
                                SizedBox(width: bounds.maxWidth, child: status),
                          ),
                        ),
                      ),
                    ),
                  ),
                ])
              : Column(children: [status, board]),
        ),
      );
    });
  }

  Widget _status() {
    final active = players.indexWhere((player) => player['id'] == turnId);
    final activeName = active < 0 ? '' : players[active]['name'] ?? '';
    final turn = result ??
        (players.length < 2
            ? 'بانتظار لاعب آخر'
            : _canPlay
                ? 'دورك • ظلّل نقطة'
                : 'الدور: $activeName');
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(turn,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: _gold, fontWeight: FontWeight.w900, fontSize: 17)),
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 7,
            runSpacing: 5,
            children: [
              for (var i = 0; i < players.length; i++)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF233944),
                    border: Border.all(
                        color: i == active && result == null
                            ? _gold
                            : Colors.white24),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.circle,
                        color: colors[i % colors.length], size: 12),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        "${players[i]['name']}: ${scores[players[i]['id']] ?? 0}",
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: _text,
                            fontSize: 12,
                            fontWeight: FontWeight.w800),
                      ),
                    ),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            botLevel == null
                ? 'أكمل خطًا مستقيمًا لتحصد نقاطه وتلعب مجددًا'
                : 'المستوى: $botLevel • أكمل خطًا وخذ دورًا إضافيًا',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _board() {
    return LayoutBuilder(builder: (context, constraints) {
      final side = math.min(constraints.maxWidth, constraints.maxHeight);
      final scale = side / 700;
      final target = 66 * scale;
      var row = 1;
      var rowOffset = 0;
      final controls = <Widget>[];
      for (var index = 0; index < points.length; index++) {
        if (index - rowOffset == row) {
          rowOffset = index;
          row++;
        }
        final center = points[index] * scale;
        final owner = owners[index];
        final empty = owner < 0;
        final name = owner >= 0 && owner < players.length
            ? players[owner]['name']
            : null;
        final status = empty ? 'متاحة' : name ?? 'مظللة';
        final canChoose = empty && _canPlay;
        final label = 'نقطة ${index - rowOffset + 1}، صف $row، $status';
        controls.add(Positioned(
          left: center.dx - target / 2,
          top: center.dy - target / 2,
          width: target,
          height: target,
          child: Semantics(
            label: label,
            button: canChoose,
            enabled: canChoose,
            onTap: canChoose ? () => onMove(index) : null,
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTap: canChoose ? () => onMove(index) : null,
              child: const SizedBox.expand(),
            ),
          ),
        ));
      }
      return SizedBox.square(
        dimension: side,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _BeardPainter(
                  points: points,
                  owners: owners,
                  guides: guides,
                  claimed: claimed,
                  players: players,
                  colors: colors,
                ),
              ),
            ),
            ...controls,
          ],
        ),
      );
    });
  }
}

class _BeardPainter extends CustomPainter {
  const _BeardPainter({
    required this.points,
    required this.owners,
    required this.guides,
    required this.claimed,
    required this.players,
    required this.colors,
  });

  final List<Offset> points;
  final List<int> owners;
  final List<List<int>> guides;
  final Map<String, String> claimed;
  final List<Map<String, String>> players;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.scale(size.width / 700);
    final frame = RRect.fromRectAndRadius(
        const Rect.fromLTWH(4, 4, 692, 692), const Radius.circular(32));
    final paint = Paint()..strokeCap = StrokeCap.round;
    canvas.drawRRect(frame, paint..color = const Color(0xFF17353F));
    canvas.drawRRect(
        frame,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFF477983));
    for (final line in guides) {
      canvas.drawLine(
          points[line.first],
          points[line.last],
          paint
            ..strokeWidth = 3
            ..color = const Color(0xFF42626A));
    }
    for (final line in guides) {
      final owner = claimed[line.join('-')];
      if (owner == null) continue;
      final index = players.indexWhere((player) => player['id'] == owner);
      if (index < 0) continue;
      canvas.drawLine(
          points[line.first],
          points[line.last],
          paint
            ..strokeWidth = 11
            ..color = colors[index % colors.length]);
    }
    for (var i = 0; i < points.length; i++) {
      final owner = owners[i];
      final occupied = owner >= 0 && owner < players.length;
      final color =
          occupied ? colors[owner % colors.length] : const Color(0xFFF2FBFA);
      canvas.drawCircle(
          points[i] + const Offset(0, 3),
          18,
          paint
            ..style = PaintingStyle.fill
            ..color = const Color(0xFF0A242D));
      canvas.drawCircle(points[i], 16, paint..color = color);
      canvas.drawCircle(
          points[i],
          16,
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = occupied ? 3 : 2
            ..color =
                occupied ? const Color(0xFFE5F5F6) : const Color(0xFF779D9E));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BeardPainter oldDelegate) => true;
}
