import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/domino/domino_four_player_game.dart';
import 'package:gameslocal/main.dart';

void main() {
  setUp(() {
    AppSettingsController.instance.soundEnabled = false;
    AppSettingsController.instance.vibrationEnabled = false;
  });
  final games = HomeScreen().games;
  test('the third and fourth Home entries are Checkers and Domino', () {
    expect(games[2].id, 'checkers');
    expect(games[3].id, 'domino');
  });

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320)
  ]) {
    for (final (name, index) in [
      ('checkers', 2),
      ('domino', 3),
      ('four-player domino', 4)
    ]) {
      testWidgets('$name stays in bounds at $size in Arabic with larger text',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(
                builder: (context) => index == 4
                    ? const DominoFourPlayerScreen()
                    : games[index].builder(context, null)),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
