import 'dart:math' as math;

import 'road_scene_geometry.dart';

/// The original contact rectangle, measured in gameplay coordinates.
const roadContactHalfWidth = .050;
const roadContactHalfDepth = .066;

bool roadContactAt(double playerX, double carX, double carY) =>
    (playerX - carX).abs() < roadContactHalfWidth &&
    (carY - RoadSceneGeometry.playerY).abs() < roadContactHalfDepth;

/// Test the path of a solo car in a frame, using the same contact rectangle
/// throughout. Checking the axes at different times must not count as a hit.
bool roadContactDuring({
  required double previousPlayerX,
  required double playerX,
  required double carX,
  required double previousCarY,
  required double carY,
}) =>
    roadFirstContact(
      previousPlayerX: previousPlayerX,
      playerX: playerX,
      carX: carX,
      previousCarY: previousCarY,
      carY: carY,
    ) !=
    null;

/// Entry fraction into the contact box, or null if the paths do not overlap.
double? roadFirstContact({
  required double previousPlayerX,
  required double playerX,
  required double carX,
  required double previousCarY,
  required double carY,
}) {
  final horizontal = _overlap(
    previousPlayerX - carX,
    playerX - carX,
    roadContactHalfWidth,
  );
  final vertical = _overlap(
    previousCarY - RoadSceneGeometry.playerY,
    carY - RoadSceneGeometry.playerY,
    roadContactHalfDepth,
  );
  if (horizontal == null || vertical == null) return null;
  final enter = math.max(horizontal.$1, vertical.$1);
  final leave = math.min(horizontal.$2, vertical.$2);
  return enter < leave ? enter : null;
}

(double, double)? _overlap(double a, double b, double radius) {
  if (!a.isFinite || !b.isFinite) return null;
  final delta = b - a;
  if (delta == 0) return a.abs() < radius ? (0, 1) : null;
  final t1 = (-radius - a) / delta;
  final t2 = (radius - a) / delta;
  final enter = math.max(0.0, math.min(t1, t2));
  final leave = math.min(1.0, math.max(t1, t2));
  return enter < leave ? (enter, leave) : null;
}
