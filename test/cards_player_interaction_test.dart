import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/cards/cards_game.dart';
import 'package:gameslocal/games/hand51/hand51_card_face.dart';
import 'package:gameslocal/games/hand51/hand51_card_layout.dart';
import 'package:gameslocal/games/hand51/hand51_game.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(
        {'sound_enabled': false, 'vibration_enabled': false});
    await AppSettingsController.instance.load();
  });

  void useNarrowPhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget screen(Widget game, double scale) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(320, 640),
            textScaler: TextScaler.linear(scale),
          ),
          child: Directionality(textDirection: TextDirection.rtl, child: game),
        ),
      );

  for (final scale in [1.0, 1.3]) {
    testWidgets(
        'a fresh Shadda game lets the player use all four positions at '
        '320 and text scale $scale', (tester) async {
      useNarrowPhone(tester);
      for (var index = 0; index < 4; index++) {
        await tester
            .pumpWidget(screen(CardsGameScreen(key: ValueKey(index)), scale));
        await tester.pumpAndSettle();
        final hand = find.byType(PlayingCardHand);
        final cards = tester.widget<PlayingCardHand>(hand).cards;
        expect(cards, hasLength(4));
        final chosen = cards[index];

        Finder cardAt(int i) => find.descendant(
              of: hand,
              matching: find.byKey(ValueKey('playing-hand-$i')),
            );
        expect(
          [for (var i = 0; i < 4; ++i) tester.getTopLeft(cardAt(i)).dy].toSet(),
          hasLength(1),
        );
        final target = cardAt(index);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();

        final rank = tester.widget<Text>(find.descendant(
          of: target,
          matching: find.byKey(const ValueKey('card-main-rank')),
        ));
        final suit = tester.getSize(find.descendant(
          of: target,
          matching: find.byKey(const ValueKey('card-main-suit')),
        ));
        expect(rank.style!.fontSize, greaterThanOrEqualTo(30));
        expect(suit.shortestSide, greaterThanOrEqualTo(32 * scale));

        await tester.tap(target);
        await tester.pump();
        final playedHand = tester.widget<PlayingCardHand>(hand).cards;
        expect(playedHand, hasLength(3));
        expect(playedHand, isNot(contains(chosen)));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('both card games draw suit symbols independent of device fonts',
      (tester) async {
    useNarrowPhone(tester);
    await tester.pumpWidget(screen(
      const Scaffold(
        body: Row(
          children: [
            PlayingCardView(card: PlayingCardModel(rank: '10', suit: '♥')),
            Hand51CardFace(rank: 'A', suit: '♠'),
          ],
        ),
      ),
      1.3,
    ));
    for (final key in ['card-main-suit', 'hand51-main-suit']) {
      final suit = find.byKey(ValueKey(key));
      expect(
        find.descendant(of: suit, matching: find.byType(CustomPaint)),
        findsOneWidget,
      );
    }
    expect(find.text('♥'), findsNothing);
    expect(find.text('♠'), findsNothing);
  });

  testWidgets('overlapped Hand 51 indices fit in their actually exposed strip',
      (tester) async {
    useNarrowPhone(tester);
    final faces = ['10', 'J', 'Q', 'K', 'A', '10'];
    await tester.pumpWidget(screen(
      Scaffold(
        body: Hand51HandView(
          cardCount: faces.length,
          selectedIndices: const {0, 1},
          onSelected: (_) {},
          cardBuilder: (context, index) => Hand51CardFace(
            key: ValueKey('overlap-card-$index'),
            rank: faces[index],
            suit: index.isEven ? '♥' : '♠',
            joker: index == 1,
            picked: index < 2,
          ),
        ),
      ),
      1.3,
    ));
    await tester.pumpAndSettle();
    for (var i = 0; i + 1 < faces.length; i++) {
      final face = find.byKey(ValueKey('overlap-card-$i'));
      final nextFace = find.byKey(ValueKey('overlap-card-${i + 1}'));
      final topRank =
          find.descendant(of: face, matching: find.text(faces[i])).first;
      final rankBounds = tester.getRect(topRank);
      expect(
        rankBounds.right,
        lessThanOrEqualTo(tester.getTopLeft(nextFace).dx),
        reason: 'Rank ${faces[i]} must never be under the next opaque card.',
      );
      expect(tester.widget<Text>(topRank).style!.fontSize,
          greaterThanOrEqualTo(19));
    }
  });

  testWidgets('Hand 51 exposes the card action, then tracks real scrolled taps',
      (tester) async {
    useNarrowPhone(tester);
    final game = find.byType(Hand51GameScreen);
    await tester.pumpWidget(screen(const Hand51GameScreen(), 1.3));
    await tester.pumpAndSettle();
    final dynamic state = tester.state(game);
    for (var i = 0; i < 6; i++) {
      state.me.add(state.deck.removeLast());
    }
    state.drawDeck();
    await tester.pumpAndSettle();

    final hand = find.byType(Hand51HandView);
    expect(tester.widget<Hand51HandView>(hand).cardCount, 20);
    Set<int> selectedPositions() =>
        tester.widget<Hand51HandView>(hand).selectedIndices;
    final firstSemanticCard = find.bySemanticsLabel(RegExp(r'^الورقة 1:'));
    expect(firstSemanticCard, findsOneWidget);
    void activateFirstCard() {
      final node = tester.getSemantics(firstSemanticCard);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      node.owner!.performAction(node.id, SemanticsAction.tap);
    }

    activateFirstCard();
    await tester.pumpAndSettle();
    expect(selectedPositions(), {0});
    activateFirstCard();
    await tester.pumpAndSettle();
    expect(selectedPositions(), isEmpty);

    final viewport = find.byKey(const ValueKey('hand51-viewport'));
    final scroll = find.descendant(
      of: viewport,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scroll).position;
    final size = tester.getSize(viewport);
    final layout = Hand51CardLayout(
      cardCount: 20,
      viewportWidth: size.width,
      textScale: 1.3,
    );

    Future<void> tapCardAt(int index) async {
      final center = layout.leftFor(index) +
          (index == 19 ? layout.cardWidth / 2 : layout.step / 2);
      final x = center - position.pixels;
      expect(x, inExclusiveRange(0, size.width));
      await tester.tapAt(
        tester.getTopLeft(viewport) + Offset(x, size.height - 32),
      );
      await tester.pumpAndSettle();
      expect(selectedPositions(), contains(index));
    }

    await tapCardAt(0);
    for (var i = 0; i < 8 && position.extentAfter > .5; i++) {
      await tester.dragFrom(
        tester.getTopLeft(viewport) + Offset(size.width * .9, 74),
        const Offset(-240, 0),
      );
      await tester.pumpAndSettle();
    }
    expect(position.pixels, greaterThan(0));
    expect(position.extentAfter, lessThan(.5));
    await tapCardAt(19);
    expect(selectedPositions(), {0, 19});
    expect(tester.takeException(), isNull);
  });
}
