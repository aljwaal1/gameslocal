import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';

void main() {
  const timeline = PenaltyMotionTimeline();
  const topRight = Offset(.88, .18);

  test(
      'support boot is pinned while torso transfers weight and follows through',
      () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final support = scene.landmarks(timeline.frame(.29), topRight).plantAnkle;
    for (final t in [.32, .34, .38, .44, .54, .62]) {
      final current = scene.landmarks(timeline.frame(t), topRight);
      expect((current.plantAnkle - support).length, lessThan(.006));
      expect(current.plantAnkle.y, closeTo(.085, .001));
    }
    final after = scene.landmarks(timeline.frame(.54), topRight);
    final before = scene.landmarks(timeline.frame(.29), topRight);
    expect((after.strikerRoot - before.strikerRoot).length, greaterThan(.13));
  });

  test('boot swings into the stationary ball and returns toward the grass', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final ball = PenaltyCamera3D.ballSpot;
    PitchPoint boot(double t) =>
        scene.landmarks(timeline.frame(t), topRight).strikeToe;
    expect((boot(.30) - ball).length, greaterThan(.48));
    expect((boot(.34) - ball).length, closeTo(.109, .025));
    expect(boot(.50).y, greaterThan(.49));
    expect(boot(.73).y, lessThan(.23));
  });

  test('high directional dive preloads, reaches, then lands on its side', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    PenaltyMotionLandmarks at(double t, [Offset aim = topRight]) =>
        scene.landmarks(timeline.frame(t), aim);
    final ready = at(0);
    final load = at(.34);
    final reach = at(.66);
    final land = at(.96);
    expect(load.keeperHip.y, lessThan(ready.keeperHip.y - .10));
    expect(reach.keeperHip.x, greaterThan(1.0));
    expect(reach.keeperHip.y, greaterThan(land.keeperHip.y + .40));
    expect(land.keeperHip.y, inExclusiveRange(.16, .48));
    expect(
        reach.keeperLeftGlove.x, greaterThan(reach.keeperRightGlove.x + .26));
    final mirrored = at(.66, const Offset(.12, .18));
    expect(mirrored.keeperHip.x, closeTo(-reach.keeperHip.x, .04));
    expect(mirrored.keeperHip.y, closeTo(reach.keeperHip.y, .04));
  });
}
