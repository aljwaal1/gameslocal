import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/game_room.dart';
import 'package:gameslocal/main.dart';

void main() {
  for (final id in ['fuel_plane', 'retro_road']) {
    testWidgets('$id labels its offline route as solo, not a robot match',
        (tester) async {
      final game = HomeScreen().games.singleWhere((game) => game.id == id);
      await tester.pumpWidget(MaterialApp(home: GameRoomScreen(game: game)));

      expect(find.text('لعب فردي'), findsOneWidget);
      expect(find.text('ضد الروبوت / على الجهاز'), findsNothing);
      expect(find.text('ابدأ اللعب الفردي'), findsOneWidget);
      expect(game.capabilities.sameDevice, isFalse);
      expect(game.capabilities.hasOfflineMode, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
