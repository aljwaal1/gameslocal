import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsProperties;

const _navy = Color(0xff0c1928);
const _surface = Color(0xff14283d);
const _ink = Color(0xffecf8ff);
const _muted = Color(0xffbfd3e3);
const _palette = <Color>[
  Color(0xffff8999),
  Color(0xff72ccff),
  Color(0xff63e1bd),
  Color(0xffffbc76),
];

class DotsBoxesMatch extends StatelessWidget {
  const DotsBoxesMatch({
    super.key,
    required this.players,
    required this.scores,
    required this.turnId,
    required this.points,
    required this.edges,
    required this.edgeOwners,
    required this.boxes,
    required this.boxOwners,
    required this.status,
    required this.canPlay,
    required this.onMove,
    this.difficulty,
    this.onQr,
  });

  final List<Map<String, String>> players;
  final Map<String, int> scores;
  final String turnId;
  final List<Offset> points;
  final List<List<int>> edges, boxes;
  final List<String?> edgeOwners, boxOwners;
  final String status;
  final bool canPlay;
  final ValueChanged<int> onMove;
  final String? difficulty;
  final VoidCallback? onQr;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _navy,
        appBar: AppBar(
          backgroundColor: _navy,
          foregroundColor: _ink,
          title: const Text('المربعات'),
          actions: [
            if (onQr != null)
              IconButton(
                tooltip: 'QR للمتصفح',
                icon: const Icon(Icons.qr_code_2_rounded),
                onPressed: onQr,
              ),
          ],
        ),
        body: SafeArea(child: LayoutBuilder(builder: (context, viewport) {
          final wide = viewport.maxWidth >= 520 &&
              viewport.maxWidth > viewport.maxHeight * 1.4;
          final board = Expanded(child: LayoutBuilder(builder: (context, area) {
            final side = math.min(area.maxWidth, area.maxHeight);
            return Center(
              child: DotsBoxesBoard(
                side: side,
                points: points,
                edges: edges,
                edgeOwners: edgeOwners,
                boxes: boxes,
                boxOwners: boxOwners,
                players: players,
                onMove: canPlay ? onMove : null,
              ),
            );
          }));
          final hud = _statusPanel(context, wide: wide);
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: wide
                ? Row(children: [
                    board,
                    SizedBox(
                      width:
                          (viewport.maxWidth * .37).clamp(180, 280).toDouble(),
                      child: hud,
                    ),
                  ])
                : Column(children: [hud, const SizedBox(height: 6), board]),
          );
        })),
      );

  Widget _statusPanel(BuildContext context, {required bool wide}) {
    final occupied = boxOwners.where((v) => v != null).length;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _surface,
        border: Border.all(color: const Color(0xff335674)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                status,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w800, color: _ink),
              ),
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              alignment: WrapAlignment.center,
              children: [
                for (var i = 0; i < players.length; i++)
                  _score(players[i], _palette[i % _palette.length], wide: wide),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'المربعات المكتملة: $occupied من ${boxes.length}'
              '${difficulty == null ? '' : ' · $difficulty'}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: _muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _score(Map<String, String> player, Color color, {required bool wide}) {
    final current = player['id'] == turnId;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: current ? .17 : .07),
        border: Border.all(color: color.withValues(alpha: current ? .85 : .30)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(current ? Icons.play_arrow_rounded : Icons.circle,
              size: 12, color: color),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 78 : 90),
            child: Text(player['name'] ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: _ink)),
          ),
          const SizedBox(width: 5),
          Text('${scores[player['id']] ?? 0}',
              style: TextStyle(fontWeight: FontWeight.w900, color: color)),
        ]),
      ),
    );
  }
}

class DotsBoxesBoard extends StatelessWidget {
  const DotsBoxesBoard({
    super.key,
    required this.side,
    required this.points,
    required this.edges,
    required this.edgeOwners,
    required this.boxes,
    required this.boxOwners,
    required this.players,
    this.onMove,
  });
  final double side;
  final List<Offset> points;
  final List<List<int>> edges, boxes;
  final List<String?> edgeOwners, boxOwners;
  final List<Map<String, String>> players;
  final ValueChanged<int>? onMove;

