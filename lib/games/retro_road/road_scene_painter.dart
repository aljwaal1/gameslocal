import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'road_scene_geometry.dart';

enum RoadSceneWeather { day, sunset, night, fog, snow, rain }

@immutable
class RoadTrafficVisual {
  const RoadTrafficVisual(this.x, this.y, this.lane);
  final double x, y;
  final int lane;
}

/// Smooth vector presentation of the unchanged normalized road simulation.
class RoadScenePainter extends CustomPainter {
  const RoadScenePainter({
    required this.playerX,
    this.opponentX,
    this.aimX,
    required this.traffic,
    required this.weather,
    required this.travel,
    this.steer = 0,
    this.localIsHost = true,
  });
  final double playerX;
  final bool localIsHost;
  final double? opponentX, aimX;
  final List<RoadTrafficVisual> traffic;
  final RoadSceneWeather weather;
  final double travel, steer;

  bool get dark => weather == RoadSceneWeather.night;
  bool get wet => weather == RoadSceneWeather.rain;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final g = RoadSceneGeometry(size, travel: travel);
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    _landscape(canvas, g, bounds);
    _road(canvas, g, bounds);
    _roadside(canvas, g);
    final sorted = [...traffic]..sort((a, b) => a.y.compareTo(b.y));
    for (final car in sorted) {
      if (car.y < -.02 || car.y > 1.25) continue;
      _car(canvas, g, car.x, car.y, _palette[car.lane.abs() % _palette.length]);
    }
    if (dark || wet || weather == RoadSceneWeather.fog) _headlights(canvas, g);
    final aim = aimX;
    if (aim != null && (aim - playerX).abs() > .025) {
      final spot = g
          .project(aim, RoadSceneGeometry.playerY)
          .translate(0, math.min(size.width * .088, size.height * .15) * .44);
      final ring = Rect.fromCenter(center: spot, width: 23, height: 9);
      canvas.drawOval(ring, Paint()..color = const Color(0xE6111C29));
      canvas.drawOval(
          ring,
          Paint()
            ..color = const Color(0xFFF4FAFC)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
      canvas.drawCircle(
          spot, 2, Paint()..color = localIsHost ? _hostPaint : _guestPaint);
    }
    if (opponentX != null) {
      _car(
        canvas,
        g,
        opponentX!,
        RoadSceneGeometry.playerY,
        localIsHost ? _guestPaint : _hostPaint,
        remote: true,
      );
    }
    _car(
      canvas,
      g,
      playerX,
      RoadSceneGeometry.playerY,
      localIsHost ? _hostPaint : _guestPaint,
      lean: steer,
    );
    _atmosphere(canvas, g, bounds);
    canvas.restore();
  }

  static const _hostPaint = Color(0xFF43C7F4);
  static const _guestPaint = Color(0xFFFFA45D);

  static const _palette = [
    Color(0xFFF25451),
    Color(0xFFF7C952),
    Color(0xFF57D5A2),
    Color(0xFFB694F4),
    Color(0xFFF9A96C),
  ];

