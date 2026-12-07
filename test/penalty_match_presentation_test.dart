import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_match_presentation.dart';
import 'package:gameslocal/games/football/penalty_motion_timeline.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';

void main() {
  test('intended low aim guide traces the same flight as a clean goal', () {
    final scene = PenaltyScene3D();
    addTearDown(scene.dispose);
    final camera = PenaltyCamera3D(const Size(320, 430));
    const timeline = PenaltyMotionTimeline();
    const aim = Offset(.69, .9);
    const power = .84, curve = .22;
    for (final t in [.0, .20, .50, .82, 1.0]) {
      final time = PenaltyMotionTimeline.ballLaunch +
          (PenaltyMotionTimeline.ballArrival -
                  PenaltyMotionTimeline.ballLaunch) *
              t;
      final s = t * (1 + (.08 + power * .18) * (1 - t));
      final actual = scene.shotBall(camera, timeline.frame(time),
          aim: aim,
          keeperAim: const Offset(.2, .3),
          power: power,
          curve: curve,
          outcome: PenaltyBallOutcome.goal);
      final guide = camera.aimPath(s, aim, power, curve);
      expect((guide - actual).length, lessThan(.001));
      expect(guide.y, lessThan(.36));
    }
  });

  testWidgets('latest five attempts stay readable in a tiny score column',
      (tester) async {
    final semantics = tester.ensureSemantics();

    final results = List<PenaltyBallOutcome>.filled(19, PenaltyBallOutcome.miss,
        growable: true)
      ..add(PenaltyBallOutcome.post);
    await tester.pumpWidget(MaterialApp(
      home: Center(
          child: SizedBox(width: 50, child: PenaltyKickHistory(results))),
    ));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.cancel_rounded), findsNWidgets(5));
    expect(find.bySemanticsLabel(RegExp('ركلة 20: القائم')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('ركلة 15:')), findsNothing);
    semantics.dispose();
  });
}
