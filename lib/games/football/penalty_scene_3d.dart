import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import 'penalty_motion_timeline.dart';
import 'penalty_scene_geometry.dart';

/// Coordinates are metres: x right, y up, z towards the penalty taker.
class PitchPoint {
  const PitchPoint(this.x, this.y, this.z);
  final double x, y, z;

  PitchPoint operator +(PitchPoint other) =>
      PitchPoint(x + other.x, y + other.y, z + other.z);
  PitchPoint operator -(PitchPoint other) =>
      PitchPoint(x - other.x, y - other.y, z - other.z);
  PitchPoint operator *(double t) => PitchPoint(x * t, y * t, z * t);
  PitchPoint cross(PitchPoint b) =>
      PitchPoint(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x);
  double dot(PitchPoint b) => x * b.x + y * b.y + z * b.z;
  double get length => math.sqrt(dot(this));
  PitchPoint get unit => length == 0 ? this : this * (1 / length);
}

/// Level perspective with a vertical lens shift. The rectangular goal mouth
/// is exactly the normalized aiming surface shared by both rules engines.
class PenaltyCamera3D {
  PenaltyCamera3D(this.size) : goal = PenaltySceneGeometry.goalFor(size) {
    focal = goal.width * cameraZ / goalWidth;
    eyeY = ((size.height * .805 - goal.bottom) / focal +
            ballSpot.y / (cameraZ - ballSpot.z)) /
        (1 / (cameraZ - ballSpot.z) - 1 / cameraZ);
    horizon = goal.bottom - focal * eyeY / cameraZ;
  }
  final Size size;
  final Rect goal;
  static const double cameraZ = 18;
  static const double goalWidth = 7.32;
  static const double goalHeight = 2.44;
  static const ballSpot = PitchPoint(0, .11, 11);
  late final double focal, eyeY, horizon;

  double pixelsPerMetre(double z) => focal / math.max(.1, cameraZ - z);

  Offset project(PitchPoint point) {
    final scale = pixelsPerMetre(point.z);
    return Offset(
        size.width / 2 + point.x * scale, horizon + (eyeY - point.y) * scale);
  }

  PitchPoint ball(double flight, Offset aim, double power, double curve) {
    final t = flight.clamp(0.0, 1.0).toDouble();
    if (t == 0) return ballSpot;
    final target = PitchPoint(
      (aim.dx - .5) * goalWidth,
      (1 - aim.dy) * goalHeight,
      0,
    );
    final arc = math.sin(t * math.pi);
    return ballSpot * (1 - t) +
        target * t +
        PitchPoint(arc * curve * 1.25, arc * (.34 + power * .85), 0);
  }
}

enum PenaltyBallOutcome { goal, save, post, miss }

/// World-space landmarks of the same poses sent to the mesh renderer.
class PenaltyMotionLandmarks {
  const PenaltyMotionLandmarks({
    required this.strikerRoot,
    required this.plantAnkle,
    required this.strikeToe,
    required this.keeperHip,
    required this.keeperLeftGlove,
    required this.keeperRightGlove,
    required this.keeperLeftAnkle,
    required this.keeperRightAnkle,
  });

  final PitchPoint strikerRoot, plantAnkle, strikeToe;
  final PitchPoint keeperHip, keeperLeftGlove, keeperRightGlove;
  final PitchPoint keeperLeftAnkle, keeperRightAnkle;
}

/// A shared software-rendered scene: camera-space perspective, solid
/// articulated meshes, diffuse lighting, depth ordering and ground shadows.
/// The distant stands use the bundled skybox image; gameplay never uses it.
class PenaltyScene3D {
  static ui.Image? _loadedStadium;
  static Future<ui.Image>? _stadiumLoad;

  static Future<ui.Image> loadStadium() {
    final loaded = _loadedStadium;
    if (loaded != null) return SynchronousFuture(loaded);
    return _stadiumLoad ??= _decodeStadium().whenComplete(() {
      _stadiumLoad = null;
    });
  }

