import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';

void main() {
  const timeline = PenaltyMotionTimeline();
  const aim = Offset(.8, .45);

  test('a planted boot holds its orientation as the back rotates', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final before = scene.landmarks(timeline.frame(.27), aim);
    final after = scene.landmarks(timeline.frame(.53), aim);
    expect((before.plantToe - after.plantToe).length, lessThan(.004));
    expect((before.strikerRoot - after.strikerRoot).length, greaterThan(.13));
  });

  test('leg bones do not stretch or collapse during run-up and kick', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    for (var i = 0; i <= 100; i++) {
      final t = i / 100;
      final f = scene.landmarks(timeline.frame(t), aim);
      for (final (hip, knee, foot) in [
        (f.plantHip, f.plantKnee, f.plantAnkle),
        (f.strikeHip, f.strikeKnee, f.strikeAnkle),
      ]) {
        expect((knee - hip).length, closeTo(.46, .012), reason: 'thigh at $t');
        expect((foot - knee).length, closeTo(.435, .012), reason: 'shin at $t');
        expect((hip - foot).length, greaterThan(.34), reason: 'fold at $t');
      }
    }
  });
  test('follow-through boot remains legible beside the player on phones', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    for (final size in [const Size(320, 440), const Size(390, 620)]) {
      final camera = PenaltyCamera3D(size);
      final frame = scene.landmarks(timeline.frame(.50), aim);
      final boot = camera.project(frame.strikeToe);
      final hips = camera.project(frame.strikeHip);
      // When this projection is too narrow, the right leg disappears
      // behind the shorts while the player seems to run on one leg.
      expect(boot.dx - hips.dx,
          greaterThan(camera.pixelsPerMetre(frame.strikeHip.z) * .36));
    }
  });
}