  void _landscape(Canvas c, RoadSceneGeometry g, Rect bounds) {
    final s = g.size;
    final sky = switch (weather) {
      RoadSceneWeather.day => const [Color(0xFF53B9DB), Color(0xFFD3F4EC)],
      RoadSceneWeather.sunset => const [Color(0xFF674D91), Color(0xFFFFBC78)],
      RoadSceneWeather.night => const [Color(0xFF111F36), Color(0xFF42536D)],
      RoadSceneWeather.fog => const [Color(0xFFA9BEC6), Color(0xFFD8E1DF)],
      RoadSceneWeather.snow => const [Color(0xFFADC8D9), Color(0xFFE8F0F2)],
      RoadSceneWeather.rain => const [Color(0xFF566C82), Color(0xFF99ACB3)],
    };
    c.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: sky,
        ).createShader(Rect.fromLTWH(0, 0, s.width, s.height * .3)),
    );
    if (weather == RoadSceneWeather.day ||
        weather == RoadSceneWeather.sunset ||
        dark) {
      final sun = Offset(s.width * .77, s.height * .065);
      final radius = math.min(s.width * .044, s.height * .043);
      c.drawCircle(
        sun,
        radius * 2.5,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFFFE3AF).withValues(alpha: .25),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: sun, radius: radius * 2.5)),
      );
      c.drawCircle(
        sun,
        radius,
        Paint()
          ..color = dark ? const Color(0xFFDCE6EE) : const Color(0xFFFFE7AF),
      );
    }
    final hills = Path()
      ..moveTo(0, s.height * .15)
      ..cubicTo(
        s.width * .1,
        s.height * .02,
        s.width * .2,
        s.height * .06,
        s.width * .34,
        s.height * .13,
      )
      ..cubicTo(
        s.width * .53,
        s.height * .02,
        s.width * .64,
        s.height * .10,
        s.width * .76,
        s.height * .115,
      )
      ..quadraticBezierTo(
        s.width * .9,
        s.height * .035,
        s.width,
        s.height * .13,
      )
      ..lineTo(s.width, s.height * .25)
      ..lineTo(0, s.height * .25)
      ..close();
    c.drawPath(
      hills,
      Paint()
        ..color = dark
            ? const Color(0xFF344D58)
            : const Color(0xFF6F938D).withValues(alpha: .6),
    );
    final ground = weather == RoadSceneWeather.snow
        ? const Color(0xFFD8E4E7)
        : dark
            ? const Color(0xFF263D39)
            : const Color(0xFF508D61);
    c.drawRect(
      Rect.fromLTWH(0, s.height * RoadSceneGeometry.horizon, s.width, s.height),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(ground, sky.last, .35)!, ground],
        ).createShader(bounds),
    );
    for (var side = 0; side < 2; side++) {
      final verge = Path()
        ..moveTo(side == 0 ? 0 : s.width, s.height * RoadSceneGeometry.horizon);
      for (var i = 0; i <= 16; i++) {
        final y = i / 16;
        final p = g.project(side == 0 ? -.02 : 1.02, y);
        verge.lineTo(
          p.dx + (side == 0 ? -1 : 1) * math.sin(i * 2.3) * 8 * g.depthScale(y),
          p.dy,
        );
      }
      verge.lineTo(side == 0 ? 0 : s.width, s.height);
      verge.close();
      c.drawPath(
        verge,
        Paint()
          ..color = (dark ? const Color(0xFF1B322E) : const Color(0xFF52785D))
              .withValues(alpha: weather == RoadSceneWeather.snow ? .12 : .35),
      );
    }
  }

  Path _strip(
    RoadSceneGeometry g,
    double left,
    double right,
    double top,
    double bottom, {
    double height = 0,
  }) {
    final segments = math.max(1, ((bottom - top) * 24).ceil());
    Offset point(double x, int i) {
      final y = top + (bottom - top) * i / segments;
      return g.project(x, y).translate(0, -height * g.depthScale(y));
    }

    final first = point(left, 0);
    final path = Path()..moveTo(first.dx, first.dy);
    for (var i = 0; i <= segments; i++) {
      final p = point(right, i);
      path.lineTo(p.dx, p.dy);
    }
    for (var i = segments; i > 0; i--) {
      final p = point(left, i);
      path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  void _roadside(Canvas canvas, RoadSceneGeometry g) {
    final paint = Paint();
    final unit = math.min(g.size.width, g.size.height);
    final trees = List.generate(
        22,
        (i) => (
              index: i,
              y: (i * .064 + travel * .0025) % 1.4,
            ))
      ..sort((a, b) => a.y.compareTo(b.y));
    for (final tree in trees) {
      final side = tree.index.isEven ? -1 : 1;
      final x = .5 + side * (.52 + (tree.index % 5) * .035);
      final base = g.project(x, tree.y);
      final scale = g.depthScale(tree.y);
      final height = unit * (.12 + (tree.index % 3) * .031) * scale;
      final spread = height * .24;
      if (base.dx < -spread || base.dx > g.size.width + spread) continue;
      final air = 1 - scale.clamp(0.0, 1.0);
      final foliage = Color.lerp(
        dark ? const Color(0xff172e30) : const Color(0xff244a39),
        const Color(0xff89a69f),
        air * .68,
      )!;
      canvas.drawOval(
        Rect.fromCenter(
            center: base, width: height * .85, height: height * .16),
        paint..color = const Color(0x55304134),
      );
      canvas.drawLine(
          base,
          base.translate(0, -height * .52),
          paint
            ..color = const Color(0xff554536)
            ..strokeWidth = math.max(.6, height * .045));
      for (var tier = 0; tier < 3; tier++) {
        final top = base.dy - height * (1 - tier * .18);
        final width = spread * (.65 + tier * .22);
        canvas.drawPath(
          Path()
            ..moveTo(base.dx, top)
            ..lineTo(base.dx - width, top + height * .51)
            ..quadraticBezierTo(base.dx, top + height * .57, base.dx + width,
                top + height * .51)
            ..close(),
          paint..color = foliage,
        );
      }
    }
  }

  void _road(Canvas c, RoadSceneGeometry g, Rect bounds) {
    final shoulder = _strip(g, .072, .928, 0, 1.4);
    c.drawPath(
      shoulder,
      Paint()
        ..color = weather == RoadSceneWeather.snow
            ? const Color(0xFFF0F3EF)
            : const Color(0xFF8E8878),
    );
    final road = _strip(g, .1, .9, 0, 1.4);
    c.drawPath(
      road,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF495568), Color(0xFF171F2A)]
              : const [Color(0xFF596270), Color(0xFF272F39)],
        ).createShader(bounds),
    );
    c.save();
    c.clipPath(road);
    // Subtle tire-polished bands converge with the road instead of sliding
    // over the scene in screen space.
    for (final lane in [.28, .40, .52, .64, .76]) {
      for (final offset in [-.026, .026]) {
        c.drawPath(
          _strip(g, lane + offset - .011, lane + offset + .011, 0, 1.4),
          Paint()..color = const Color(0x16111820),
        );
      }
    }
    // Deterministic low contrast aggregate texture, independent of gameplay RNG.
    final grain = Paint();
    for (var i = 0; i < 420; i++) {
      final y = (i * .2173 + travel * .0025) % 1.4;
      final x = .1 + ((i * .7317) % .8);
      c.drawCircle(
        g.project(x, y),
        (.5 + (i % 3) * .19) * g.depthScale(y),
        grain
          ..color =
              i.isEven ? const Color(0x18ffffff) : const Color(0x20000000),
      );
    }
    if (wet) {
      for (var i = 0; i < 7; i++) {
        final x = .2 + i * .1;
        c.drawPath(
          _strip(g, x, x + .015, .1, 1.3),
          Paint()..color = const Color(0xFFCADBE5).withValues(alpha: .06),
        );
      }
    }
    c.restore();
    for (final edge in [.106, .894]) {
      c.drawPath(
        _strip(g, edge - .003, edge + .003, 0, 1.4),
        Paint()..color = const Color(0xFFFFF7DC),
      );
    }
    // Draw only the four separators between the five traffic lanes.
    for (final x in [.34, .46, .58, .70]) {
      for (var i = 0; i < 8; i++) {
        final y = ((i * .17 + travel * .003) % 1.36) - .1;
        if (y + .072 < 0) continue;
        c.drawPath(
          _strip(g, x - .0024, x + .0024, math.max(0.0, y), y + .072),
          Paint()..color = const Color(0xFFE7ECF2).withValues(alpha: .86),
        );
      }
    }
    final railHeight = math.min(g.size.width, g.size.height) * .034;
    for (final edge in [.062, .938]) {
      for (var i = 0; i < 10; i++) {
        final y = ((i * .14 + travel * .003) % 1.4);
        final point = g.project(edge, y);
        final scale = g.depthScale(y);
        c.drawLine(
          point,
          point.translate(0, -railHeight * scale),
          Paint()
            ..color = const Color(0xFF5C6771)
            ..strokeWidth = 3 * scale,
        );
      }
      c.drawPath(
        _strip(g, edge - .012, edge + .012, 0, 1.4),
        Paint()..color = const Color(0x57232c33),
      );
      c.drawPath(
        _strip(g, edge - .006, edge + .006, 0, 1.4, height: railHeight),
        Paint()..color = const Color(0xff81909a),
      );
      c.drawPath(
        _strip(g, edge - .003, edge + .003, 0, 1.4, height: railHeight + 1.2),
        Paint()..color = const Color(0xffd7e0e3),
      );
    }
    if (weather == RoadSceneWeather.fog) {
      final fog = Rect.fromLTWH(
        0,
        g.size.height * .12,
        g.size.width,
        g.size.height * .4,
      );
      c.drawRect(
        fog,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFFE0E8E8).withValues(alpha: .62),
              Colors.transparent,
            ],
          ).createShader(fog),
      );
    }
  }

  void _headlights(Canvas c, RoadSceneGeometry g) {
    final p = g.project(playerX, RoadSceneGeometry.playerY);
    final top = g.project(playerX, .35);
    final width = g.carSize(.82).width;
    final beam = Path()
      ..moveTo(p.dx - width * .38, p.dy - width * .6)
      ..lineTo(top.dx - width * 1.8, top.dy)
      ..quadraticBezierTo(
        top.dx,
        top.dy - width * .3,
        top.dx + width * 1.8,
        top.dy,
      )
      ..lineTo(p.dx + width * .38, p.dy - width * .6)
      ..close();
    c.drawPath(
      beam,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            const Color(0xFFFFF0CB).withValues(alpha: .20),
            const Color(0xFFFFF0CB).withValues(alpha: .015),
          ],
        ).createShader(beam.getBounds()),
    );
  }

  void _car(
    Canvas canvas,
    RoadSceneGeometry geometry,
    double x,
    double y,
    Color body, {
    double lean = 0,
    bool remote = false,
  }) {
    final width = geometry.carSize(y).width;
    final safeLean = lean.isFinite ? lean.clamp(-.065, .065).toDouble() : 0.0;
    final camera = _CarCamera(
      contact: geometry.project(x, y),
      width: width,
      // Slight lane-relative view angle plus continuous chassis movement.
      yaw: ((.5 - x) * .46 + safeLean * 2.8).clamp(-.36, .36),
      roll: safeLean * 1.35,
    );
    final shadow = <_CarPoint>[
      for (var i = 0; i < 16; i++)
        (
          x: .62 * math.cos(i * math.pi / 8) + .075,
          z: 1.38 * math.sin(i * math.pi / 8) - .07,
          h: 0.0,
        ),
    ];
    canvas.drawPath(
      camera.face(shadow, onGround: true),
      Paint()
        ..color = const Color(0x7309121B)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, width * .09),
    );

    void polygon(List<_CarPoint> points, Color color,
        {List<Color>? lighting, Color? edge}) {
      final face = camera.face(points);
      final paint = Paint()..color = color;
      if (lighting != null) {
        final bounds = face.getBounds();
        if (bounds.width > 0 && bounds.height > 0) {
          paint.shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: lighting,
          ).createShader(bounds);
        }
      }
      canvas.drawPath(face, paint);
      if (edge != null) {
        canvas.drawPath(
          face,
          Paint()
            ..color = edge
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = math.max(.28, width * .018),
        );
      }
    }

    Color shade(double amount) => Color.lerp(body, Colors.black, amount)!;
    Color light(double amount) => Color.lerp(body, Colors.white, amount)!;
    const seam = Color(0x660C1A28);
    final farSide = camera.yaw > 0 ? -1.0 : 1.0;
    for (final side in [farSide, -farSide]) {
      for (final z in [.74, -.79]) {
        List<_CarPoint> tire(double edgeX, double radius) => [
              for (var i = 0; i < 14; i++)
                (
                  x: edgeX,
                  z: z + radius * math.cos(i * 2 * math.pi / 14),
                  h: .19 + radius * math.sin(i * 2 * math.pi / 14),
                ),
            ];
        polygon(tire(side * .435, .189), const Color(0xFF0B151D));
        polygon(tire(side * .553, .189), const Color(0xFF172531),
            lighting: const [Color(0xFF364552), Color(0xFF080D14)]);
        polygon(tire(side * .557, .104), const Color(0xFF667782),
            lighting: const [Color(0xFFA8BBC7), Color(0xFF2C3946)]);
        polygon(tire(side * .559, .041), const Color(0xFFB8CCD7));
      }
    }

    final lower = _CarCamera.bodyRing(
      side: .52,
      corner: .41,
      nose: 1.13,
      tail: -1.17,
      height: .11,
    );
    final deck = _CarCamera.bodyRing(
      side: .49,
      corner: .36,
      nose: 1.13,
      tail: -1.17,
      height: .43,
    );
    // The chassis deck is made from the same bevelled solid as its side and
    // rear faces. Every visible detail uses the camera, not a screen sticker.
    for (final edge in [0, 1, 2, 3, 5, 6, 7]) {
      final next = (edge + 1) % deck.length;
      polygon([
        lower[edge],
        lower[next],
        deck[next],
        deck[edge]
      ], shade(edge <= 2 ? .39 : .26), edge: seam);
    }
    polygon(deck, body, lighting: [light(.23), body, shade(.09)], edge: seam);
    polygon([lower[4], lower[5], deck[5], deck[4]], shade(.28),
        lighting: [body, shade(.53)], edge: seam);

    _CarPoint p(double x, double z, double h) => (x: x, z: z, h: h);
    const glass = Color(0xFF213C52);
    final cabinBase = [
      p(-.39, .87, .437),
      p(.39, .87, .437),
      p(.39, -.47, .437),
      p(-.39, -.47, .437),
    ];
    final cabinTop = [
      p(-.285, .48, .82),
      p(.285, .48, .82),
      p(.31, .035, .82),
      p(-.31, .035, .82),
    ];
    for (final edge in [1, 3, 0, 2]) {
      final next = (edge + 1) % 4;
      polygon(
        [cabinBase[edge], cabinBase[next], cabinTop[next], cabinTop[edge]],
        glass,
        lighting: edge == 0
            ? const [Color(0xFFB7DCEB), Color(0xFF18354C)]
            : const [Color(0xFF5C8496), Color(0xFF152A3E)],
        edge: light(.16),
      );
    }
    polygon(cabinTop, body, lighting: [light(.42), shade(.04)], edge: seam);
    polygon(
      [
        p(-.22, .39, .823),
        p(.15, .39, .823),
        p(.11, .33, .823),
        p(-.19, .33, .823)
      ],
      const Color(0x68ECFAFF),
    );

    final rearPanel = [
      p(-.333, -1.174, .37),
      p(.333, -1.174, .37),
      p(.384, -1.174, .20),
      p(-.384, -1.174, .20),
    ];
    polygon(rearPanel, const Color(0xFF182933));
    for (final side in [-1, 1]) {
      final s = side.toDouble();
      polygon(
        [
          p(s * .105, -1.177, .356),
          p(s * .328, -1.177, .356),
          p(s * .351, -1.177, .262),
          p(s * .120, -1.177, .262),
        ],
        const Color(0xFFFF5354),
        lighting: const [Color(0xFFFFA18D), Color(0xFFC62643)],
      );
      polygon(
        [
          p(s * .12, 1.134, .37),
          p(s * .32, 1.134, .37),
          p(s * .35, 1.134, .29),
          p(s * .12, 1.134, .29),
        ],
        dark ? const Color(0xFFFFEDB1) : const Color(0xFFF9E6C6),
      );
    }
    polygon(
      [
        p(-.25, -1.178, .18),
        p(.25, -1.178, .18),
        p(.22, -1.178, .135),
        p(-.22, -1.178, .135)
      ],
      const Color(0xFF8194A0),
    );
    if (remote) {
      final roofBadge = camera.project(p(0, .22, .824));
      canvas.drawCircle(
          roofBadge, width * .064, Paint()..color = const Color(0xFFFFECCF));
    }
  }

  void _atmosphere(Canvas c, RoadSceneGeometry g, Rect bounds) {
    if (weather != RoadSceneWeather.snow && !wet) return;
    for (var i = 0; i < 65; i++) {
      final x = (i * 67.39 + travel * (wet ? .6 : .17)) % g.size.width;
      final y = (i * 43.71 + travel * (wet ? 2.2 : .55)) % g.size.height;
      if (wet) {
        c.drawLine(
          Offset(x, y),
          Offset(x - 2, y + 8 + i % 6),
          Paint()
            ..strokeWidth = .7
            ..color = const Color(0xFFD7E6EC).withValues(alpha: .32),
        );
      } else {
        c.drawCircle(
          Offset(x, y),
          .7 + i % 3 * .35,
          Paint()..color = Colors.white.withValues(alpha: .7),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant RoadScenePainter old) {
    if (playerX != old.playerX ||
        localIsHost != old.localIsHost ||
        opponentX != old.opponentX ||
        aimX != old.aimX ||
        weather != old.weather ||
        travel != old.travel ||
        steer != old.steer ||
        traffic.length != old.traffic.length) {
      return true;
    }
    for (var index = 0; index < traffic.length; index++) {
      final current = traffic[index];
      final previous = old.traffic[index];
      if (current.x != previous.x ||
          current.y != previous.y ||
          current.lane != previous.lane) {
        return true;
      }
    }
    return false;
  }
}

typedef _CarPoint = ({double x, double z, double h});

/// Pitched perspective camera for the local vehicle mesh, rooted at the
/// simulation's already projected ground contact. Units are body widths.
/// No transformations feed back into hit tests, control, or network state.
class _CarCamera {
  const _CarCamera({
    required this.contact,
    required this.width,
    required this.yaw,
    required this.roll,
  });

  final Offset contact;
  final double width, yaw, roll;

  Offset project(_CarPoint point, {bool onGround = false}) {
    final bank = onGround ? 0.0 : roll;
    final across = point.x * math.cos(bank) - point.h * math.sin(bank);
    final height = point.h * math.cos(bank) + point.x * math.sin(bank);
    final x = across * math.cos(yaw) + point.z * math.sin(yaw);
    final depth = point.z * math.cos(yaw) - across * math.sin(yaw);
    // Rotate the camera down 34 degrees. Positive depth recedes, making the
    // nose and far wheels smaller than the rear panel rather than shearing
    // an orthographic sprite. The ground (0,0,0) projects onto contact.
    const sinPitch = .5591929035;
    const cosPitch = .8290375726;
    const focal = 4.65;
    final scale = focal / (focal + depth * cosPitch - height * sinPitch);
    return contact +
        Offset(x, -depth * sinPitch - height * cosPitch) * width * scale;
  }

  Path face(List<_CarPoint> points, {bool onGround = false}) => Path()
    ..addPolygon(
      [for (final p in points) project(p, onGround: onGround)],
      true,
    );

  static List<_CarPoint> bodyRing({
    required double side,
    required double corner,
    required double nose,
    required double tail,
    required double height,
  }) =>
      [
        (x: -corner, z: nose, h: height),
        (x: corner, z: nose, h: height),
        (x: side, z: nose - .32, h: height),
        (x: side, z: tail + .21, h: height),
        (x: corner, z: tail, h: height),
        (x: -corner, z: tail, h: height),
        (x: -side, z: tail + .21, h: height),
        (x: -side, z: nose - .32, h: height),
      ];
}
