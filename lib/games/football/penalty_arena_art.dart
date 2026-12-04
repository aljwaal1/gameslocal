import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'penalty_scene_geometry.dart';

/// The stadium is scenery, not part of input, actor motion, or goal geometry.
class PenaltyArenaArt {
  ui.Picture? _picture;
  Size? _size;
  Rect? _goal;
  ui.Image? _stadium;

  void paint(Canvas canvas, Size size, Rect goal, {ui.Image? stadium}) {
    if (!size.isFinite || size.width < 1 || size.height < 1 || goal.isEmpty)
      return;
    if (_picture == null ||
        _size != size ||
        _goal != goal ||
        !identical(_stadium, stadium)) {
      _picture?.dispose();
      _size = size;
      _goal = goal;
      _stadium = stadium;
      final recorder = ui.PictureRecorder();
      final layer = Canvas(recorder);
      _paintBackdrop(layer, size, goal, stadium);
      _paintTurf(layer, size, goal);
      _paintGoal(layer, size, goal);
      _picture = recorder.endRecording();
    }
    canvas.drawPicture(_picture!);
  }

  /// Center-crop the art around the tunnel without stretching either stand.
  static Rect backdropSource(Size source, Size destination) {
    final ratio = destination.aspectRatio;
    final width = math.min(source.width, source.height * ratio);
    final height = width / ratio;
    return Rect.fromCenter(
      center: source.center(Offset.zero),
      width: width,
      height: height,
    );
  }

  void dispose() {
    _picture?.dispose();
    _picture = null;
  }

  void _paintBackdrop(Canvas canvas, Size size, Rect goal, ui.Image? stadium) {
    final whole = Offset.zero & size;
    final imageRect = Rect.fromLTWH(
      0,
      0,
      size.width,
      (goal.bottom + size.height * .11).clamp(1.0, size.height).toDouble(),
    );
    canvas.drawRect(whole, Paint()..color = const Color(0xFF071421));
    if (stadium != null) {
      final source = backdropSource(
        Size(stadium.width.toDouble(), stadium.height.toDouble()),
        imageRect.size,
      );
      canvas.drawImageRect(
        stadium,
        source,
        imageRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
    canvas.drawRect(
      imageRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x12081422), Color(0x22091B2D), Color(0xE706191D)],
          stops: [0, .62, 1],
        ).createShader(imageRect),
    );

