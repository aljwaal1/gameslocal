import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/hand51/hand51_card_layout.dart';
import 'package:gameslocal/games/hand51/hand51_game.dart';
import 'package:gameslocal/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(
        {'sound_enabled': false, 'vibration_enabled': false});
    await AppSettingsController.instance.load();
  });

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320)
  ]) {
    testWidgets('Hand 51 draw, hand and discard remain reachable at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final game = HomeScreen().games[6];
      expect(game.id, 'hand51');
      await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
        data: MediaQueryData(
            size: size, textScaler: const TextScaler.linear(1.3)),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Builder(builder: (context) => game.builder(context, null)),
        ),
      )));
      await tester.pumpAndSettle();
      expect(find.byType(Hand51GameScreen), findsOneWidget);
      final hand = find.byType(Hand51HandView);
      final viewport = find.byKey(const ValueKey('hand51-viewport'));
      expect(tester.getRect(viewport).bottom, lessThanOrEqualTo(size.height));
      final draw = find.bySemanticsLabel('اسحب من الرزمة');
      expect(draw.hitTestable(), findsOneWidget);
      await tester.tap(draw);
      await tester.pumpAndSettle();
      expect(tester.widget<Hand51HandView>(hand).cardCount, 14);
      expect(draw.hitTestable(), findsOneWidget);
      expect(tester.widget<Hand51HandView>(hand).enabled, isTrue);
      await tester.tapAt(tester.getTopLeft(viewport) + const Offset(25, 30));
      await tester.pumpAndSettle();
      expect(tester.widget<Hand51HandView>(hand).selectedIndices, {0});
      final discard = find.textContaining(RegExp(r'^ارمِ '));
      expect(discard.hitTestable(), findsOneWidget);
      await tester.tap(discard);
      await tester.pumpAndSettle();
      expect(tester.widget<Hand51HandView>(hand).cardCount, 13);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
