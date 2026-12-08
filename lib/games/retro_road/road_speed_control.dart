import 'dart:math' as math;

/// A solo preference. Pedals remain momentary overrides in all profiles.
enum RoadCruiseProfile {
  relaxed(.72),
  standard(1),
  sport(1.22);

  const RoadCruiseProfile(this.multiplier);
  final double multiplier;
}

/// Solo road pace, in existing normalized distance per reference tick. The two
/// players in a LAN/Internet race still share the host's automatic pace.
class RoadSpeedControl {
  static const idlePace = .0105;
  static const brakePace = .0038;
  static const maxPace = .028;

  double pace = idlePace;

  /// Mean pace in the last tick, used to advance the world continuously.
  double travelPace = idlePace;

  void reset() => travelPace = pace = idlePace;

  double step({
    required double seconds,
    required double racePace,
    required bool throttle,
    required bool brake,
    RoadCruiseProfile profile = RoadCruiseProfile.standard,
  }) {
    if (!seconds.isFinite || seconds <= 0 || !racePace.isFinite) {
      return travelPace = pace;
    }
    final standardCruise =
        math.max(idlePace, racePace * 1.33).clamp(idlePace, .020);
    final cruise = standardCruise * profile.multiplier;
    final target = brake
        ? brakePace
        : throttle
            ? math.min(cruise * 1.57, maxPace)
            : cruise;
    final dtOverTimeConstant = seconds.clamp(0, .09) / (brake ? .09 : .14);
    final blend = 1 - math.exp(-dtOverTimeConstant);
    // Integral of the exponential approach, not the end-of-tick pace.
    final oldPaceWeight = dtOverTimeConstant < 1e-6
        ? 1 - dtOverTimeConstant / 2
        : blend / dtOverTimeConstant;
    travelPace = target + (pace - target) * oldPaceWeight;
    return pace += (target - pace) * blend;
  }

  /// Rate is bounded and deliberately revs noticeably on phone speakers.
  static double engineRate(double pace) =>
      .73 + .67 * ((pace - brakePace) / (maxPace - brakePace)).clamp(0.0, 1.0);
}
