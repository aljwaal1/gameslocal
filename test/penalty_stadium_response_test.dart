import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const timeline = PenaltyMotionTimeline();

  test('powerful low shots stay low instead of floating through mid-flight',
      () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final camera = PenaltyCamera3D(const Size(390, 640));
    PitchPoint halfway(Offset aim, double power) => scene.shotBall(
          camera,
          timeline.frame(.62),
          aim: aim,
          keeperAim: const Offset(.2, .3),
          power: power,
          curve: .3,
          outcome: PenaltyBallOutcome.goal,
        );

    final drive = halfway(const Offset(.7, .94), .92);
    final chip = halfway(const Offset(.7, .94), .35);
    final lifted = halfway(const Offset(.7, .12), .92);
    expect(drive.y, lessThan(.45));
    expect(chip.y, greaterThan(drive.y + .12));
    expect(lifted.y, greaterThan(drive.y + .9));
    expect(drive.z, inExclusiveRange(4.0, 6.0));
  });

  test('the actual goal net reacts to a goal only after impact', () async {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    const size = Size(390, 520);
    const aim = Offset(.78, .3);
    const keeperAim = Offset(.12, .8);
    final goal = PenaltyCamera3D(size).goal;
    Future<ByteData> raster(double time, PenaltyBallOutcome outcome) async {
      final recorder = PictureRecorder();
      scene.paint(Canvas(recorder), size, timeline.frame(time),
          aim: aim,
          keeperAim: keeperAim,
          power: .8,
          curve: .1,
          outcome: outcome);
      final picture = recorder.endRecording();
      final image =
          await picture.toImage(size.width.toInt(), size.height.toInt());
      final bytes = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      image.dispose();
      picture.dispose();
      return bytes;
    }

    // The far-right, upper net is outside the ball, keeper and kicker in
    // these frames. Count changed pixels in the actual rendered mesh.
    int delta(ByteData a, ByteData b) {
      var changed = 0;
      for (var y = (goal.top + goal.height * .47).round();
          y < (goal.top + goal.height * .81).round();
          y++) {
        for (var x = (goal.left + goal.width * .80).round();
            x < (goal.left + goal.width * .91).round();
            x++) {
          final address = (y * size.width.toInt() + x) * 4;
          if ((a.getUint8(address + 1) - b.getUint8(address + 1)).abs() > 5) {
            changed++;
          }
        }
      }
      return changed;
    }

    final idle = await raster(0, PenaltyBallOutcome.goal);
    expect(delta(idle, await raster(.42, PenaltyBallOutcome.goal)), 0);
    expect(delta(idle, await raster(.9, PenaltyBallOutcome.post)), 0);
    expect(delta(idle, await raster(.9, PenaltyBallOutcome.goal)),
        greaterThan(12));
  });
}
