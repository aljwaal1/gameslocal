import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';

void main() {
  const timeline = PenaltyMotionTimeline();

  test('center saves read as a low scoop or high two-handed catch', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final frame = timeline.frame(PenaltyMotionTimeline.ballArrival);
    final low = scene.landmarks(frame, const Offset(.5, .92));
    final high = scene.landmarks(frame, const Offset(.5, .10));
    for (final (left, right) in [
      (low.keeperLeftGlove, low.keeperRightGlove),
      (high.keeperLeftGlove, high.keeperRightGlove),
    ]) {
      expect((left.x - right.x).abs(), lessThan(.38));
      expect(left.y, closeTo(right.y, .02));
    }
    expect(low.keeperLeftGlove.y, lessThan(.62));
    expect(high.keeperLeftGlove.y, greaterThan(1.43));
    expect(high.keeperHip.y, greaterThan(low.keeperHip.y + .28));
  });

  test('keeper has a planted push boot before launching a side dive', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    for (final x in [.12, .88]) {
      final aim = Offset(x, .18);
      PitchPoint ankle(double t) {
        final pose = scene.landmarks(timeline.frame(t), aim);
        return x < .5 ? pose.keeperLeftAnkle : pose.keeperRightAnkle;
      }

      final initial = ankle(0);
      expect(initial.y, closeTo(.085, .002));
      expect((ankle(.34) - initial).length, lessThan(.004));
      expect((ankle(.38) - initial).length, lessThan(.004));
      expect((ankle(.59) - initial).length, greaterThan(.35));
    }
  });

  test('gloves behave continuously near center and saves meet a glove', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final near = timeline.frame(.62);
    final left = scene.landmarks(near, const Offset(.4999, .18));
    final right = scene.landmarks(near, const Offset(.5001, .18));
    expect(
        (left.keeperLeftGlove - right.keeperLeftGlove).length, lessThan(.006));
    expect((left.keeperRightGlove - right.keeperRightGlove).length,
        lessThan(.006));

    final arrival = timeline.frame(PenaltyMotionTimeline.ballArrival);
    final camera = PenaltyCamera3D(const Size(320, 640));
    for (final aim in [
      const Offset(.08, .18),
      const Offset(.5, .15),
      const Offset(.5, .92),
      const Offset(.92, .63),
    ]) {
      final keeper = scene.landmarks(arrival, aim);
      final ball = scene.shotBall(camera, arrival,
          aim: aim,
          keeperAim: aim,
          power: .78,
          curve: .12,
          outcome: PenaltyBallOutcome.save);
      expect(
        [
          (ball - keeper.keeperLeftGlove).length,
          (ball - keeper.keeperRightGlove).length,
        ],
        anyElement(lessThan(.135)),
      );
    }
  });
}
