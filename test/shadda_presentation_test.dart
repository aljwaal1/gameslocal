import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/cards/cards_game.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(
        {'sound_enabled': false, 'vibration_enabled': false});
    await AppSettingsController.instance.load();
  });

  testWidgets('the landscape game keeps the complete hand on screen',
      (tester) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(640, 320),
          textScaler: TextScaler.linear(1.3),
        ),
        child: const Directionality(
          textDirection: TextDirection.rtl,
          child: CardsGameScreen(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final hand = find.byType(PlayingCardHand);
    expect(tester.getBottomLeft(hand).dy, lessThanOrEqualTo(320));
    final table = find.byKey(const ValueKey('shadda-table'));
    final tableRect = tester.getRect(table);
    final tableFaces = find.descendant(
      of: table,
      matching: find.byWidgetPredicate((widget) =>
          widget is Text && widget.key == const ValueKey('table-card-rank')),
    );
    expect(tableFaces, findsNWidgets(4));
    for (final element in tableFaces.evaluate()) {
      final face = find.byWidget(element.widget);
      final paintedCard =
          find.ancestor(of: face, matching: find.byType(DecoratedBox)).first;
      final bounds = tester.getRect(paintedCard);
      expect(tableRect.intersect(bounds), bounds);
      expect(
          tester.widget<Text>(face).style!.fontSize, greaterThanOrEqualTo(24));
    }
    for (var index = 0; index < 4; ++index) {
      final card = find.byKey(ValueKey('playing-hand-$index'));
      expect(tester.getRect(card).intersect(tester.getRect(hand)),
          tester.getRect(card));
    }
    final firstCard = find.byKey(const ValueKey('playing-hand-0'));
    await tester.tap(firstCard);
    await tester.pump();
    expect(tester.widget<PlayingCardHand>(hand).cards, hasLength(3));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('hand announces one named action per card and its capture cue',
      (tester) async {
    final semantics = tester.ensureSemantics();
    int? played;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlayingCardHand(
          cards: const [
            PlayingCardModel(rank: '10', suit: '♥'),
            PlayingCardModel(rank: 'A', suit: '♠'),
          ],
          onSelected: (index) => played = index,
          highlightFor: (card) => card.rank == '10',
        ),
      ),
    ));
    final action = find.bySemanticsLabel('العب 10 قلوب، يمكن الأخذ');
    expect(action, findsOneWidget);
    final node = tester.getSemantics(action);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    node.owner!.performAction(node.id, SemanticsAction.tap);
    expect(played, 0);
    expect(find.bySemanticsLabel('العب A بستوني'), findsOneWidget);
    semantics.dispose();
  });
}
