import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/game_room.dart';
import 'package:gameslocal/games/line_games/line_games.dart';
import 'package:gameslocal/games/retro_road/retro_road_game.dart';
import 'package:gameslocal/main.dart';

void main() {
  final games = HomeScreen().games;
  const finalGames = [
    ('retro_road', 9, 'لعب فردي'),
    ('name_animal_object', 10, null),
    ('sheikh_beard', 11, 'ضد الروبوت'),
    ('dots_boxes', 12, 'ضد الروبوت'),
  ];

  setUp(() {
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    final vibration = settings.vibrationEnabled;
    settings.soundEnabled = false;
    settings.vibrationEnabled = false;
    addTearDown(() {
      settings.soundEnabled = sound;
      settings.vibrationEnabled = vibration;
    });
  });

  test('the original 13 production games remain in their numbered order', () {
    expect(games.map((game) => game.id), [
      'football_penalties',
      'xo',
      'checkers',
      'domino',
      'chess',
      'cards',
      'hand51',
      'air_hockey',
      'fuel_plane',
      'retro_road',
      'name_animal_object',
      'sheikh_beard',
      'dots_boxes',
    ]);
  });

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320),
  ]) {
    for (final (id, index, mode) in finalGames) {
      testWidgets('$id production lobby and help work at $size',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final game = games[index];
        await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.3)),
            child:
                Directionality(textDirection: TextDirection.rtl, child: child!),
          ),
          home: GameRoomScreen(game: game),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final offline = find.widgetWithText(FilledButton, 'ابدأ اللعب الفردي');
        final robot = find.widgetWithText(FilledButton, 'ابدأ الآن • سهل');
        if (mode != null) {
          expect(find.text(mode), findsOneWidget);
        } else {
          expect(offline, findsNothing);
          expect(robot, findsNothing);
        }
        if (mode == 'ضد الروبوت') {
          expect(find.text('ضد الروبوت / على الجهاز'), findsNothing);
        }

        await tester.tap(find.byTooltip('طريقة اللعب'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final close = find.text('فهمت، ارجع للغرفة');
        await tester.ensureVisible(close);
        await tester.pumpAndSettle();
        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(close, findsNothing);

        if (mode != null) {
          final start = mode == 'لعب فردي' ? offline : robot;
          await tester.ensureVisible(start);
          await tester.pumpAndSettle();
          expect(start.hitTestable(), findsOneWidget);
          await tester.tap(start);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          final screen = mode == 'لعب فردي'
              ? find.byType(RetroRoadGameScreen)
              : find.byType(LineGameScreen);
          expect(screen, findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
