import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/hand51/hand51_duel.dart';

void main() {
  test('two private hands, server-only draw, turn and revision checks', () {
    final d = Hand51Duel(dealOrder: () => List.generate(54, (i) => i));
    final guest = d.view(1);
    expect(guest['hand'], List.generate(13, (i) => i + 13));
    expect(guest['opponentCount'], 13);
    expect(guest, isNot(contains('deck')));
    expect(guest, isNot(contains('opponentHand')));
    expect(guest['discard'], 53);
    expect(d.play(1, Hand51Op.drawDeck, revision: d.revision), isNotNull);
    final previous = d.revision;
    expect(d.play(0, Hand51Op.drawDeck, revision: previous), isNull);
    expect(d.play(0, Hand51Op.drawDeck, revision: previous), isNotNull);
    expect(d.play(0, Hand51Op.drawDiscard, revision: d.revision), isNotNull);
    expect(d.play(0, Hand51Op.discard, revision: d.revision, cards: [13]),
        isNotNull);
    expect(
        d.play(0, Hand51Op.discard, revision: d.revision, cards: [52]), isNull);
    expect(d.view(1)['turnMine'], isTrue);
    expect(d.view(1)['discard'], 52);
    expect(d.play(1, Hand51Op.drawDiscard, revision: d.revision), isNull);
    expect((d.view(1)['hand'] as List).contains(52), isTrue);
  });

  test('opening requires 51, cancellation restores cards, round penalty once',
      () {
    final d = Hand51Duel(dealOrder: () => List.generate(54, (i) => i));
    void action(Hand51Op op, [List<int> cards = const []]) {
      expect(d.play(0, op, revision: d.revision, cards: cards), isNull);
    }

    action(Hand51Op.drawDeck);
    action(Hand51Op.meld, [0, 1, 2]);
    expect(d.view(0)['openingPoints'], 16);
    expect(d.view(0)['opening'], [
      [0, 1, 2]
    ]);
    expect(d.view(1)['openingPoints'], 0);
    expect(d.view(1)['opening'], isEmpty);
    expect(d.view(1)['opponentCount'], 14);
    expect(d.view(1)['melds'], isEmpty);
    expect(d.play(0, Hand51Op.confirm, revision: d.revision), isNotNull);
    expect(d.play(0, Hand51Op.discard, revision: d.revision, cards: [52]),
        isNotNull);
    action(Hand51Op.cancel);
    expect((d.view(0)['hand'] as List).length, 14);
    action(Hand51Op.meld, [8, 9, 10, 11, 12]);
    action(Hand51Op.meld, [0, 1, 2]);
    action(Hand51Op.confirm);
    expect(d.view(0)['opened'], true);
    expect(d.view(1)['melds'], [
      [8, 9, 10, 11, 12],
      [0, 1, 2],
    ]);
    expect(d.view(1)['melds'], d.view(0)['melds']);
    expect(d.play(0, Hand51Op.extend, revision: d.revision, cards: [3]),
        isNotNull);
    expect(
        d.play(0, Hand51Op.extend, revision: d.revision, cards: [3], meld: 1),
        isNull);
  });

  test('supports joker recovery from a public meld', () {
    final d = Hand51Duel(dealOrder: () => List.generate(54, (i) => i));
    void action(int seat, Hand51Op op,
        {List<int> cards = const [], int? meld}) {
      expect(d.play(seat, op, revision: d.revision, cards: cards, meld: meld),
          isNull,
          reason: '$seat $op $cards');
    }

    // Round 1: host has the first suit. The drawn joker fills 6 in [5,J,7].
    action(0, Hand51Op.drawDeck);
    action(0, Hand51Op.meld, cards: [4, 52, 6]);
    action(0, Hand51Op.meld, cards: [8, 9, 10, 11, 12]);
    action(0, Hand51Op.confirm);
    action(0, Hand51Op.extend, cards: [5], meld: 0);
    expect((d.view(0)['hand'] as List).contains(52), true);
    action(0, Hand51Op.meld, cards: [0, 1, 2, 3]);
    expect(d.play(0, Hand51Op.meld, revision: d.revision, cards: [7, 52]),
        isNotNull);
  });

  test('round and match advance only from an actual completed round', () {
    final d = Hand51Duel(dealOrder: () => List.generate(54, (i) => i));
    expect(d.play(0, Hand51Op.next, revision: d.revision), isNotNull);
    for (var round = 1; round <= 3; round++) {
      final seat = (round - 1) % 2;
      final base = seat * 13;
      void play(Hand51Op op, [List<int> cards = const []]) {
        expect(d.play(seat, op, revision: d.revision, cards: cards), isNull,
            reason: '$round $op');
      }

      play(Hand51Op.drawDeck);
      play(Hand51Op.meld, List.generate(13, (i) => base + i));
      play(Hand51Op.confirm);
      play(Hand51Op.discard, [52]);
      expect(d.view(seat)['roundWinner'], 'me');
      expect(d.view(1 - seat)['ownPenalty'], (round + 1) ~/ 2 * 100);
      expect(d.play(1, Hand51Op.next, revision: d.revision), isNotNull);
      if (round < 3) {
        expect(d.play(0, Hand51Op.next, revision: d.revision), isNull);
        expect(d.view(0)['round'], round + 1);
      }
    }
    expect(d.view(0)['matchFinished'], true);
    expect(d.view(0)['matchWinner'], 'me');
    expect(d.play(0, Hand51Op.restart, revision: d.revision), isNull);
    expect(d.view(0)['ownPenalty'], 0);
  });

  test('wire parsing strips extra fields and refuses invalid selections', () {
    Map<String, dynamic> base = {
      'action': 'hand51_act',
      'revision': 3,
      'op': 'discard'
    };
    expect(
        Hand51Command.parse({
          ...base,
          'cards': [22],
          'deck': [53]
        })?.toJson(),
        {
          ...base,
          'cards': [22]
        });
    expect(
        Hand51Command.parse({
          ...base,
          'cards': [22, 22]
        }),
        isNull);
    expect(
        Hand51Command.parse({
          ...base,
          'cards': [54]
        }),
        isNull);
    expect(
        Hand51Command.parse({
          ...base,
          'revision': -1,
          'cards': [2]
        }),
        isNull);
    expect(Hand51Command.parse({...base, 'op': 'next'}), isNull);
  });
}
