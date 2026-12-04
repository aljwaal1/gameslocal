import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/football/penalty_scene_geometry.dart';
import 'package:gameslocal/games/football/world_class_penalty_game_v2.dart';

void main() {
  testWidgets(
      'a normal ball-to-goal swipe tracks the goal without maxing power',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = AppSettingsController.instance;
    settings.soundEnabled = false;
    settings.vibrationEnabled = false;
    await tester
        .pumpWidget(const MaterialApp(home: ProPenaltyShootoutGameScreen()));
    await tester.pump();
    final finder = find.byType(GameWidget<CinematicPenaltyGame>);
    final game = tester.widget<GameWidget<CinematicPenaltyGame>>(finder).game!;
    for (var i = 0; i < 100 && !game.isAttached; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(game.isAttached, isTrue);
    final arena = tester.getRect(finder);
    final gesture = await tester.startGesture(
        arena.topLeft + Offset(arena.width * .5, arena.height * .805));
    await gesture.moveBy(const Offset(0, -25));
    final goal = PenaltySceneGeometry.goalFor(arena.size);
    await gesture.moveTo(arena.topLeft +
        Offset(goal.left + goal.width * .27, goal.top + goal.height * .26));
    await tester.pump();
    expect(game.power, allOf(greaterThan(.68), lessThan(.92)));
    expect(game.aim.dx, closeTo(.27, .004));
    expect(game.aim.dy, closeTo(.26, .004));
    expect(find.text('قوة متوازنة'), findsOneWidget);
    final previewPower = game.power;
    await gesture.up();
    await tester.pump();
    expect(game.phase, PenaltyPhase.flying);
    expect(game.power, previewPower);
    expect(game.playerShots, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
