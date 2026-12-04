import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';
import 'package:gameslocal/games/football/penalty_scene_geometry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rendered scene clips 3D field lines and actors to its viewport',
      () async {
    const viewport = Size(160, 160);
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..translate(20, 20);
    scene.paint(canvas, viewport, const PenaltyMotionTimeline().frame(.38),
        aim: const Offset(.5, .3),
        keeperAim: const Offset(.12, .45),
        power: .76,
        curve: .25);
    final picture = recorder.endRecording();
    final raster = await picture.toImage(200, 200);
    final bytes = (await raster.toByteData(format: ImageByteFormat.rawRgba))!;
    for (var i = 0; i < 200; i++) {
      for (final x in [5, 19, 180, 185, 194]) {
        expect(bytes.getUint8((i * 200 + x) * 4 + 3), 0);
      }
    }
    expect(bytes.getUint8((80 * 200 + 80) * 4 + 3), 255);
    raster.dispose();
    picture.dispose();
  });

  for (final size in [
    const Size(320, 420),
    const Size(390, 620),
    const Size(360, 256),
    const Size(160, 160)
  ]) {
    test('3D goal, ball, net and field retain one calibrated camera at $size',
        () {
      final camera = PenaltyCamera3D(size);
      final bounds = PenaltySceneGeometry.goalFor(size);
      expect(camera.project(const PitchPoint(-3.66, 2.44, 0)).dx,
          closeTo(bounds.left, .0001));
      expect(camera.project(const PitchPoint(3.66, 0, 0)).dy,
          closeTo(bounds.bottom, .0001));
      expect(camera.project(const PitchPoint(-3.66, 2.44, 0)).dy,
          closeTo(bounds.top, .0001));
      expect(camera.project(const PitchPoint(3.66, 0, -2.1)).dx,
          lessThan(bounds.right));
      expect(camera.project(const PitchPoint(1, 0, -2.1)).dy,
          lessThan(bounds.bottom));
      expect(camera.pixelsPerMetre(11), greaterThan(camera.pixelsPerMetre(0)));
      expect(camera.project(PenaltyCamera3D.ballSpot).dy,
          closeTo(size.height * .805, .0001));
    });
    test(
        'ball holds through contact, moves toward the goal, and meets aim at $size',
        () {
      const aim = Offset(.15, .24);
      const timeline = PenaltyMotionTimeline();
      final camera = PenaltyCamera3D(size);
      for (final time in [0.0, .26, .34, .38]) {
        final ball =
            camera.ball(timeline.frame(time).ballFlight, aim, .77, -.6);
        expect(ball, PenaltyCamera3D.ballSpot);
      }
      final mid = camera.ball(timeline.frame(.7).ballFlight, aim, .77, -.6);
      expect(mid.z, inExclusiveRange(0, 11));
      expect(mid.y, greaterThan(0.11));
      final finish = camera.project(camera.ball(1, aim, .77, -.6));
      expect(finish.dx,
          closeTo(camera.goal.left + aim.dx * camera.goal.width, .0001));
      expect(finish.dy,
          closeTo(camera.goal.top + aim.dy * camera.goal.height, .0001));
    });
  }
}
