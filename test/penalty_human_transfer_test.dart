import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';

void main() {
  const timeline = PenaltyMotionTimeline();
  late PenaltyScene3D scene;
  setUp(() => scene = PenaltyScene3D());
  tearDown(() => scene.dispose());
  PenaltyMotionLandmarks at(double t) =>
      scene.landmarks(timeline.frame(t), const Offset(.82, .3));

  test('the striking foot lands before the support foot takes a recovery step',
      () {
    final shot = at(.30);
    final firstLanding = at(.74);
    final recovery = at(.84);
    final ready = at(1);
    expect((shot.plantAnkle - firstLanding.plantAnkle).length, lessThan(.006));
    expect(firstLanding.strikeAnkle.y, closeTo(.085, .004));
    expect((recovery.strikeAnkle - firstLanding.strikeAnkle).length,
        lessThan(.006));
    expect(recovery.plantAnkle.y, greaterThan(.125));
    expect(ready.plantAnkle.y, closeTo(.085, .004));
    expect(ready.plantAnkle.z, lessThan(shot.plantAnkle.z - .13));
    expect(ready.strikerRoot.z, lessThan(shot.strikerRoot.z - .36));
  });

  test('a continuous forward foot swing does not snap at ball contact', () {
    const t = PenaltyMotionTimeline.contactStart;
    const h = .0002;
    final incoming = (at(t).strikeAnkle - at(t - h).strikeAnkle) * (1 / h);
    final outgoing = (at(t + h).strikeAnkle - at(t).strikeAnkle) * (1 / h);
    expect(incoming.z, lessThan(-6));
    expect(outgoing.z, lessThan(-6));
    expect((incoming - outgoing).length, lessThan(1.5));
  });
  test('hips unwind ahead of the shoulders through the strike', () {
    final load = at(.28);
    final impact = at(PenaltyMotionTimeline.contactStart);
    final finish = at(.52);
    expect(load.strikerShoulderYaw, greaterThan(.30));
    expect(load.strikerPelvisYaw - impact.strikerPelvisYaw, greaterThan(.13));
    expect(
        impact.strikerShoulderYaw - impact.strikerPelvisYaw, greaterThan(.20));
    expect(finish.strikerShoulderYaw, lessThan(-.08));
  });
}
