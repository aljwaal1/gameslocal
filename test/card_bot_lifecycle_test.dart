import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/cards/cards_game.dart';
import 'package:gameslocal/games/hand51/hand51_card_layout.dart';
import 'package:gameslocal/games/hand51/hand51_game.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(
        {'sound_enabled': false, 'vibration_enabled': false});
    await AppSettingsController.instance.load();
  });

  testWidgets('a pending Shadda bot does not play in the reset match',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CardsGameScreen()));
    final dynamic state = tester.state(find.byType(CardsGameScreen));
    await tester.tap(find.byKey(const ValueKey('playing-hand-0')));
    await tester.pump();
    expect(state.playerTurn, isFalse);

    await tester.tap(find.byTooltip('تصفير المباراة'));
    await tester.pump();
    final initialBotHand = List<Object?>.of(state.botHand as Iterable);
    final initialTable = List<Object?>.of(state.table as Iterable);
    expect(initialBotHand, hasLength(4));

    await tester.pump(const Duration(milliseconds: 600));
    expect(state.playerTurn, isTrue);
    expect(state.botHand, initialBotHand);
    expect(state.table, initialTable);
  });

  testWidgets('leaving Hand 51 cancels a scheduled bot turn', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Hand51GameScreen()));
    final dynamic state = tester.state(find.byType(Hand51GameScreen));
    await tester.tap(find.bySemanticsLabel('اسحب من الرزمة'));
    await tester.pump();
    final hand = find.byType(Hand51HandView);
    expect(tester.widget<Hand51HandView>(hand).enabled, isTrue);
    await tester.tapAt(tester.getTopLeft(hand) + const Offset(18, 45));
    await tester.pump();
    await tester.tap(find.textContaining('ارمِ'));
    await tester.pump();
    expect(state.myTurn, isFalse);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    // Intentionally do not advance the bot delay: a disposed screen must
    // release its timer rather than allowing a stale closure to remain queued.
  });
}
