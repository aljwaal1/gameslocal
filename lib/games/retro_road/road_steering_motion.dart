import 'dart:math' as math;

typedef RoadSteeringSegment = void Function(
  double fromX,
  double toX,
  double fromFraction,
  double toFraction,
);

/// Race steering at the existing world-space collision plane.
/// A damped steering response is sampled in seconds, not per input event.
class RoadSteeringMotion {
  RoadSteeringMotion({this.response = 18});

  final double response;
  static const minX = .16;
  static const maxX = .84;
  static const neutral = .5;

  double _position = neutral;
  double _target = neutral;
  double _velocity = 0;

  double get position => _position;
  double get target => _target;
  double get lean => (_velocity * .12).clamp(-.55, .55);

  void reset([double x = neutral]) {
    _position = x.isFinite ? x.clamp(minX, maxX) : neutral;
    _target = _position;
    _velocity = 0;
  }

  void aimAt(double x) {
    if (x.isFinite) _target = x.clamp(minX, maxX);
  }

  void step(double dt, {double grip = 1, RoadSteeringSegment? onSegment}) {
    if (!dt.isFinite || dt <= 0) return;
    final seconds = math.min(.09, dt);
    final omega = response * (grip.isFinite ? grip.clamp(.55, 1.0) : 1.0);
    // Sampling the steering trajectory in short slices avoids a long chord
    // putting a car in a lane before it could physically reach that lane.
    final slices = onSegment == null ? 1 : (seconds / .006).ceil();
    final slice = seconds / slices;
    final decay = math.exp(-omega * slice);
    for (var i = 0; i < slices; i++) {
      final before = _position;
      final d = _position - _target;
      final k = _velocity + omega * d;
      final next = _target + (d + k * slice) * decay;
      _velocity = (_velocity - omega * k * slice) * decay;
      _position = next.clamp(minX, maxX);
      if (_position != next) _velocity = 0;
      onSegment?.call(before, _position, i / slices, (i + 1) / slices);
    }
  }
}