    // Cool floodlight spill and a narrow unbranded LED ribbon.
    for (final x in [.12, .88]) {
      final glow = Rect.fromCircle(
        center: Offset(size.width * x, size.height * .07),
        radius: size.width * .42,
      );
      canvas.drawOval(
        glow,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0x306BD9FF), Color(0x004FA0DD)],
          ).createShader(glow),
      );
    }
    final band = Rect.fromLTWH(
      0,
      goal.bottom - size.height * .018,
      size.width,
      size.height * .022,
    );
    canvas.drawRect(band, Paint()..color = const Color(0xD5071C24));
    canvas.drawLine(
      band.topLeft,
      band.topRight,
      Paint()
        ..strokeWidth = 1.2
        ..shader = const LinearGradient(
          colors: [Color(0xFF1E3549), Color(0xFF39AA9D), Color(0xFF1E3549)],
        ).createShader(band),
    );
  }

  void _paintTurf(Canvas canvas, Size size, Rect goal) {
    final w = size.width;
    final h = size.height;
    final scene = PenaltySceneGeometry(size, goal);
    final horizon = scene.pitchBack;
    final depth = h - horizon;
    final goalDepth = (scene.goalLine - horizon) / depth;
    final surface = Rect.fromLTRB(0, horizon, w, h);
    Offset point(double x, double t) => scene.turf(x, t);
    double y(double t) => point(0, t).dy;
    Path strip(double a, double b) => Path()
      ..moveTo(point(-1, a).dx, y(a))
      ..lineTo(point(1, a).dx, y(a))
      ..lineTo(point(1, b).dx, y(b))
      ..lineTo(point(-1, b).dx, y(b))
      ..close();
    canvas.save();
    canvas.clipPath(strip(0, 1));
    canvas.drawRect(
      surface,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF14372E), Color(0xFF287455), Color(0xFF369161)],
          stops: [0, .36, 1],
        ).createShader(surface),
    );
    // Narrower, quieter distant bands; wider cuts and stronger texture near
    // the camera. Every band follows the same perspective as the touchlines.
    final marking = Paint();
    for (var n = 0; n < 9; n++) {
      final start = math.pow(n / 9, 1.64).toDouble();
      final end = math.pow((n + 1) / 9, 1.64).toDouble();
      marking.color =
          n.isEven ? const Color(0x247FE1A8) : const Color(0x14051F19);
      canvas.drawPath(strip(start, end), marking);
    }
    final grain = math.Random(61);
    final blade = Paint()..strokeCap = StrokeCap.round;
    final grains = List.generate(12, (_) => <Offset>[]);
    for (var n = 0; n < 2600; n++) {
      final t = grain.nextDouble();
      final p = point(grain.nextDouble() * 2 - 1, t);
      grains[(t * 6).floor() * 2 + n % 2].add(p);
    }
    for (var b = 0; b < grains.length; b++) {
      final t = (b ~/ 2 + .5) / 6;
      blade
        ..strokeWidth = .35 + .78 * t
        ..color = (b.isEven ? const Color(0xFF071E20) : const Color(0xFFA9EBC3))
            .withAlpha((20 + t * 40).round());
      canvas.drawPoints(ui.PointMode.points, grains[b], blade);
    }

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.25
      ..color = const Color(0xAAE2FFE9);
    final outer = Path()
      ..moveTo(point(-.98, 1).dx, h)
      ..lineTo(point(-.98, goalDepth).dx, scene.goalLine)
      ..lineTo(point(.98, goalDepth).dx, scene.goalLine)
      ..lineTo(point(.98, 1).dx, h);
    canvas.drawPath(outer, line);
    void box(double span, double far) {
      final leftEdge = point(-span, far);
      final rightEdge = point(span, far);
      final border = Path()
        ..moveTo(point(-span, goalDepth).dx, scene.goalLine)
        ..lineTo(leftEdge.dx, leftEdge.dy)
        ..lineTo(rightEdge.dx, rightEdge.dy)
        ..lineTo(point(span, goalDepth).dx, scene.goalLine);
      canvas.drawPath(border, line);
    }

    box(.77, .48);
    box(.41, .18);
    final arc = Rect.fromCenter(
      center: Offset(w * .5, y(.47)),
      width: w * .33,
      height: depth * .23,
    );
    canvas.drawArc(arc, 0, math.pi, false, line);
    canvas.drawCircle(
      Offset(w * .5, h * .805),
      2.4,
      Paint()..color = const Color(0xCCE2FFE9),
    );
    canvas.restore();
  }

  void _paintGoal(Canvas canvas, Size size, Rect front) {
    final back = PenaltySceneGeometry(size, front).netBack;
    final dark = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xC30A1B26), Color(0xD0113235), Color(0xEA0C2824)],
      ).createShader(front);
    canvas.drawRect(back, dark);
    final roof = Path()
      ..moveTo(front.left, front.top)
      ..lineTo(front.right, front.top)
      ..lineTo(back.right, back.top)
      ..lineTo(back.left, back.top)
      ..close();
    canvas.drawPath(roof, Paint()..color = const Color(0xAA071B26));
    for (final left in [true, false]) {
      final x = left ? front.left : front.right;
      final rear = left ? back.left : back.right;
      final cheek = Path()
        ..moveTo(x, front.top)
        ..lineTo(rear, back.top)
        ..lineTo(rear, back.bottom)
        ..lineTo(x, front.bottom)
        ..close();
      canvas.drawPath(cheek, Paint()..color = const Color(0xA116363F));
    }
    final netFloor = Path()
      ..moveTo(back.left, back.bottom)
      ..lineTo(back.right, back.bottom)
      ..lineTo(front.right, front.bottom)
      ..lineTo(front.left, front.bottom)
      ..close();
    canvas.drawPath(netFloor, Paint()..color = const Color(0xCB0A2825));
    final mesh = Paint()
      ..strokeWidth = .55
      ..color = const Color(0x729CCBD1);
    for (var col = 0; col <= 16; col++) {
      final t = col / 16;
      final rearX = back.left + back.width * t;
      canvas.drawLine(
        Offset(rearX, back.top),
        Offset(rearX, back.bottom),
        mesh,
      );
      canvas.drawLine(
        Offset(front.left + front.width * t, front.top),
        Offset(rearX, back.top),
        mesh,
      );
    }
    for (var row = 0; row <= 8; row++) {
      final t = row / 8;
      final y = back.top + back.height * t;
      canvas.drawLine(Offset(back.left, y), Offset(back.right, y), mesh);
      canvas.drawLine(
        Offset(front.left, front.top + front.height * t),
        Offset(back.left, y),
        mesh,
      );
      canvas.drawLine(
        Offset(front.right, front.top + front.height * t),
        Offset(back.right, y),
        mesh,
      );
    }
    canvas.drawRect(
      back,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .85
        ..color = const Color(0x9988AEB8),
    );
    final post = Path()
      ..moveTo(front.left, front.bottom)
      ..lineTo(front.left, front.top)
      ..lineTo(front.right, front.top)
      ..lineTo(front.right, front.bottom);
    final thickness = (front.width * .024).clamp(2.5, 7.0).toDouble();
    canvas.drawPath(
      post,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness + 3
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xAA071620),
    );
    canvas.drawPath(
      post,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFFFFF), Color(0xFFB5D9EA), Color(0xFF8DAFB3)],
        ).createShader(front),
    );
  }
}
