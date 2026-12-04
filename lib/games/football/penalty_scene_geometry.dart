import 'dart:math' as math;
import 'dart:ui';

/// Screen projection shared by the local and network penalty arenas.
/// Aim still uses normalized coordinates inside [goalFor].
class PenaltySceneGeometry {
  const PenaltySceneGeometry(this.size, this.goal);

  final Size size;
  final Rect goal;

  static Rect goalFor(Size size) {
    final width = math.min(size.width * .46, size.height * .86);
    final height = width / 2.35;
    return Rect.fromLTWH(
      (size.width - width) / 2,
      size.height * .39 - height,
      width,
      height,
    );
  }

  double get goalLine => goal.bottom;
  double get rearScale => .82;
  double get pitchBack => goalLine - goal.height * .14;
  double get keeperGround => goalLine + goal.height * .18;

  Rect get netBack {
    final bottom = pitchBack;
    final width = goal.width * rearScale;
    final height = goal.height * rearScale;
    return Rect.fromLTWH(
      goal.center.dx - width / 2,
      bottom - height,
      width,
      height,
    );
  }

  // Turf coordinates spread toward the camera; both touchlines and markings
  // therefore converge on the same axis instead of being screen-space boxes.
  Offset turf(double x, double depth) {
    final y = pitchBack + (size.height - pitchBack) * depth;
    final atGoal = (goalLine - pitchBack) / (size.height - pitchBack);
    final halfWidth = size.width * (.47 + .20 * (depth - atGoal));
    return Offset(goal.center.dx + x * halfWidth, y);
  }
}
