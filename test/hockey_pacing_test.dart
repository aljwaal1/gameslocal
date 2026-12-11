import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/air_hockey/air_hockey_game.dart';

void main() {
  testWidgets('local pace changes flight distance without resetting score',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: AirHockeyGameScreen()));
    final dynamic state = tester.state(find.byType(AirHockeyGameScreen));
    state.botMode = false;
    state.bottomScore = 2;
    Future<double> distance(String label) async {
      await tester.tap(find.byTooltip('سرعة المباراة'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      state.puck = const Offset(.5, .5);
      state.velocity = const Offset(.4, 0);
      // Multiples of 25 ms contain whole 120 Hz physics steps regardless of
      // the fractional frame carried through the speed menu animation.
      await tester.pump(const Duration(milliseconds: 50));
      return ((state.puck as Offset).dx - .5);
    }

    final slow = await distance('هادئة · ٨٠٪');
    final fast = await distance('سريعة · ١٢٠٪');
    expect(slow, greaterThan(0));
    expect(fast, closeTo(slow * 1.5, .0002));
    expect(state.bottomScore, 2);
    expect(state.topScore, 0);

    state.puck = const Offset(.5, .5);
    state.velocity = const Offset(40, 0);
    await tester.pump(const Duration(milliseconds: 25));
    final actualPixels =
        ((state.puck as Offset).dx - .5) * (state.fieldSize as Size).width;
    expect(actualPixels, greaterThan(20));
    expect(actualPixels, lessThanOrEqualTo(900 * .025 + .00001));
  });
}