  static Future<ui.Image> _decodeStadium() async {
    final bytes =
        await rootBundle.load('assets/football/penalty-stadium-night-v3.webp');
    final codec = await ui.instantiateImageCodec(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
    try {
      return _loadedStadium = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  ui.Picture? _background;
  Size? _size;
  ui.Image? _stadium;

  void dispose() {
    _background?.dispose();
    _background = null;
  }

  /// Derives the visible outcome from the settled game result. Never feeds
  /// back into scoring, input, or networking.
  PitchPoint shotBall(
    PenaltyCamera3D camera,
    PenaltyMotionFrame frame, {
    required Offset aim,
    required Offset keeperAim,
    required double power,
    required double curve,
    required PenaltyBallOutcome outcome,
  }) {
    final legacyFlight = frame.ballFlight;
    if (legacyFlight <= 0) return PenaltyCamera3D.ballSpot;
    // The timeline retains its squared visual channel for older users.
    // Once the boot launches the ball, travel is fast first and then slows.
    final traveled = math.sqrt(legacyFlight);
    final t = traveled * (1 + .12 * (1 - traveled));
    final nominal = camera.ball(1, aim, power, curve);
    const half = PenaltyCamera3D.goalWidth / 2;
    const bar = PenaltyCamera3D.goalHeight;
    const ballRadius = .11;
    final side = nominal.x < 0 ? -1.0 : 1.0;
    final byBar = (nominal.y - bar).abs() < (nominal.x.abs() - half).abs();
    PitchPoint strike;
    PitchPoint rebound;
    switch (outcome) {
      case PenaltyBallOutcome.goal:
        strike = PitchPoint(
          nominal.x.clamp(-half + .15, half - .15),
          nominal.y.clamp(ballRadius, bar - .15),
          0,
        );
        rebound = PitchPoint(
            strike.x * .84, math.max(ballRadius, strike.y - .48), -1.6);
      case PenaltyBallOutcome.save:
        final catchPose = _keeper(
          const PenaltyMotionTimeline()
              .frame(PenaltyMotionTimeline.ballArrival),
          keeperAim,
        );
        final left = catchPose.joint(_Joint.leftHand);
        final right = catchPose.joint(_Joint.rightHand);
        final hand =
            (left - nominal).length < (right - nominal).length ? left : right;
        strike = PitchPoint(hand.x, math.max(ballRadius, hand.y), hand.z + .10);
        rebound = PitchPoint(
          strike.x + (strike.x < 0 ? -.44 : .44),
          math.max(ballRadius, strike.y - .39),
          strike.z + 1.54,
        );
      case PenaltyBallOutcome.post:
        strike = byBar
            ? PitchPoint(nominal.x.clamp(-half, half), bar, .12)
            : PitchPoint(side * half, nominal.y.clamp(ballRadius, bar), .12);
        rebound = PitchPoint(
            strike.x - side * .56, math.max(ballRadius, strike.y - .45), 2.45);
      case PenaltyBallOutcome.miss:
        // Respect an actual near miss; if accuracy rules call an in-mouth line
        // a miss, finish beyond whichever visible edge is closer.
        final outsideSide = nominal.x.abs() >= half + .13;
        final outsideTop = nominal.y >= bar + .13;
        strike = outsideSide || (!outsideTop && !byBar)
            ? PitchPoint(side * math.max(half + .45, nominal.x.abs()),
                math.max(ballRadius, nominal.y), 0)
            : PitchPoint(nominal.x, math.max(bar + .4, nominal.y), 0);
        rebound = PitchPoint(
          strike.x + side * .36,
          math.max(ballRadius, strike.y - .30),
          -2.35,
        );
    }
    if (t >= 1) {
      final follow = frame.keeperLanding;
      final decay = follow * (2 - follow);
      return _mix(strike, rebound, decay);
    }
    final base = camera.ball(t, aim, power, curve);
    // Keep the intended early trajectory. Shift the endpoint continuously
    // as the ball approaches the physical net, hand, or upright.
    final bend = t * t * (3 - 2 * t);
    final ball = base + (strike - nominal) * bend;
    return PitchPoint(ball.x, math.max(ballRadius, ball.y), ball.z);
  }

  PenaltyMotionLandmarks landmarks(PenaltyMotionFrame frame, Offset keeperAim) {
    final striker = _striker(frame);
    final keeper = _keeper(frame, keeperAim);
    return PenaltyMotionLandmarks(
      strikerRoot: striker.root,
      plantAnkle: _ankle(striker, _Joint.leftFoot),
      strikeToe: _ankle(striker, _Joint.rightFoot) +
          striker.vector(const PitchPoint(0, -.028, -.194)),
      keeperHip: keeper.transform(PitchPoint(0, keeper.hips, 0)),
      keeperLeftGlove: keeper.joint(_Joint.leftHand),
      keeperRightGlove: keeper.joint(_Joint.rightHand),
      keeperLeftAnkle: keeper.joint(_Joint.leftFoot),
      keeperRightAnkle: keeper.joint(_Joint.rightFoot),
    );
  }

  void paint(
    Canvas canvas,
    Size size,
    PenaltyMotionFrame frame, {
    required Offset aim,
    required Offset keeperAim,
    required double power,
    required double curve,
    PenaltyBallOutcome? outcome,
    ui.Image? stadium,
  }) {
    if (size.width <= 0 || size.height <= 0) return;
    final camera = PenaltyCamera3D(size);
    if (_background == null || _size != size || !identical(stadium, _stadium)) {
      _background?.dispose();
      _size = size;
      _stadium = stadium;
      final recorder = ui.PictureRecorder();
      _paintVenue(Canvas(recorder), camera, stadium);
      _background = recorder.endRecording();
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawPicture(_background!);

    final keeper = _keeper(frame, keeperAim);
    final player = _striker(frame);
    final ball = outcome == null
        ? camera.ball(frame.ballFlight, aim, power, curve)
        : shotBall(camera, frame,
            aim: aim,
            keeperAim: keeperAim,
            power: power,
            curve: curve,
            outcome: outcome);
    final mesh = _SceneMesh();
    _shadow(canvas, camera, keeper.root, .62, .30, 125);
    _shadow(canvas, camera, player.root, .51, .243, 105);
    _shadow(canvas, camera, ball, .125, .105,
        (133 - ball.y * 23).clamp(40, 130).round());
    _body(mesh, keeper, keeperKit: true);
    _body(mesh, player, keeperKit: false);
    _ball(mesh, ball, frame.ballFlight + frame.keeperLanding * .28);
    mesh.draw(canvas, camera);
    canvas.restore();
  }

  void _paintVenue(Canvas canvas, PenaltyCamera3D cam, ui.Image? stadium) {
    final size = cam.size;
    final pitchRear = cam.project(const PitchPoint(0, 0, -10)).dy;
    final full = Offset.zero & size;
    canvas.drawRect(full, Paint()..color = const Color(0xFF071521));
    if (stadium != null) {
      final imageRect = Rect.fromLTRB(0, 0, size.width, pitchRear + 2);
      final ratio = imageRect.width / imageRect.height;
      final width = math.min(stadium.width.toDouble(), stadium.height * ratio);
      final src = Rect.fromCenter(
        center: Offset(stadium.width / 2, stadium.height / 2),
        width: width,
        height: width / ratio,
      );
      canvas.drawImageRect(
        stadium,
        src,
        imageRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
    final turf = Rect.fromLTRB(0, pitchRear, size.width, size.height);
    canvas.drawRect(
      turf,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF14362C), Color(0xFF287149), Color(0xFF448B54)],
          stops: [0, .45, 1],
        ).createShader(turf),
    );
    final mowing = Paint()..color = const Color(0x207DCCA0);
    for (var z = -10.0; z < 17; z += 2.8) {
      final far = cam.project(PitchPoint(0, 0, z)).dy;
      final near = cam.project(PitchPoint(0, 0, z + 1.4)).dy;
      canvas.drawRect(Rect.fromLTRB(0, far, size.width, near), mowing);
    }

    final shade = Paint()..color = const Color(0x0A09281D);
    for (var x = -36.0; x < 36; x += 5.2) {
      canvas.drawPath(
          Path()
            ..addPolygon([
              cam.project(PitchPoint(x, 0, -10)),
              cam.project(PitchPoint(x + 2.6, 0, -10)),
              cam.project(PitchPoint(x + 2.6, 0, 17)),
              cam.project(PitchPoint(x, 0, 17)),
            ], true),
          shade);
    }
    canvas.drawRect(
        turf,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(0, -.9),
            radius: 1.05,
            colors: [Color(0x21B7FCB6), Color(0x00282F22), Color(0x35102518)],
            stops: [0, .55, 1],
          ).createShader(turf));
    canvas.drawLine(
        Offset(0, pitchRear),
        Offset(size.width, pitchRear),
        Paint()
          ..strokeWidth = 1.2
          ..color = const Color(0x545AADB3));

    // Fine grass mottling is projected from a fixed field, not screen noise.
    final rng = math.Random(92);
    final grass = Paint()..color = const Color(0x296AB37C);
    final points = <Offset>[];
    for (var i = 0; i < 2500; i++) {
      final p = cam.project(PitchPoint(
          (rng.nextDouble() - .5) * 21, 0, rng.nextDouble() * 23 - 7));
      if (full.contains(p)) points.add(p);
    }
    canvas.drawPoints(ui.PointMode.points, points, grass..strokeWidth = .8);
    final fieldLines = Paint()
      ..strokeWidth = 1.2
      ..color = const Color(0xCBE3F5E7);
    void line(double x1, double z1, double x2, double z2) => canvas.drawLine(
          cam.project(PitchPoint(x1, .009, z1)),
          cam.project(PitchPoint(x2, .009, z2)),
          fieldLines,
        );
    line(-34, 0, 34, 0);
    void box(double half, double z) {
      line(-half, 0, -half, z);
      line(-half, z, half, z);
      line(half, z, half, 0);
    }

    box(9.16, 5.5);
    box(20.16, 16.5);
    canvas.drawCircle(cam.project(const PitchPoint(0, 0, 11)), 1.7, fieldLines);
    _net(canvas, cam);
  }

  void _net(Canvas canvas, PenaltyCamera3D cam) {
    const half = 3.66;
    const h = 2.44;
    const backZ = -2.1;
    const rearHeight = 1.77;
    const a = PitchPoint(-half, 0, 0), b = PitchPoint(half, 0, 0);
    const c = PitchPoint(-half, h, 0), d = PitchPoint(half, h, 0);
    const ae = PitchPoint(-half, 0, backZ), be = PitchPoint(half, 0, backZ);
    const ce = PitchPoint(-half, rearHeight, backZ);
    const de = PitchPoint(half, rearHeight, backZ);
    void quad(PitchPoint aa, PitchPoint bb, PitchPoint cc, PitchPoint dd,
        Color color) {
      canvas.drawPath(
          Path()..addPolygon([aa, bb, cc, dd].map(cam.project).toList(), true),
          Paint()..color = color);
    }

    quad(a, b, be, ae, const Color(0xA30A3025));
    quad(ae, be, de, ce, const Color(0xA009202E));
    quad(c, d, de, ce, const Color(0x6B0B2232));

    final mesh = Paint()
      ..strokeWidth = .55
      ..color = const Color(0x8DABC9C8);
    void strand(PitchPoint p, PitchPoint q) =>
        canvas.drawLine(cam.project(p), cam.project(q), mesh);
    for (var i = 0; i <= 24; i++) {
      final x = -half + i / 24 * half * 2;
      strand(PitchPoint(x, 0, backZ), PitchPoint(x, rearHeight, backZ));
      strand(PitchPoint(x, rearHeight, backZ), PitchPoint(x, h, 0));
    }
    for (var i = 0; i <= 7; i++) {
      final t = i / 7;
      strand(PitchPoint(-half, rearHeight * t, backZ),
          PitchPoint(half, rearHeight * t, backZ));
      for (final x in [-half, half]) {
        strand(PitchPoint(x, h * t, 0), PitchPoint(x, rearHeight * t, backZ));
        strand(PitchPoint(x, 0, backZ * t),
            PitchPoint(x, h + (rearHeight - h) * t, backZ * t));
      }
    }
    for (var i = 1; i < 6; i++) {
      final t = i / 6;
      strand(PitchPoint(-half, h + (rearHeight - h) * t, backZ * t),
          PitchPoint(half, h + (rearHeight - h) * t, backZ * t));
    }
    final posts = _SceneMesh()
      ..tube(a, c, .058, .058, const Color(0xFFEBF3FA))
      ..tube(b, d, .058, .058, const Color(0xFFEBF3FA))
      ..tube(c, d, .058, .058, const Color(0xFFFFFFFF));
    posts.draw(canvas, cam);
  }

  void _shadow(Canvas canvas, PenaltyCamera3D cam, PitchPoint p, double rx,
      double rz, int alpha) {
    final points = List.generate(16, (i) {
      final a = i * math.pi / 8;
      return cam.project(PitchPoint(
          p.x + .04 + rx * math.cos(a), .006, p.z + .002 + rz * math.sin(a)));
    });
    canvas.drawPath(
        Path()..addPolygon(points, true),
        Paint()
          ..color = const Color(0xFF051918).withAlpha(alpha)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.3));
  }

  _BodyPose _striker(PenaltyMotionFrame frame) {
    final t = frame.progress;
    final run = frame.approach;
    final plant = _smooth(_range(t, .15, .29));
    final follow = _smooth(_range(t, .37, .57));
    final settle = _smooth(_range(t, .48, .74));
    final stride = math.sin(math.pi * 2 * _range(t, 0, .24));
    final root = PitchPoint(
      -1.27 + run * .87 + follow * .26,
      .045 * (1 - plant) * stride.abs() - plant * .082 + settle * .060,
      12.02 - run * .71 - follow * .29,
    );
    final yaw = .23 + plant * .17 - follow * .58 + settle * .26;
    final roll = stride * .045 * (1 - plant) - plant * .12 + follow * .18;
    final tilt = -.14 * run + follow * .24 - settle * .11;
    final counter = stride * (1 - plant);
    final arms = plant * (1 - settle * .80);
    final body = _BodyPose(
        root, yaw, roll, tilt, (_) => const PitchPoint(0, 0, 0),
        hips: .92);
    final plantAnkle = t < .13
        ? _liftedStep(t, 0, .13, const PitchPoint(-1.48, .085, 11.90),
            const PitchPoint(-.92, .085, 11.55), .20)
        : t < .265
            ? _liftedStep(t, .153, .265, const PitchPoint(-.92, .085, 11.55),
                const PitchPoint(-.41, .085, 11.03), .14)
            : const PitchPoint(-.41, .085, 11.03);
    // Keep the planted support foot in world space. Passing an ankle through
    // torso rotation would pull the boot across the grass like an ice skate.
    const rightStart = PitchPoint(-1.08, .085, 12.29);
    const rightStep = PitchPoint(-.62, .085, 11.71);
    const backswing = PitchPoint(-.04, .44, 11.93);
    final contactToe = PenaltyCamera3D.ballSpot + const PitchPoint(0, 0, .109);
    final contactAnkle =
        contactToe - body.vector(const PitchPoint(0, -.028, -.194));
    const followAnkle = PitchPoint(.19, .74, 10.74);
    const finishAnkle = PitchPoint(.16, .085, 10.95);
    final strikeAnkle = switch (t) {
      < .184 => _liftedStep(t, .065, .184, rightStart, rightStep, .18),
      < .298 => _mix(rightStep, backswing, _smooth(_range(t, .184, .298))),
      < PenaltyMotionTimeline.contactStart => _mix(
          backswing,
          contactAnkle,
          _range(t, .298, PenaltyMotionTimeline.contactStart) *
              _range(t, .298, PenaltyMotionTimeline.contactStart)),
      < .50 => _mix(contactAnkle, followAnkle,
          1 - math.pow(1 - _range(t, .34, .50), 3).toDouble()),
      _ => _mix(followAnkle, finishAnkle, _smooth(_range(t, .50, .72))),
    };

    // Solve the knee in the leg's bend plane from the hip and ankle. The
    // player's support leg stays planted through body rotation/follow-through.
    PitchPoint knee(double side, PitchPoint ankle) {
      final hip = body.transform(PitchPoint(side * .095, body.hips - .064, 0));
      final line = ankle - hip;
      final axis = line.unit;
      final forward = body.vector(const PitchPoint(0, 0, -1));
      final bend = (forward - axis * forward.dot(axis)).unit;
      final half = line.length * .50;
      final height = math.sqrt(math.max(.002, .455 * .455 - half * half));
      return _mix(hip, ankle, .5) + bend * height;
    }

    return _BodyPose(
        root,
        yaw,
        roll,
        tilt,
        (j) => switch (j) {
              _Joint.leftElbow => PitchPoint(
                  -.34 - .23 * arms, 1.12 + .10 * arms, -.25 * counter),
              _Joint.rightElbow =>
                PitchPoint(.39 + .10 * arms, 1.10 + .14 * arms, .25 * counter),
              _Joint.leftHand => PitchPoint(-.38 - .36 * arms, .92 + .28 * arms,
                  -.38 * counter - follow * .19),
              _Joint.rightHand => PitchPoint(.39 + .17 * arms, .92 + .32 * arms,
                  .34 * counter - .23 * follow),
              _ => const PitchPoint(0, 0, 0),
            },
        hips: .92,
        worldJoints: {
          _Joint.leftFoot: plantAnkle,
          _Joint.rightFoot: strikeAnkle,
          _Joint.leftKnee: knee(-1, plantAnkle),
          _Joint.rightKnee: knee(1, strikeAnkle),
        });
  }

  _BodyPose _keeper(PenaltyMotionFrame frame, Offset aim) {
    final t = frame.progress;
    final horizontal = aim.dx.isFinite ? aim.dx.clamp(0, 1) : .5;
    final height = aim.dy.isFinite ? aim.dy.clamp(0, 1).toDouble() : .5;
    final side = horizontal - .5;
    final dir = side.sign;
    final heading = (side / .15).clamp(-1.0, 1.0);
    final dive = (side.abs() / .24).clamp(0.0, 1.0);
    // Near the middle the keeper stays square and uses both gloves. Blend
    // smoothly into a lateral dive instead of switching on an aim cutoff.
    final upright = 1 - _smooth(_range(side.abs(), .055, .23));
    final highCatch = 1 - _smooth(_range(height, .22, .58));
    final lowCatch = _smooth(_range(height, .45, .80));
    final collect =
        _smooth(_range(t, .44, .82)) * (1 - .34 * _smooth(_range(t, .91, 1)));
    final reach = _smooth(_range(t, .375, .78));
    final preload =
        _smooth(_range(t, .26, .355)) * (1 - _smooth(_range(t, .36, .445)));
    final impact = _smooth(_range(t, .805, .958));
    final recover = _smooth(_range(t, .94, 1));
    final flight = _range(t, .39, .905);
    // An acceleration from the set foot, an apex, then falling away while
    // horizontal momentum carries the keeper into the landing.
    final spring = 4 * flight * (1 - flight);
    final lift = spring *
        ((.24 + (1 - height) * .68) * (1 - upright) * (.44 + .56 * dive) +
            upright * highCatch * .46);
    final roll = dir *
        (-preload * .14 +
            dive * reach * (1.42 + impact * .10 - recover * .09)) *
        (1 - upright);
    final pitch = -.15 -
        preload * .13 +
        reach * .10 +
        impact * .21 * (1 - upright) -
        upright * collect * lowCatch * .32;
    final hips = .83 - preload * .19 - upright * collect * lowCatch * .31;
    final yaw = math.pi + dir * (1 - upright) * reach * .12;
    double limbSide(_Joint j) => switch (j) {
          _Joint.leftFoot ||
          _Joint.leftKnee ||
          _Joint.leftElbow ||
          _Joint.leftHand =>
            -1,
          _ => 1,
        };
    PitchPoint local(_Joint j) {
      final x = limbSide(j);
      // Yaw faces the taker: negative local X is the rightward diving side.
      final lead = (1 - x * heading) * .5;
      final trail = 1 - lead;
      final wide = dive * reach;
      final bend = wide * (.25 + impact * .75);
      final high = 1 - height;
      final sidePose = switch (j) {
        _Joint.leftFoot || _Joint.rightFoot => PitchPoint(
            x * (.31 - wide * .15),
            .09 + bend * (.27 + trail * .13),
            -.05 + wide * (lead * .17 - trail * .48)),
        _Joint.leftKnee || _Joint.rightKnee => PitchPoint(
            x * (.24 - wide * .10),
            .46 - preload * .08 + bend * .15,
            -.13 - preload * .13 + wide * (lead * .18 - trail * .24)),
        _Joint.leftElbow || _Joint.rightElbow => PitchPoint(
            x * (.38 + reach * (.07 + wide * lead * .22) - impact * .33),
            1.06 -
                preload * .10 +
                reach * (.19 + lead * .20 + high * .04) -
                impact * .20,
            -.18 - wide * lead * .12),
        _Joint.leftHand || _Joint.rightHand => PitchPoint(
            x *
                (.48 +
                    reach * (.07 + wide * lead * .46) -
                    impact * (.31 + wide * lead * .52)),
            .97 -
                preload * .10 +
                reach * (.16 + high * .51 + wide * (lead * .42 - trail * .18)) -
                impact * (.22 + trail * .28),
            -.28 - wide * lead * .22 - impact * trail * .14),
      };
      final centerPose = switch (j) {
        _Joint.leftHand ||
        _Joint.rightHand =>
          PitchPoint(x * .145, .92 + highCatch * .89 - lowCatch * .52, -.53),
        _Joint.leftElbow ||
        _Joint.rightElbow =>
          PitchPoint(x * .27, .96 + highCatch * .49 - lowCatch * .39, -.29),
        _ => sidePose,
      };
      return _mix(sidePose, centerPose, upright * collect);
    }

    final rootX = side * (-preload * .28 + reach * 5.15 + impact * .22);
    final rootZ = .95 + reach * (.27 - .16 * upright);
    final base = _BodyPose(PitchPoint(rootX, 0, rootZ), yaw, roll, pitch, local,
        hips: hips);
    // Do not clamp boots independently: adjust the whole body against
    // the turf, including the brace hand and side of the torso at landing.
    final contact = <PitchPoint>[
      base.joint(_Joint.leftFoot),
      base.joint(_Joint.rightFoot),
      base.joint(_Joint.leftHand),
      base.joint(_Joint.rightHand),
      base.transform(PitchPoint(-.17, hips, 0)),
      base.transform(PitchPoint(.17, hips, 0)),
      base.transform(PitchPoint(0, hips + .62, -.08)),
    ].map((p) => p.y).reduce(math.min);
    final turf = math.max(0, .085 - contact);
    final translated = _BodyPose(
      PitchPoint(rootX, turf + lift, rootZ),
      yaw,
      roll,
      pitch,
      local,
      hips: hips,
    );

    final pins = <_Joint, PitchPoint>{};
    for (final (label, knee, footSide) in [
      (_Joint.leftFoot, _Joint.leftKnee, -1.0),
      (_Joint.rightFoot, _Joint.rightKnee, 1.0),
    ]) {
      // The far boot supports the weight while the other takes a small set
      // step. It leaves the grass on push-off, not during the initial lean.
      final leading = dir == -footSide;
      final step = leading ? _smooth(_range(t, .275, .372)) : 0.0;
      final stepLength = step * (1 - upright);
      final support = PitchPoint(
        -footSide * .31 + dir * stepLength * .14,
        .085 + math.sin(step * math.pi) * .065 * (1 - upright),
        1 + stepLength * .045,
      );
      final release = _smooth(_range(t, leading ? .372 : .396, .48));
      final centerLanding = _smooth(_range(t, .81, .975));
      final airborne =
          release * (1 - upright + upright * highCatch * (1 - centerLanding));
      final ankle = _mix(support, translated.joint(label), airborne);
      pins[label] = ankle;

      // Preserve anatomical knee flexion when the orientation changes
      // around a pinned foot; never drag the knee with an ankle screen clamp.
      final hip =
          translated.transform(PitchPoint(footSide * .095, hips - .064, 0));
      final axis = (ankle - hip).unit;
      final midpoint = _mix(hip, ankle, .5);
      final preferred = translated.joint(knee) - midpoint;
      final bendDir = (preferred - axis * preferred.dot(axis)).unit;
      final halfLeg = (ankle - hip).length * .5;
      final bend = math.sqrt(math.max(.002, .44 * .44 - halfLeg * halfLeg));
      pins[knee] =
          _mix(midpoint + bendDir * bend, translated.joint(knee), airborne);
    }
    return _BodyPose(
      translated.root,
      yaw,
      roll,
      pitch,
      local,
      hips: hips,
      worldJoints: pins,
    );
  }

  PitchPoint _ankle(_BodyPose pose, _Joint foot) => pose.joint(foot);

  void _body(_SceneMesh mesh, _BodyPose pose, {required bool keeperKit}) {
    final jersey =
        keeperKit ? const Color(0xFF23B7B2) : const Color(0xFFE73A35);
    final shorts =
        keeperKit ? const Color(0xFF154E54) : const Color(0xFF241E29);
    final sock = keeperKit ? const Color(0xFF218B88) : const Color(0xFFB8242A);
    final accent =
        keeperKit ? const Color(0xFFD3FF70) : const Color(0xFFFFCC79);
    final skin = keeperKit ? const Color(0xFFBC7852) : const Color(0xFFB67A53);
    const hair = Color(0xFF251C20);
    const boot = Color(0xFF17243A);
    PitchPoint p(double x, double y, double z) =>
        pose.transform(PitchPoint(x, y, z));
    PitchPoint joint(_Joint j) => pose.joint(j);
    final hip = pose.hips;
    mesh.rings(
        [
          _Ring(p(0, hip - .11, 0), .192, .116),
          _Ring(p(0, hip + .03, .012), .186, .122),
          _Ring(p(0, hip + .10, .016), .163, .114),
          _Ring(p(0, hip + .34, .023), .217, .12),
          _Ring(p(0, hip + .48, .018), .233, .100),
          _Ring(p(0, hip + .53, .013), .116, .078),
        ],
        pose,
        [shorts, shorts, jersey, jersey, jersey]);
    mesh.tube(p(0, hip + .48, .006), p(0, hip + .625, .004), .074, .071, skin);
    mesh.ellipsoid(p(0, hip + .69, -.005), pose, .104, .135, .097, skin);
    mesh.ellipsoid(p(0, hip + .765, .015), pose, .103, .070, .089, hair);
    // Nose and ears are mesh detail, caught by the front light as the keeper turns.
    mesh.ellipsoid(p(0, hip + .674, -.098), pose, .029, .035, .029, skin,
        sides: 6);
    for (final side in [-1, 1]) {
      final a = p(.196 * side, hip + .445, .012);
      final elbow = joint(side < 0 ? _Joint.leftElbow : _Joint.rightElbow);
      final hand = joint(side < 0 ? _Joint.leftHand : _Joint.rightHand);
      final legRoot = p(side * .095, hip - .064, 0);
      final knee = joint(side < 0 ? _Joint.leftKnee : _Joint.rightKnee);
      final foot = side < 0 ? _Joint.leftFoot : _Joint.rightFoot;
      final ankle = _ankle(pose, foot);
      mesh.tube(a, _mix(a, elbow, .52), .092, .073, jersey);
      mesh.tube(_mix(a, elbow, .52), elbow, .068, .055, skin);
      mesh.tube(elbow, hand, .054, .032, skin);
      mesh.ellipsoid(hand, pose, .053, .058, .039, keeperKit ? accent : skin,
          sides: 7);
      mesh.tube(legRoot, _mix(legRoot, knee, .68), .103, .080, shorts);
      mesh.tube(_mix(legRoot, knee, .68), knee, .080, .062, skin);
      mesh.tube(knee, _mix(knee, ankle, .22), .061, .065, skin);
      mesh.tube(_mix(knee, ankle, .22), ankle, .065, .041, sock);
      mesh.tube(
          _mix(knee, ankle, .29), _mix(knee, ankle, .38), .066, .065, accent);
      mesh.ellipsoid(ankle + pose.vector(const PitchPoint(0, -.028, -.073)),
          pose, .057, .056, .121, boot,
          sides: 8);
    }
    // Three-dimensional, double-panel number mark on the back of the kit.
    final panelY = hip + .32;
    mesh.face([
      p(-.048, panelY + .055, .145),
      p(.023, panelY + .055, .145),
      p(.023, panelY + .036, .148),
      p(-.048, panelY + .036, .148)
    ], const Color(0xFFF8EBDE));
    mesh.face([
      p(.009, panelY + .040, .148),
      p(.024, panelY + .043, .148),
      p(-.017, panelY - .055, .145),
      p(-.032, panelY - .055, .145)
    ], const Color(0xFFF8EBDE));
  }

  void _ball(_SceneMesh mesh, PitchPoint point, double t) {
    final axis =
        _BodyPose(point, t * 15, t * 7.3, 0, (_) => const PitchPoint(0, 0, 0));
    mesh.ellipsoid(point, axis, .11, .11, .11, const Color(0xFFF9F5E8),
        sides: 12, patches: true);
  }
}

enum _Joint {
  leftFoot,
  rightFoot,
  leftKnee,
  rightKnee,
  leftElbow,
  rightElbow,
  leftHand,
  rightHand
}

class _BodyPose {
  _BodyPose(this.root, double yaw, double roll, double pitch, this.joints,
      {this.hips = .91, this.worldJoints = const {}})
      : cy = math.cos(yaw),
        sy = math.sin(yaw),
        cr = math.cos(roll),
        sr = math.sin(roll),
        cp = math.cos(pitch),
        sp = math.sin(pitch);
  final PitchPoint root;
  final double cy, sy, cr, sr, cp, sp, hips;
  final Map<_Joint, PitchPoint> worldJoints;
  final PitchPoint Function(_Joint joint) joints;
  PitchPoint vector(PitchPoint v) {
    final y = v.y * cp - v.z * sp;
    final z = v.y * sp + v.z * cp;
    final xx = v.x * cr - y * sr;
    final yy = v.x * sr + y * cr;
    return PitchPoint(xx * cy + z * sy, yy, z * cy - xx * sy);
  }

