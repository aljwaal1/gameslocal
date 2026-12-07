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

  /// Intended path before aim spread or the result changes where it ends.
  PitchPoint aimPath(double t, Offset aim, double power, double curve) =>
      _penaltyFlight(
        t.clamp(0.0, 1.0).toDouble(),
        ball(1, aim, power, curve),
        power.clamp(0.0, 1.0).toDouble(),
        curve.clamp(-1.0, 1.0).toDouble(),
      );
}

enum PenaltyBallOutcome { goal, save, post, miss }

/// World-space landmarks of the same poses sent to the mesh renderer.
class PenaltyMotionLandmarks {
  const PenaltyMotionLandmarks({
    required this.strikerRoot,
    required this.strikerPelvisYaw,
    required this.strikerShoulderYaw,
    required this.plantHip,
    required this.plantKnee,
    required this.plantAnkle,
    required this.plantToe,
    required this.strikeHip,
    required this.strikeKnee,
    required this.strikeAnkle,
    required this.strikeToe,
    required this.keeperHip,
    required this.keeperLeftGlove,
    required this.keeperRightGlove,
    required this.keeperLeftAnkle,
    required this.keeperRightAnkle,
  });

  final double strikerPelvisYaw, strikerShoulderYaw;
  final PitchPoint strikerRoot, plantHip, plantKnee, plantAnkle, plantToe;
  final PitchPoint strikeHip, strikeKnee, strikeAnkle, strikeToe;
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
  ui.Picture? _restingNet;
  Size? _size;
  ui.Image? _stadium;

