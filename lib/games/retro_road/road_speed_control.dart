import 'dart:math' as math;

/// Solo road pace, in existing normalized distance per reference tick. The two
/// players in a LAN/Internet race still share the host's automatic pace.
class RoadSpeedControl {
  static const idlePace = .0105;
  static const brakePace = .0038;
  static const maxPace = .028;

  double pace = idlePace;

  void reset() => pace = idlePace;

  double step({
    required double seconds,
    required double racePace,
    required bool throttle,
    required bool brake,
  }) {
    if (!seconds.isFinite || seconds <= 0) return pace;
    final cruise = math.max(idlePace, racePace * 1.33).clamp(idlePace, .020);
    final target = brake
        ? brakePace
        : throttle
            ? math.min(cruise * 1.57, maxPace)
            : cruise;
    final blend = 1 - math.exp(-seconds.clamp(0, .09) / (brake ? .09 : .14));
    return pace += (target - pace) * blend;
  }

  /// Rate is bounded and deliberately revs noticeably on phone speakers.
  static double engineRate(double pace) =>
      .73 + .67 * ((pace - brakePace) / (.019 - brakePace)).clamp(0.0, 1.0);
}