  PitchPoint transform(PitchPoint v) => root + vector(v);
  PitchPoint joint(_Joint j) => worldJoints[j] ?? transform(joints(j));
}

PitchPoint _mix(PitchPoint a, PitchPoint b, double t) => a * (1 - t) + b * t;

double _range(double t, double begin, double end) =>
    ((t - begin) / (end - begin)).clamp(0.0, 1.0);

double _smooth(double t) => t * t * (3 - 2 * t);

PitchPoint _liftedStep(double t, double begin, double end, PitchPoint from,
    PitchPoint to, double lift) {
  final u = _range(t, begin, end);
  return _mix(from, to, _smooth(u)) +
      PitchPoint(0, lift * math.sin(math.pi * u), 0);
}

class _Ring {
  const _Ring(this.center, this.rx, this.rz);
  final PitchPoint center;
  final double rx, rz;
}

class _Face {
  _Face(this.points, this.color)
      : depth = points.fold<double>(0, (sum, p) => sum + p.z) / points.length;
  final List<PitchPoint> points;
  final Color color;
  final double depth;
}

class _SceneMesh {
  final List<_Face> _faces = [];
  static final _sun = const PitchPoint(-.48, .79, .55).unit;
  static final Map<int, List<PitchPoint>> _circle = {};

  List<PitchPoint> _unitCircle(int n) => _circle.putIfAbsent(
      n,
      () => List.generate(
          n,
          (i) => PitchPoint(math.cos(2 * math.pi * i / n), 0,
              math.sin(2 * math.pi * i / n))));

