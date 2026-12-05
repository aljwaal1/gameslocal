import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/game_room.dart';
import 'package:gameslocal/main.dart';

void main() {
  for (final game in HomeScreen().games) {
    testWidgets('${game.id} opens its lobby at 320px and 130% text',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.3)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
        home: GameRoomScreen(game: game),
      ));
      await tester.pump();

      expect(find.text(game.name), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
