import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/game_room.dart';
import 'package:gameslocal/main.dart';

void main() {
  setUp(() {
    AppSettingsController.instance.soundEnabled = false;
    AppSettingsController.instance.vibrationEnabled = false;
  });
  final games = HomeScreen().games;
  const selected = [
    ('hand51', 6),
    ('air_hockey', 7),
    ('fuel_plane', 8),
  ];
  test('Home entries seven to nine keep the existing order', () {
    for (final (id, index) in selected) {
      expect(games[index].id, id);
    }
  });

  for (final (name, index) in selected) {
    testWidgets('$name help fits landscape and can be dismissed',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 320);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.3)),
          child:
              Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
        home: GameRoomScreen(game: games[index]),
      ));
      await tester.tap(find.byTooltip('طريقة اللعب'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final close = find.text('فهمت، ارجع للغرفة');
      await tester.ensureVisible(close);
      await tester.pumpAndSettle();
      expect(close.hitTestable(), findsOneWidget);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(close, findsNothing);
    });
  }

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320)
  ]) {
    for (final (name, index) in selected) {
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
                builder: (context) => games[index].builder(context, null)),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        if (name == 'fuel_plane') {
          final start = find.text('ابدأ');
          expect(start.hitTestable(), findsOneWidget);
          await tester.tap(start);
          await tester.pump(const Duration(milliseconds: 60));
          expect(find.byKey(const ValueKey('plane-scene')).hitTestable(),
              findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