  void face(List<PitchPoint> p, Color base, {bool reverse = false}) {
    final ab = p[1] - p[0], ac = p[2] - p[0];
    final normal = (reverse ? ac.cross(ab) : ab.cross(ac)).unit;
    final light =
        (.60 + .41 * math.max(0, normal.dot(_sun))).clamp(0.0, 1.0).toDouble();
    int s(int c) => (c * light).round();
    // Channels use an anti-aliased flat shade per face. Thin seams are
    // eliminated by drawing fully opaque faces in depth order.
    _faces.add(_Face(
        p, Color.fromARGB(255, s(base.red), s(base.green), s(base.blue))));
  }

  void _skin(List<PitchPoint> a, List<PitchPoint> b, Color base,
      {int? patchRow, bool reverse = false}) {
    for (var i = 0; i < a.length; i++) {
      final j = (i + 1) % a.length;
      final panel = patchRow != null &&
          ((i + patchRow * 2) % 5 == 0 || (patchRow == 2 && i == 8));
      face([a[i], b[i], b[j], a[j]], panel ? const Color(0xFF1D2A36) : base,
          reverse: reverse);
    }
  }

  void rings(List<_Ring> rings, _BodyPose pose, List<Color> colors) {
    final ring = rings
        .map((r) => _unitCircle(10)
            .map((q) =>
                r.center + pose.vector(PitchPoint(q.x * r.rx, 0, q.z * r.rz)))
            .toList())
        .toList();
    for (var i = 0; i < ring.length - 1; i++) {
      _skin(ring[i], ring[i + 1], colors[i]);
    }
    face(ring.first, colors.first);
    face(ring.last.reversed.toList(), colors.last);
  }

