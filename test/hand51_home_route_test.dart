import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/game_room.dart';
import 'package:gameslocal/games/hand51/hand51_game.dart';
import 'package:gameslocal/lan/screens/lan_home_screen.dart';
import 'package:gameslocal/main.dart';

void main() {
  testWidgets('the Hand 51 home card opens Wi-Fi room and keeps bot play', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = AppSettingsController.instance;
    final originalSound = settings.soundEnabled;
    settings.soundEnabled = false;
    addTearDown(() => settings.soundEnabled = originalSound);

    await tester.pumpWidget(const GamesLocalApp());
    final card = find.text('Hand 51', findRichText: true);
    await tester.scrollUntilVisible(card, 280);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(find.byType(GameRoomScreen), findsOneWidget);
    expect(find.byType(Hand51GameScreen), findsNothing);
    final roomScroll = find.byType(Scrollable).first;
    final createRoom = find.text('إنشاء غرفة على نفس الشبكة');
    await tester.scrollUntilVisible(createRoom, 180, scrollable: roomScroll);
    expect(createRoom, findsOneWidget);

    final bot = find.textContaining('ابدأ الآن •');
    await tester.scrollUntilVisible(bot, -180, scrollable: roomScroll);
    await tester.pumpAndSettle();
    await tester.tap(bot);
    await tester.pumpAndSettle();
    expect(find.byType(Hand51GameScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the LAN game picker lists Hand 51 and opens its Wi-Fi room', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = AppSettingsController.instance;
    final originalSound = settings.soundEnabled;
    settings.soundEnabled = false;
    addTearDown(() => settings.soundEnabled = originalSound);

    await tester.pumpWidget(const MaterialApp(home: LanHomeScreen()));
    final card = find.text('Hand 51', findRichText: true);
    await tester.scrollUntilVisible(card, 250);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();

    final room = tester.widget<GameRoomScreen>(find.byType(GameRoomScreen));
    expect(room.game.id, 'hand51');
    expect(room.game.capabilities.lan, isTrue);
    expect(room.game.capabilities.browser, isTrue);
    expect(room.game.capabilities.internet, isFalse);
    expect(tester.takeException(), isNull);
  });
}