  void dispose() {
    _background?.dispose();
    _background = null;
    _restingNet?.dispose();
    _restingNet = null;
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
    final pace = power.isFinite ? power.clamp(0.0, 1.0).toDouble() : .5;
    final bendInput = curve.isFinite ? curve.clamp(-1.0, 1.0).toDouble() : 0.0;
    final t = traveled * (1 + (.08 + pace * .18) * (1 - traveled));
    final nominal = camera.ball(1, aim, pace, bendInput);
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
      // Deflections leave the surface sharply, then drop under gravity. The
      // net, in contrast, catches the ball and damps almost all of its motion.
      final hop = switch (outcome) {
        PenaltyBallOutcome.post => .24,
        PenaltyBallOutcome.save => .15,
        PenaltyBallOutcome.goal || PenaltyBallOutcome.miss => 0.0,
      };
      return _mix(strike, rebound, decay) +
          PitchPoint(0, 4 * hop * follow * (1 - follow), 0);
    }
    return _penaltyFlight(t, strike, pace, bendInput);
  }

  PenaltyMotionLandmarks landmarks(PenaltyMotionFrame frame, Offset keeperAim) {
    final striker = _striker(frame);
    final keeper = _keeper(frame, keeperAim);
    return PenaltyMotionLandmarks(
      strikerRoot: striker.groundRoot,
      strikerPelvisYaw: math.atan2(striker.pelvis!.sy, striker.pelvis!.cy),
      strikerShoulderYaw: math.atan2(striker.sy, striker.cy),
      plantHip: striker.legHip(-1),
      plantKnee: striker.joint(_Joint.leftKnee),
      plantAnkle: _ankle(striker, _Joint.leftFoot),
      plantToe: striker
          .boot(_Joint.leftFoot)
          .transform(const PitchPoint(0, -.028, -.194)),
      strikeHip: striker.legHip(1),
      strikeKnee: striker.joint(_Joint.rightKnee),
      strikeAnkle: _ankle(striker, _Joint.rightFoot),
      strikeToe: striker
          .boot(_Joint.rightFoot)
          .transform(const PitchPoint(0, -.028, -.194)),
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
      _restingNet?.dispose();
      final netRecorder = ui.PictureRecorder();
      _net(Canvas(netRecorder), camera);
      _restingNet = netRecorder.endRecording();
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
    if (outcome == PenaltyBallOutcome.goal && frame.keeperLanding > 0) {
      _net(canvas, camera,
          strike: camera.ball(1, aim, power, curve),
          impact: frame.keeperLanding);
    } else {
      canvas.drawPicture(_restingNet!);
    }
    final mesh = _SceneMesh();
    _shadow(canvas, camera, keeper.root, .62, .30, 125);
    _shadow(canvas, camera, player.groundRoot, .47, .23, 76);
    for (final foot in [_Joint.leftFoot, _Joint.rightFoot]) {
      final boot = player.boot(foot);
      if (boot.root.y < .19) {
        final sole = boot.transform(const PitchPoint(0, -.056, -.072));
        _shadow(canvas, camera, sole, .064, .116,
            (157 * (1 - _range(boot.root.y, .085, .19))).round(),
            blur: .9);
      }
    }
    _shadow(canvas, camera, ball, .125, .105,
        (133 - ball.y * 23).clamp(40, 130).round());
    _body(mesh, keeper, keeperKit: true);
    _body(mesh, player, keeperKit: false);
    // At the tee the ball faces the player. Keep it readable between the
    // boots during contact instead of letting face-average depth hide it.
    // Once airborne, the usual depth render lets the keeper occlude it.
    if (frame.ballFlight == 0) {
      mesh.draw(canvas, camera);
      final restingBall = _SceneMesh();
      _ball(restingBall, ball, 0);
      restingBall.draw(canvas, camera);
    } else {
      _ball(mesh, ball, frame.ballFlight + frame.keeperLanding * .28);
      mesh.draw(canvas, camera);
    }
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
          colors: [Color(0xFF163F2D), Color(0xFF237348), Color(0xFF286740)],
          stops: [0, .62, 1],
        ).createShader(turf),
    );
    // Alternating cut directions on the pitch, projected in world space.
    for (var z = -10.0; z < 17; z += 3.1) {
      final far = cam.project(PitchPoint(0, 0, z)).dy;
      final near = cam.project(PitchPoint(0, 0, z + 1.55)).dy;
      canvas.drawRect(
        Rect.fromLTRB(0, far, size.width, near),
        Paint()..color = const Color(0x166FD182),
      );
    }
    canvas.drawRect(
      turf,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -.49),
          radius: .94,
          colors: [Color(0x28C2F8AA), Color(0x00282F22), Color(0x64102026)],
          stops: [0, .57, 1],
        ).createShader(turf),
    );

    // A perimeter ribbon meets the photograph at its base, behind the
    // pitch. It stays in the same perspective as the painted goal.
    final ledHeight = (cam.pixelsPerMetre(-10) * .48).clamp(3.0, 13.0);
    final ribbon =
        Rect.fromLTWH(0, pitchRear - ledHeight, size.width, ledHeight);
    canvas.drawRect(
      ribbon,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF10345C), Color(0xFF138285), Color(0xFF163357)],
          stops: [0, .54, 1],
        ).createShader(ribbon),
    );
    for (var i = 0; i < 7; i++) {
      final divider = size.width / 7 * i;
      canvas.drawLine(
        Offset(divider, ribbon.top),
        Offset(divider, ribbon.bottom),
        Paint()
          ..color = const Color(0x7F0A283E)
          ..strokeWidth = .8,
      );
      canvas.drawRect(
        Rect.fromLTWH(divider + size.width * .029, ribbon.center.dy,
            size.width * .041, 1.1),
        Paint()..color = const Color(0x6F94E8E2),
      );
    }
    canvas.drawLine(
      Offset(0, ribbon.top),
      Offset(size.width, ribbon.top),
      Paint()
        ..color = const Color(0x6190D5DE)
        ..strokeWidth = .85,
    );

    // Near grass reads as blades, while the same texture collapses to fine
    // grain at distance. Build the paths once per cached camera.
    final rng = math.Random(92);
    final bright = Path(), dark = Path();
    for (var i = 0; i < 4900; i++) {
      final x = (rng.nextDouble() - .5) * 25;
      final z = rng.nextDouble() * 25 - 8;
      final a = cam.project(PitchPoint(x, 0, z));
      final length = .014 + rng.nextDouble() * .047;
      final b = cam.project(PitchPoint(x + .016, length, z - .022));
      if (full.contains(a)) {
        (i.isEven ? bright : dark)
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy);
      }
    }
    canvas.drawPath(
      dark,
      Paint()
        ..color = const Color(0x2915362B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .67,
    );
    canvas.drawPath(
      bright,
      Paint()
        ..color = const Color(0x35B6D990)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .55,
    );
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
    final arc = Path();
    const radius = 9.15;
    final start = math.asin((16.5 - PenaltyCamera3D.ballSpot.z) / radius);
    var drawing = false;
    for (var i = 0; i <= 32; i++) {
      final angle = start + (math.pi - 2 * start) * i / 32;
      final z = PenaltyCamera3D.ballSpot.z + radius * math.sin(angle);
      if (z >= 17) {
        drawing = false;
        continue;
      }
      final p = cam.project(PitchPoint(radius * math.cos(angle), .009, z));
      if (!drawing) {
        drawing = true;
        arc.moveTo(p.dx, p.dy);
      } else {
        arc.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(arc, fieldLines..style = PaintingStyle.stroke);
    canvas.drawOval(
      Rect.fromCenter(
        center: cam.project(const PitchPoint(0, 0, 11)),
        width: cam.pixelsPerMetre(11) * .18,
        height: cam.pixelsPerMetre(11) * .079,
      ),
      fieldLines..style = PaintingStyle.fill,
    );
  }

  void _net(Canvas canvas, PenaltyCamera3D cam,
      {PitchPoint? strike, double impact = 0}) {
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

    quad(a, b, be, ae, const Color(0x56051824));
    quad(ae, be, de, ce, const Color(0x39071B31));
    quad(c, d, de, ce, const Color(0x28091E36));

    // Anchor the rear mesh to its perimeter; only the interior moves.
    // Different points lag on a bounded wave radiating from the impact.
    PitchPoint rear(double u, double v) {
      final x = half * (2 * u - 1);
      final y = rearHeight * v;
      if (strike == null ||
          impact == 0 ||
          u == 0 ||
          u == 1 ||
          v == 0 ||
          v == 1) {
        return PitchPoint(x, y, backZ);
      }
      final dx = x - strike.x.clamp(-half + .1, half - .1);
      final dy = y - strike.y.clamp(.24, rearHeight - .14);
      final distance = math.sqrt(dx * dx + dy * dy * 1.6);
      final time = impact - distance * .068;
      if (time <= 0) return PitchPoint(x, y, backZ);
      final envelope = math.sin(math.pi * u) * math.sin(math.pi * v);
      final wake = math.sin(time * 14) * math.exp(-2.4 * time);
      final displacement =
          .88 * envelope * wake * (1 - impact) / (1 + .32 * distance);
      return PitchPoint(x + displacement * dx * .18,
          y + displacement * dy * .35, backZ - displacement);
    }

    const columns = 28, rows = 9;
    final lattice = List.generate(
        columns + 1,
        (i) => List.generate(
            rows + 1, (j) => cam.project(rear(i / columns, j / rows))));
    final back = Path(), side = Path();
    for (var i = 0; i <= columns; i++) {
      final x = -half + 2 * half * i / columns;
      final col = lattice[i];
      back.moveTo(col.first.dx, col.first.dy);
      for (final p in col.skip(1)) {
        back.lineTo(p.dx, p.dy);
      }
      final roof = cam.project(PitchPoint(x, h, 0));
      side.moveTo(col.last.dx, col.last.dy);
      side.lineTo(roof.dx, roof.dy);
    }
    void strand(PitchPoint p, PitchPoint q) {
      final a = cam.project(p), b = cam.project(q);
      side.moveTo(a.dx, a.dy);
      side.lineTo(b.dx, b.dy);
    }

    for (var j = 0; j <= rows; j++) {
      back.moveTo(lattice.first[j].dx, lattice.first[j].dy);
      for (final col in lattice.skip(1)) {
        back.lineTo(col[j].dx, col[j].dy);
      }
      final t = j / rows;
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
    final mesh = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .63;
    canvas.drawPath(back, mesh..color = const Color(0x9BC2E2E1));
    canvas.drawPath(side, mesh..color = const Color(0xB8D1EBEF));
    final posts = _SceneMesh()
      ..tube(a, c, .058, .058, const Color(0xFFEBF3FA))
      ..tube(b, d, .058, .058, const Color(0xFFEBF3FA))
      ..tube(c, d, .058, .058, const Color(0xFFFFFFFF));
    posts.draw(canvas, cam);
  }

  void _shadow(Canvas canvas, PenaltyCamera3D cam, PitchPoint p, double rx,
      double rz, int alpha,
      {double blur = 2.3}) {
    final points = List.generate(16, (i) {
      final a = i * math.pi / 8;
      return cam.project(PitchPoint(
          p.x + .04 + rx * math.cos(a), .006, p.z + .002 + rz * math.sin(a)));
    });
    canvas.drawPath(
        Path()..addPolygon(points, true),
        Paint()
          ..color = const Color(0xFF051918).withAlpha(alpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur));
  }

  _BodyPose _striker(PenaltyMotionFrame frame) {
    final t = frame.progress;
    // Drive the visible body through strides, load, hip drive, then
    // recovery. The match timeline still owns all contact/result cues.
    final run = _smooth(_range(t, -.055, .277));
    final load = _smooth(_range(t, .16, .289));
    final follow = _smooth(_range(t, .363, .57));
    final settle = _smooth(_range(t, .50, .78));
    final recovery = _smooth(_range(t, .71, .965));
    final shift = _smooth(_range(t, .261, .34));
    final stride = math.sin(math.pi * 2 * _range(t, 0, .24));
    final compression = load * (1 - _smooth(_range(t, .30, .55)));
    var root = PitchPoint(
      -1.27 + run * .82 + shift * .025 + follow * .28 + recovery * .10,
      .037 * (1 - load) * stride.abs() -
          .084 * compression -
          .022 * math.sin(math.pi * recovery),
      12.02 - run * .71 - follow * .27 - recovery * .17,
    );
    // Hips lead the strike. Shoulders unwind slightly later, with a brief
    // lean over the loaded foot rather than a rigid whole-body rotation.
    final hipTurn = _smooth(_range(t, .279, .428));
    final chestTurn = _smooth(_range(t, .325, .495));
    final yaw = .19 + load * .23 - chestTurn * .66 + settle * .21;
    final roll = stride * .034 * (1 - load) +
        shift * .15 * (1 - _smooth(_range(t, .38, .62))) -
        .07 * math.sin(math.pi * follow) +
        .024 * math.sin(math.pi * recovery);
    final tilt = -.17 * run + .29 * chestTurn - .14 * settle;
    final counter = stride * (1 - load);
    final arms = load * (1 - settle * .94);
    const pelvisHeight = .92;
    const thighLength = .46, shinLength = .435;
    const zero = PitchPoint(0, 0, 0);
    const plantPoint = PitchPoint(-.41, .085, 11.03);
    const recoveryPoint = PitchPoint(-.28, .085, 10.80);
    final plantAnkle = t < .13
        ? _liftedStep(t, 0, .13, const PitchPoint(-1.48, .085, 11.90),
            const PitchPoint(-.92, .085, 11.55), .20)
        : t < .265
            ? _liftedStep(t, .153, .265, const PitchPoint(-.92, .085, 11.55),
                plantPoint, .14)
            : _liftedStep(t, .755, .965, plantPoint, recoveryPoint, .10);
    // Keep the planted support foot in world space. Passing an ankle through
    // torso rotation would pull the boot across the grass like an ice skate.
    const rightStart = PitchPoint(-1.08, .085, 12.29);
    const rightStep = PitchPoint(-.62, .085, 11.71);
    const backswing = PitchPoint(-.04, .44, 11.93);
    final contactToe = PenaltyCamera3D.ballSpot + const PitchPoint(0, 0, .109);
    const toe = PitchPoint(0, -.028, -.194);
    final contactBasis = _BodyPose(zero, .10, 0, .09, (_) => zero);
    final contactAnkle = contactToe - contactBasis.vector(toe);
    const followAnkle = PitchPoint(.38, .58, 10.58);
    const finishAnkle = PitchPoint(.21, .085, 10.81);
    // Match both derivatives at impact. The ankle carries momentum through
    // contact rather than snapping between two unrelated ease curves.
    const contactVelocity = PitchPoint(1.55, -.50, -12);
    final releaseAnkle = contactAnkle + const PitchPoint(.235, .078, -.13);
    const releaseVelocity = PitchPoint(3.3, 3.6, -3.0);
    final strikeAnkle = switch (t) {
      < .184 => _liftedStep(t, .065, .184, rightStart, rightStep, .18),
      < .298 => _mix(rightStep, backswing, _smooth(_range(t, .184, .298))),
      < PenaltyMotionTimeline.contactStart => _hermitePitch(
          t,
          .298,
          PenaltyMotionTimeline.contactStart,
          backswing,
          contactAnkle,
          zero,
          contactVelocity),
      < PenaltyMotionTimeline.ballLaunch => _hermitePitch(
          t,
          PenaltyMotionTimeline.contactStart,
          PenaltyMotionTimeline.ballLaunch,
          contactAnkle,
          releaseAnkle,
          contactVelocity,
          releaseVelocity),
      < .50 => _hermitePitch(t, PenaltyMotionTimeline.ballLaunch, .50,
          releaseAnkle, followAnkle, releaseVelocity, zero),
      _ => _mix(followAnkle, finishAnkle, _smooth(_range(t, .50, .735))),
    };

    // Feet have their own orientation. The plant boot stays flat as the
    // shoulders turn, while the striking toe dips on the aerial recovery.
    final plantSwing = t < .13
        ? math.sin(math.pi * _range(t, 0, .13))
        : t < .75
            ? math.sin(math.pi * _range(t, .153, .265))
            : math.sin(math.pi * _range(t, .755, .965));
    final plantBasis =
        _BodyPose(plantAnkle, .12, 0, -.11 * plantSwing, (_) => zero);
    final toePitch = t < .298
        ? -.43 * _smooth(_range(t, .17, .298))
        : t < .34
            ? _lerp(-.43, .09, _smooth(_range(t, .298, .34)))
            : t < .50
                ? _lerp(.09, -.25, _smooth(_range(t, .34, .50)))
                : -.25 * (1 - _smooth(_range(t, .50, .72)));
    final strikeBasis = _BodyPose(strikeAnkle,
        .10 + .25 * follow * (1 - settle), 0, toePitch, (_) => zero);

    // Articulate from the pelvis up, not from the soles. The hip line
    // rotates less than the shoulders, and moves down if a boot would
    // otherwise be beyond reach. Neither world-space ankle needs to slide.
    final pelvisYaw = .16 + load * .12 - hipTurn * .43 + settle * .14;
    _BodyPose pelvis() => _BodyPose(root, pelvisYaw, roll * .40, 0, (_) => zero,
        hips: pelvisHeight);
    var hips = pelvis();
    for (final (side, ankle) in [(-1, plantAnkle), (1, strikeAnkle)]) {
      final d = hips.legHip(side) - ankle;
      const reach = thighLength + shinLength - .008;
      final maxHeight =
          math.sqrt(math.max(0, reach * reach - d.x * d.x - d.z * d.z));
      if (d.y > maxHeight) {
        root = root + PitchPoint(0, maxHeight - d.y, 0);
        hips = pelvis();
      }
    }

    PitchPoint knee(int side, PitchPoint ankle) {
      final hip = hips.legHip(side);
      final leg = ankle - hip;
      final length = leg.length;
      final axis = leg.unit;
      final pole = hips.vector(PitchPoint(.13 * side, 0, -1));
      final bend = (pole - axis * pole.dot(axis)).unit;
      final along = (thighLength * thighLength -
              shinLength * shinLength +
              length * length) /
          (2 * length);
      final height =
          math.sqrt(math.max(0, thighLength * thighLength - along * along));
      return hip + axis * along + bend * height;
    }

    final armSweep = math.sin(math.pi * _range(t, .329, .62));
    return _BodyPose(
        hips.transform(const PitchPoint(0, pelvisHeight, 0)),
        yaw,
        roll,
        tilt,
        (j) => switch (j) {
              _Joint.leftElbow => PitchPoint(
                  -.32 - .13 * arms, 1.10 + .06 * arms, -.25 * counter),
              _Joint.rightElbow => PitchPoint(
                  .34 + .09 * arms - .065 * armSweep,
                  1.08 + .07 * arms,
                  .25 * counter - .06 * armSweep),
              _Joint.leftHand => PitchPoint(-.38 - .23 * arms, .92 + .17 * arms,
                  -.38 * counter - .21 * armSweep),
              _Joint.rightHand => PitchPoint(.39 + .13 * arms - .17 * armSweep,
                  .92 + .18 * arms, .34 * counter - .22 * armSweep),
              _ => const PitchPoint(0, 0, 0),
            },
        hips: pelvisHeight,
        pivot: pelvisHeight,
        pelvis: hips,
        lBoot: plantBasis,
        rBoot: strikeBasis,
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
        keeperKit ? const Color(0xFF17BCAF) : const Color(0xFFF74050);
    final shorts =
        keeperKit ? const Color(0xFF154E54) : const Color(0xFF241E29);
    final sock = keeperKit ? const Color(0xFF218B88) : const Color(0xFFB8242A);
    final accent =
        keeperKit ? const Color(0xFFD3FF70) : const Color(0xFFFFCC79);
    final skin = keeperKit ? const Color(0xFFBC7852) : const Color(0xFFB67A53);
    const hair = Color(0xFF251C20);
    const boot = Color(0xFF192B44);
    final trim = keeperKit ? const Color(0xFF0F7B82) : const Color(0xFF9D1D37);
    final softAccent =
        keeperKit ? const Color(0xFF9CFFDA) : const Color(0xFFF8E9C8);
    PitchPoint p(double x, double y, double z) =>
        pose.transform(PitchPoint(x, y, z));
    PitchPoint joint(_Joint j) => pose.joint(j);
    final hip = pose.hips;
    if (keeperKit) {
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
          [shorts, shorts, trim, jersey, jersey]);
    } else {
      final pelvis = pose.pelvis!;
      PitchPoint waist(double y, double z) =>
          pelvis.transform(PitchPoint(0, hip + y, z));
      // Contour the hips, lumbar curve, shoulder blades, and neck instead
      // of draping a wide hexagonal shell across the rear silhouette.
      mesh.rings(
          [
            _Ring(waist(-.114, .002), .180, .110),
            _Ring(waist(-.065, .010), .194, .128),
            _Ring(waist(-.010, .011), .183, .122),
            _Ring(p(0, hip + .045, .010), .166, .103),
            _Ring(p(0, hip + .115, .017), .160, .105),
            _Ring(p(0, hip + .205, .019), .174, .116),
            _Ring(p(0, hip + .312, .022), .197, .123),
            _Ring(p(0, hip + .405, .021), .212, .116),
            _Ring(p(0, hip + .456, .016), .204, .103),
            _Ring(p(0, hip + .500, .012), .156, .079),
            _Ring(p(0, hip + .536, .010), .089, .069),
          ],
          pose,
          [
            shorts,
            shorts,
            shorts,
            jersey,
            jersey,
            jersey,
            jersey,
            jersey,
            jersey,
            jersey,
          ],
          smooth: true);
    }
    mesh.tube(p(0, hip + .51, .005), p(0, hip + .55, .005), .087, .078, trim);
    mesh.tube(p(0, hip + .55, .006), p(0, hip + .625, .004), .075, .071, skin);
    mesh.ellipsoid(p(0, hip + .69, -.005), pose, .104, .135, .097, skin,
        sides: 12);
    mesh.ellipsoid(p(0, hip + .773, .015), pose, .104, .067, .089, hair,
        sides: 11);
    // Nose and ears are mesh detail, caught by the front light as the keeper turns.
    mesh.ellipsoid(p(0, hip + .674, -.098), pose, .029, .035, .029, skin,
        sides: 6);
    for (final side in [-1, 1]) {
      final a = p((keeperKit ? .196 : .172) * side,
          hip + (keeperKit ? .445 : .432), .012);
      final elbow = joint(side < 0 ? _Joint.leftElbow : _Joint.rightElbow);
      final hand = joint(side < 0 ? _Joint.leftHand : _Joint.rightHand);
      final legRoot = pose.legHip(side);
      final knee = joint(side < 0 ? _Joint.leftKnee : _Joint.rightKnee);
      final foot = side < 0 ? _Joint.leftFoot : _Joint.rightFoot;
      final ankle = _ankle(pose, foot);
      final sleeve = _mix(a, elbow, .52);
      if (keeperKit) {
        mesh.tube(a, sleeve, .092, .073, jersey);
        final wrist = _mix(elbow, hand, .84);
        mesh.tube(sleeve, elbow, .073, .059, trim);
        mesh.tube(elbow, wrist, .059, .038, jersey);
        mesh.tube(wrist, hand, .043, .046, accent);
        mesh.ellipsoid(hand, pose, .060, .060, .045, softAccent, sides: 9);
      } else {
        final back = pose.vector(const PitchPoint(0, 0, 1));
        mesh.limb([
          _LimbRing(a, .074, .084, jersey),
          _LimbRing(_mix(a, elbow, .26), .079, .080, jersey),
          _LimbRing(sleeve, .071, .070, trim),
          _LimbRing(_mix(a, elbow, .59), .066, .065, skin),
          _LimbRing(elbow, .050, .052, skin),
          _LimbRing(_mix(elbow, hand, .31), .051, .049, skin),
          _LimbRing(_mix(elbow, hand, .72), .038, .037, skin),
          _LimbRing(hand, .030, .032, skin),
        ], back);
        mesh.ellipsoid(hand, pose, .043, .052, .037, skin, sides: 8);
      }
      if (keeperKit) {
        mesh.tube(legRoot, _mix(legRoot, knee, .68), .103, .080, shorts);
        mesh.tube(_mix(legRoot, knee, .68), knee, .080, .062, skin);
        mesh.tube(knee, _mix(knee, ankle, .22), .061, .065, skin);
        mesh.tube(_mix(knee, ankle, .22), ankle, .065, .041, sock);
        mesh.tube(
            _mix(knee, ankle, .29), _mix(knee, ankle, .38), .066, .065, accent);
        final shoe = ankle + pose.vector(const PitchPoint(0, -.028, -.073));
        mesh.ellipsoid(shoe + pose.vector(const PitchPoint(0, -.032, -.006)),
            pose, .059, .020, .115, trim,
            sides: 8);
        mesh.ellipsoid(shoe, pose, .057, .056, .121, boot, sides: 10);
        mesh.ellipsoid(shoe + pose.vector(const PitchPoint(0, .046, -.036)),
            pose, .025, .009, .043, softAccent,
            sides: 7);
      } else {
        // One continuous skin around each leg, with a shared ring over
        // the kneecap. Separate tubes had exposed flat ends at deep bends.
        PitchPoint upper(double t) => _mix(legRoot, knee, t);
        PitchPoint lower(double t) => _mix(knee, ankle, t);
        mesh.limb([
          _LimbRing(upper(-.10), .104, .111, shorts),
          _LimbRing(upper(.20), .107, .104, shorts),
          _LimbRing(upper(.49), .092, .091, shorts),
          _LimbRing(upper(.64), .081, .079, shorts),
          _LimbRing(upper(.72), .076, .074, skin),
          _LimbRing(upper(.89), .062, .059, skin),
          _LimbRing(knee, .057, .060, skin),
          _LimbRing(lower(.12), .056, .055, skin),
          _LimbRing(lower(.24), .063, .062, accent),
          _LimbRing(lower(.29), .065, .069, sock),
          _LimbRing(lower(.44), .066, .073, sock),
          _LimbRing(lower(.65), .055, .059, sock),
          _LimbRing(lower(.85), .044, .046, sock),
          _LimbRing(ankle, .037, .041, sock),
        ], pose.pelvis!.vector(const PitchPoint(1, 0, 0)));
        final bootPose = pose.boot(foot);
        final shoe = bootPose.transform(const PitchPoint(0, -.026, -.075));
        mesh.ellipsoid(bootPose.transform(const PitchPoint(0, -.053, -.076)),
            bootPose, .051, .015, .112, softAccent,
            sides: 9);
        mesh.ellipsoid(shoe, bootPose, .053, .046, .118, boot, sides: 10);
        mesh.ellipsoid(bootPose.transform(const PitchPoint(0, .015, -.102)),
            bootPose, .023, .006, .044, softAccent,
            sides: 7);
      }
    }
    // A small front block reads as the keeper's team crest, while the
    // striker's back number stays readable from the playing camera.
    if (keeperKit) {
      mesh.face([
        p(-.12, hip + .375, -.104),
        p(-.077, hip + .375, -.110),
        p(-.081, hip + .33, -.111),
        p(-.111, hip + .323, -.106),
      ], softAccent, reverse: true);
    }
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
      {this.hips = .91,
      this.pivot = 0,
      this.pelvis,
      this.lBoot,
      this.rBoot,
      this.worldJoints = const {}})
      : cy = math.cos(yaw),
        sy = math.sin(yaw),
        cr = math.cos(roll),
        sr = math.sin(roll),
        cp = math.cos(pitch),
        sp = math.sin(pitch);
  final PitchPoint root;
  final double cy, sy, cr, sr, cp, sp, hips, pivot;
  final _BodyPose? pelvis, lBoot, rBoot;
  PitchPoint get groundRoot => pelvis?.root ?? root;
  PitchPoint legHip(int side) =>
      (pelvis ?? this).transform(PitchPoint(side * .095, hips - .064, 0));
  _BodyPose boot(_Joint foot) =>
      (foot == _Joint.leftFoot ? lBoot : rBoot) ??
      _BodyPose(joint(foot), math.atan2(sy, cy), math.atan2(sr, cr),
          math.atan2(sp, cp), (_) => const PitchPoint(0, 0, 0));
  final Map<_Joint, PitchPoint> worldJoints;
  final PitchPoint Function(_Joint joint) joints;
  PitchPoint vector(PitchPoint v) {
    final y = v.y * cp - v.z * sp;
    final z = v.y * sp + v.z * cp;
    final xx = v.x * cr - y * sr;
    final yy = v.x * sr + y * cr;
    return PitchPoint(xx * cy + z * sy, yy, z * cy - xx * sy);
  }

  PitchPoint transform(PitchPoint v) =>
      root + vector(PitchPoint(v.x, v.y - pivot, v.z));
  PitchPoint joint(_Joint j) => worldJoints[j] ?? transform(joints(j));
}

PitchPoint _penaltyFlight(
    double t, PitchPoint strike, double pace, double curve) {
  const radius = .11;
  const bar = PenaltyCamera3D.goalHeight;
  final line = _mix(PenaltyCamera3D.ballSpot, strike, t);
  final bow = 4 * t * (1 - t);
  final lift =
      (.08 + .42 * (1 - pace)) * (.63 + .37 * (strike.y / bar).clamp(0.0, 1.0));
  final ball = line + PitchPoint(curve * bow * (.36 + .88 * t), lift * bow, 0);
  return PitchPoint(ball.x, math.max(radius, ball.y), ball.z);
}

PitchPoint _mix(PitchPoint a, PitchPoint b, double t) => a * (1 - t) + b * t;

double _range(double t, double begin, double end) =>
    ((t - begin) / (end - begin)).clamp(0.0, 1.0);

double _lerp(double a, double b, double t) => a + (b - a) * t;

double _smooth(double t) => t * t * (3 - 2 * t);

PitchPoint _hermitePitch(double t, double start, double end, PitchPoint a,
    PitchPoint b, PitchPoint da, PitchPoint db) {
  final u = _range(t, start, end);
  final u2 = u * u, u3 = u2 * u;
  final span = end - start;
  return _mix(a, b, 3 * u2 - 2 * u3) +
      da * (span * (u3 - 2 * u2 + u)) +
      db * (span * (u3 - u2));
}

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

class _LimbRing {
  const _LimbRing(this.center, this.width, this.depth, this.color);
  final PitchPoint center;
  final double width, depth;
  final Color color;
}

class _Face {
  _Face(this.points, this.color, this.shading)
      : depth = points.fold<double>(0, (sum, p) => sum + p.z) / points.length;
  final List<PitchPoint> points;
  final Color color;
  final List<Color>? shading;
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

  Color _lit(Color base, PitchPoint normal) {
    final key = math.max(0.0, normal.dot(_sun));
    final fill = math.max(0.0, normal.x * .72 - normal.z * .42);
    int channel(int c, double tint) =>
        (c * (.56 + .43 * key) + tint * fill).round().clamp(0, 255);
    return Color.fromARGB(255, channel(base.red, 6), channel(base.green, 13),
        channel(base.blue, 20));
  }

  void face(List<PitchPoint> p, Color base,
      {bool reverse = false, List<PitchPoint>? normals}) {
    final ab = p[1] - p[0], ac = p[2] - p[0];
    final normal = (reverse ? ac.cross(ab) : ab.cross(ac)).unit;
    _faces.add(_Face(
        p, _lit(base, normal), normals?.map((n) => _lit(base, n)).toList()));
  }

  void _skin(List<PitchPoint> a, List<PitchPoint> b, Color base,
      {int? patchRow,
      bool reverse = false,
      List<PitchPoint>? an,
      List<PitchPoint>? bn}) {
    for (var i = 0; i < a.length; i++) {
      final j = (i + 1) % a.length;
      final panel = patchRow != null &&
          ((i + patchRow * 2) % 5 == 0 || (patchRow == 2 && i == 8));
      face([a[i], b[i], b[j], a[j]], panel ? const Color(0xFF1D2A36) : base,
          reverse: reverse,
          normals:
              an == null || bn == null ? null : [an[i], bn[i], bn[j], an[j]]);
    }
  }

  void rings(List<_Ring> rings, _BodyPose pose, List<Color> colors,
      {bool smooth = false}) {
    final circle = _unitCircle(smooth ? 14 : 10);
    final ring = rings
        .map((r) => circle
            .map((q) =>
                r.center + pose.vector(PitchPoint(q.x * r.rx, 0, q.z * r.rz)))
            .toList())
        .toList();
    final normals = <List<PitchPoint>>[];
    if (smooth) {
      for (var i = 0; i < rings.length; i++) {
        final previous = rings[math.max(0, i - 1)];
        final next = rings[math.min(rings.length - 1, i + 1)];
        final span = (next.center - previous.center).length;
        final drx = (next.rx - previous.rx) / span;
        final drz = (next.rz - previous.rz) / span;
        normals.add(circle
            .map((q) => pose.vector(
                PitchPoint(q.x, -(drx * q.x * q.x + drz * q.z * q.z), q.z)
                    .unit))
            .toList());
      }
    }
    for (var i = 0; i < ring.length - 1; i++) {
      _skin(ring[i], ring[i + 1], colors[i],
          an: smooth ? normals[i] : null, bn: smooth ? normals[i + 1] : null);
    }
    face(ring.first, colors.first);
    face(ring.last.reversed.toList(), colors.last);
  }

  void limb(List<_LimbRing> rings, PitchPoint right) {
    List<PitchPoint>? last, lastNormals;
    for (var i = 0; i < rings.length; i++) {
      final ring = rings[i];
      final previous = rings[math.max(0, i - 1)].center;
      final next = rings[math.min(rings.length - 1, i + 1)].center;
      final axis =
          ((ring.center - previous).unit + (next - ring.center).unit).unit;
      final u = (right - axis * right.dot(axis)).unit;
      final v = axis.cross(u).unit;
      final points = <PitchPoint>[], normals = <PitchPoint>[];
      for (final q in _unitCircle(10)) {
        points
            .add(ring.center + u * (ring.width * q.x) + v * (ring.depth * q.z));
        normals.add((u * (q.x / ring.width) + v * (q.z / ring.depth)).unit);
      }
      if (last != null) {
        _skin(last, points, rings[i - 1].color, an: lastNormals, bn: normals);
      }
      last = points;
      lastNormals = normals;
    }
  }

  void tube(PitchPoint from, PitchPoint to, double r0, double r1, Color color) {
    final axis = (to - from).unit;
    final ref = axis.x.abs() > .8
        ? const PitchPoint(0, 0, 1)
        : const PitchPoint(1, 0, 0);
    final u = axis.cross(ref).unit, v = u.cross(axis);
    final a = <PitchPoint>[], b = <PitchPoint>[], normal = <PitchPoint>[];
    for (final q in _unitCircle(7)) {
      final ray = u * q.x + v * q.z;
      a.add(from + ray * r0);
      b.add(to + ray * r1);
      normal.add(ray);
    }
    _skin(a, b, color, an: normal, bn: normal);
    face(a, color);
    face(b.reversed.toList(), color);
  }

  void ellipsoid(PitchPoint center, _BodyPose pose, double rx, double ry,
      double rz, Color base,
      {int sides = 9, bool patches = false}) {
    List<PitchPoint>? last, lastNormals;
    final n = patches ? 8 : 5;
    for (var lat = 0; lat <= n; lat++) {
      final tilt = math.pi * (lat / n - .5);
      final sin = math.sin(tilt), cos = math.cos(tilt);
      final row = _unitCircle(sides)
          .map((q) =>
              center +
              pose.vector(PitchPoint(q.x * cos * rx, sin * ry, q.z * cos * rz)))
          .toList();
      final normals = _unitCircle(sides)
          .map((q) => pose.vector(
              PitchPoint(q.x * cos / rx, sin / ry, q.z * cos / rz).unit))
          .toList();
      if (last != null) {
        _skin(last, row, base,
            patchRow: patches ? lat : null, an: lastNormals, bn: normals);
      }
      last = row;
      lastNormals = normals;
    }
  }

  void draw(Canvas canvas, PenaltyCamera3D camera) {
    _faces.sort((a, b) => a.depth.compareTo(b.depth));
    final paint = Paint()..isAntiAlias = true;
    for (final f in _faces) {
      paint.color = f.color;
      paint.shader = null;
      final points = f.points.map(camera.project).toList();
      final colors = f.shading;
      if (colors != null) {
        int light(Color c) => c.red + c.green * 2 + c.blue;
        var low = 0, high = 0;
        for (var i = 1; i < colors.length; i++) {
          if (light(colors[i]) < light(colors[low])) low = i;
          if (light(colors[i]) > light(colors[high])) high = i;
        }
        if (light(colors[high]) - light(colors[low]) > 15 &&
            (points[low] - points[high]).distanceSquared > 25) {
          paint.shader = ui.Gradient.linear(
              points[low], points[high], [colors[low], colors[high]]);
        } else {
          paint.color = Color.lerp(colors[low], colors[high], .5)!;
        }
      }
      canvas.drawPath(Path()..addPolygon(points, true), paint);
    }
  }
}