  void tube(PitchPoint from, PitchPoint to, double r0, double r1, Color color) {
    final axis = (to - from).unit;
    final ref = axis.x.abs() > .8
        ? const PitchPoint(0, 0, 1)
        : const PitchPoint(1, 0, 0);
    final u = axis.cross(ref).unit, v = u.cross(axis);
    final a = <PitchPoint>[], b = <PitchPoint>[];
    for (final q in _unitCircle(7)) {
      final ray = u * q.x + v * q.z;
      a.add(from + ray * r0);
      b.add(to + ray * r1);
    }
    _skin(a, b, color);
    face(a, color);
    face(b.reversed.toList(), color);
  }

  void ellipsoid(PitchPoint center, _BodyPose pose, double rx, double ry,
      double rz, Color base,
      {int sides = 9, bool patches = false}) {
    List<PitchPoint>? last;
    final n = patches ? 8 : 5;
    for (var lat = 0; lat <= n; lat++) {
      final tilt = math.pi * (lat / n - .5);
      final sin = math.sin(tilt), cos = math.cos(tilt);
      final row = _unitCircle(sides)
          .map((q) =>
              center +
              pose.vector(PitchPoint(q.x * cos * rx, sin * ry, q.z * cos * rz)))
          .toList();
      if (last != null) _skin(last, row, base, patchRow: patches ? lat : null);
      last = row;
    }
  }

  void draw(Canvas canvas, PenaltyCamera3D camera) {
    _faces.sort((a, b) => a.depth.compareTo(b.depth));
    final paint = Paint()..isAntiAlias = true;
    for (final f in _faces) {
      paint.color = f.color;
      canvas.drawPath(
          Path()..addPolygon(f.points.map(camera.project).toList(), true),
          paint);
    }
  }
}
