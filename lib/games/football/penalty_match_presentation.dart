import 'package:flutter/material.dart';

import 'penalty_scene_3d.dart';
import 'penalty_scene_geometry.dart';

/// The same swipe is interpreted identically in every gameplay mode.
class PenaltySwipe {
  const PenaltySwipe(
      {required this.aim, required this.power, required this.curve});

  factory PenaltySwipe.resolve(Offset start, Offset end, Size field) {
    final delta = end - start;
    final goal = PenaltySceneGeometry.goalFor(field);
    final length = (delta.distance / (field.height * .88)).clamp(0.0, 1.0);
    return PenaltySwipe(
      aim: Offset(
        ((end.dx - goal.left) / goal.width).clamp(.02, .98).toDouble(),
        ((end.dy - goal.top) / goal.height).clamp(.03, .97).toDouble(),
      ),
      power: .52 + .48 * length,
      curve: (delta.dx / field.width * 1.65).clamp(-.45, .45).toDouble(),
    );
  }

  final Offset aim;
  final double power, curve;
}

Color penaltyPowerColor(double power) => power > .92
    ? const Color(0xFFFF8576)
    : power >= .68
        ? const Color(0xFF70F5C1)
        : const Color(0xFF79DCFF);

/// Canvas feedback only: no outcomes or gameplay state are read by this guide.
class PenaltyAimGuide {
  const PenaltyAimGuide(this.camera);
  final PenaltyCamera3D camera;

  void paint(Canvas canvas,
      {required Offset aim,
      required double power,
      required double curve,
      required bool preview,
      bool readyTarget = true}) {
    final ball = camera.project(PenaltyCamera3D.ballSpot);
    final goal = camera.goal;
    final target = Offset(
      goal.left + aim.dx * goal.width,
      goal.top + aim.dy * goal.height,
    );
    final radius = (goal.height * .102).clamp(4.0, 8.0);
    final ballRadius =
        (camera.pixelsPerMetre(PenaltyCamera3D.ballSpot.z) * .11 + 3)
            .clamp(5.0, 11.0);
    const ice = Color(0xFF83D9FF);
    final tint = preview ? penaltyPowerColor(power) : ice;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = ice.withAlpha(170);
    // A broken circle leaves the actual ball visible under the finger.
    final ballBounds = Rect.fromCircle(center: ball, radius: ballRadius);
    for (var i = 0; i < 4; i++) {
      canvas.drawArc(ballBounds, i * 1.5708 + .16, 1.24, false, ring);
    }

    if (preview) {
      final dot = Paint();
      final rim = Paint()..color = const Color(0xC305151F);
      for (var i = 1; i <= 12; i++) {
        final t = i / 13;
        final p = camera.project(camera.aimPath(t, aim, power, curve));
        final r = 2.45 - t * .92;
        canvas.drawCircle(p, r + .75, rim);
        canvas.drawCircle(
            p, r, dot..color = tint.withAlpha((153 + t * 94).round()));
      }
      _power(canvas, power: power, color: tint);
    }
    if (!preview && !readyTarget) return;

    // Compact corner brackets scale with the goal; nothing covers the target.
    final scope = Path();
    for (final x in [-1, 1]) {
      for (final y in [-1, 1]) {
        scope
          ..moveTo(target.dx + x * radius, target.dy + y * radius * .43)
          ..lineTo(target.dx + x * radius, target.dy + y * radius)
          ..lineTo(target.dx + x * radius * .43, target.dy + y * radius);
      }
    }
    canvas.drawPath(
        scope,
        ring
          ..color = const Color(0xBD061523)
          ..strokeWidth = 3.6);
    canvas.drawPath(
        scope,
        ring
          ..color = tint.withAlpha(preview ? 255 : 173)
          ..strokeWidth = 1.35);
    canvas.drawCircle(target, preview ? 1.6 : 1.3, Paint()..color = tint);
  }

  void _power(Canvas canvas, {required double power, required Color color}) {
    final size = camera.size;
    final width = (size.width * .39).clamp(36.0, 160.0);
    final base = Rect.fromCenter(
      center: Offset(size.width * .71, size.height * .945),
      width: width,
      height: 5,
    );
    const corner = Radius.circular(3);
    final track = RRect.fromRectAndRadius(base, corner);
    canvas.drawRRect(
        track.inflate(2), Paint()..color = const Color(0xC6051620));
    canvas.drawRRect(track, Paint()..color = const Color(0xFF27424E));
    final fill = Rect.fromLTWH(
        base.left, base.top, base.width * power.clamp(0.0, 1.0), base.height);
    canvas.drawRRect(
        RRect.fromRectAndRadius(fill, corner), Paint()..color = color);
    for (final level in [.68, .92]) {
      final x = base.left + base.width * level;
      canvas.drawLine(
          Offset(x, base.top - 1.4),
          Offset(x, base.bottom + 1.4),
          Paint()
            ..color = const Color(0xE5EFF9FE)
            ..strokeWidth = 1.0);
    }
  }
}

/// A fixed-height result strip. Sudden-death rounds remain visible rather
/// than piling icons into rows that take space away from the pitch.
class PenaltyKickHistory extends StatelessWidget {
  const PenaltyKickHistory(this.results, {super.key});
  final List<PenaltyBallOutcome> results;

  @override
  Widget build(BuildContext context) {
    final skip = results.length > 5 ? results.length - 5 : 0;
    String label(PenaltyBallOutcome outcome) => switch (outcome) {
          PenaltyBallOutcome.goal => 'هدف',
          PenaltyBallOutcome.save => 'تصدّى لها الحارس',
          PenaltyBallOutcome.post => 'القائم',
          PenaltyBallOutcome.miss => 'خارج المرمى',
        };
    return Semantics(
      label: [
        if (skip > 0) 'آخر خمس ركلات',
        for (var i = skip; i < results.length; i++)
          'ركلة ${i + 1}: ${label(results[i])}'
      ].join('، '),
      excludeSemantics: true,
      child: LayoutBuilder(builder: (context, constraints) {
        final slot = constraints.maxWidth / 5;
        final gap = (slot * .16).clamp(0.0, 1.25);
        final diameter = (slot - gap * 2).clamp(0.0, 13.0);
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 5; i++)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: gap),
                child: i + skip < results.length
                    ? _marker(results[i + skip], diameter)
                    : Container(
                        width: diameter,
                        height: diameter,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFF416174)),
                        ),
                      ),
              ),
          ],
        );
      }),
    );
  }

  Widget _marker(PenaltyBallOutcome outcome, double diameter) => Icon(
        outcome == PenaltyBallOutcome.goal
            ? Icons.check_circle_rounded
            : Icons.cancel_rounded,
        size: diameter,
        color: switch (outcome) {
          PenaltyBallOutcome.goal => const Color(0xFF73F3B7),
          PenaltyBallOutcome.save => const Color(0xFF87CFFF),
          PenaltyBallOutcome.post => const Color(0xFFFFD17D),
          PenaltyBallOutcome.miss => const Color(0xFFFF8B88),
        },
      );
}