  void _tap(Offset logical) {
    if (onMove == null || side <= 0) return;
    final point = logical * (700 / side);
    var distance = 31.0 * 31.0;
    int? nearest;
    for (var i = 0; i < edges.length; i++) {
      final a = points[edges[i][0]];
      final v = points[edges[i][1]] - a;
      final w = point - a;
      final t = (w.dx * v.dx + w.dy * v.dy) / v.distanceSquared;
      // Choosing the midpoint region avoids ambiguity where edges meet.
      if (t < .16 || t > .84) continue;
      final d = (w - v * t).distanceSquared;
      if (d < distance) {
        nearest = i;
        distance = d;
      }
    }
    if (nearest != null && edgeOwners[nearest] == null) onMove!(nearest);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp:
            onMove == null ? null : (details) => _tap(details.localPosition),
        child: CustomPaint(
          size: Size.square(side),
          painter: _DotsBoardPainter(
            points,
            edges,
            edgeOwners,
            boxes,
            boxOwners,
            players,
            onMove,
          ),
        ),
      );
}

class _DotsBoardPainter extends CustomPainter {
  _DotsBoardPainter(this.points, this.edges, List<String?> edgeOwners,
      this.boxes, List<String?> boxOwners, this.players, this.onMove)
      : edgeOwners = List.unmodifiable(edgeOwners),
        boxOwners = List.unmodifiable(boxOwners);
  final List<Offset> points;
  final List<List<int>> edges, boxes;
  final List<String?> edgeOwners, boxOwners;
  final List<Map<String, String>> players;
  final ValueChanged<int>? onMove;

  Color? _color(String? id) {
    if (id == null) return null;
    final i = players.indexWhere((p) => p['id'] == id);
    return i < 0 ? null : _palette[i % _palette.length];
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.scale(size.width / 700);
    const panel = Rect.fromLTWH(4, 4, 692, 692);
    final frame = RRect.fromRectAndRadius(panel, const Radius.circular(26));
    canvas.drawRRect(
        frame,
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xff203952), Color(0xff13283c)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(panel));
    canvas.drawRRect(
        frame,
        Paint()
          ..color = const Color(0xff456782)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < boxes.length; i++) {
      final color = _color(boxOwners[i]);
      if (color == null) continue;
      final a = points[boxes[i].first];
      final b = points[boxes[i].last];
      final rect =
          Rect.fromPoints(a + const Offset(9, 9), b - const Offset(9, 9));
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(14)),
          paint
            ..color = color.withValues(alpha: .27)
            ..style = PaintingStyle.fill);
      final center = rect.center;
      final tick = Path()
        ..moveTo(center.dx - 12, center.dy)
        ..lineTo(center.dx - 3, center.dy + 9)
        ..lineTo(center.dx + 14, center.dy - 10);
      canvas.drawPath(
          tick,
          paint
            ..color = color
            ..strokeWidth = 5
            ..style = PaintingStyle.stroke);
    }
    for (var i = 0; i < edges.length; i++) {
      final a = points[edges[i][0]];
      final b = points[edges[i][1]];
      final color = _color(edgeOwners[i]);
      if (color == null) {
        canvas.drawLine(
            a,
            b,
            paint
              ..color = const Color(0xff708da4)
              ..strokeWidth = 4
              ..style = PaintingStyle.stroke);
      } else {
        canvas.drawLine(
            a,
            b,
            paint
              ..color = color
              ..strokeWidth = 12
              ..style = PaintingStyle.stroke);
      }
    }
    for (final point in points) {
      canvas.drawCircle(
          point,
          11,
          paint
            ..color = const Color(0xffdceefa)
            ..style = PaintingStyle.fill);
      canvas.drawCircle(
          point,
          11,
          paint
            ..color = const Color(0xff0d1d2d)
            ..strokeWidth = 3
            ..style = PaintingStyle.stroke);
    }
    canvas.restore();
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
        if (onMove == null || size.isEmpty) return const [];
        final factor = size.width / 700;
        return [
          for (var i = 0; i < edges.length; i++)
            if (edgeOwners[i] == null) _target(i, factor),
        ];
      };

  CustomPainterSemantics _target(int i, double factor) {
    final start = edges[i][0];
    final a = points[start];
    final b = points[edges[i][1]];
    final horizontal = a.dy == b.dy;
    return CustomPainterSemantics(
      rect: Rect.fromCenter(
        center: (a + b) * (.5 * factor),
        width: (horizontal ? 72 : 50) * factor,
        height: (horizontal ? 50 : 72) * factor,
      ),
      properties: SemanticsProperties(
        label:
            'خط ${horizontal ? 'أفقي' : 'عمودي'}، صف ${start ~/ 6 + 1}، عمود ${start % 6 + 1}',
        textDirection: TextDirection.rtl,
        button: true,
        onTap: () => onMove?.call(i),
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _DotsBoardPainter oldDelegate) => true;

  @override
  bool shouldRebuildSemantics(covariant _DotsBoardPainter oldDelegate) => true;
}
