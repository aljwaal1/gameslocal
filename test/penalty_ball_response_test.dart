import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';

void main() {
  test('the painted ball resolves at the net, glove, post, or outside', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final camera = PenaltyCamera3D(const Size(390, 610));
    const timeline = PenaltyMotionTimeline();
    const aim = Offset(.06, .38);
    PitchPoint ball(double time, PenaltyBallOutcome outcome) =>
        scene.shotBall(camera, timeline.frame(time),
            aim: aim,
            keeperAim: const Offset(.15, .29),
            power: .78,
            curve: -.4,
            outcome: outcome);

    for (final outcome in PenaltyBallOutcome.values) {
      expect(ball(.38, outcome), same(PenaltyCamera3D.ballSpot));
      final justBefore = ball(.85999, outcome);
      final hit = ball(.86, outcome);
      final after = ball(.86001, outcome);
      expect((justBefore - hit).length, lessThan(.005));
      expect((after - hit).length, lessThan(.005));
      expect(ball(1, outcome).y, greaterThanOrEqualTo(.11));
    }
    expect(ball(.86, PenaltyBallOutcome.goal).z, closeTo(0, .001));
    expect(ball(1, PenaltyBallOutcome.goal).z, lessThan(-.7));
    expect(ball(.86, PenaltyBallOutcome.save).z, greaterThan(.35));
    expect(ball(1, PenaltyBallOutcome.save).z,
        greaterThan(ball(.86, PenaltyBallOutcome.save).z));
    expect(ball(.86, PenaltyBallOutcome.post).x.abs(), closeTo(3.66, .001));
    expect(ball(1, PenaltyBallOutcome.post).z,
        greaterThan(ball(.86, PenaltyBallOutcome.post).z));
    expect(ball(.86, PenaltyBallOutcome.miss).x.abs(), greaterThan(3.66 + .11));
    final early = ball(.38, PenaltyBallOutcome.goal).z -
        ball(.48, PenaltyBallOutcome.goal).z;
    final late = ball(.76, PenaltyBallOutcome.goal).z -
        ball(.86, PenaltyBallOutcome.goal).z;
    expect(early, greaterThan(late));
    final crossbar = scene.shotBall(camera, timeline.frame(.86),
        aim: const Offset(.5, .04),
        keeperAim: const Offset(.5, .33),
        power: .7,
        curve: 0,
        outcome: PenaltyBallOutcome.post);
    expect(crossbar.y, closeTo(2.44, .001));
  });
}
