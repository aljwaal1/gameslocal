typedef Hand51CardValue = ({String suit, int rank, bool joker});

abstract final class Hand51Rules {
  static int points(int rank, bool joker) =>
      joker || rank == 1 ? 11 : (rank >= 10 ? 10 : rank);

  static bool sameRank(List<Hand51CardValue> cards) {
    if (cards.length < 3) return false;
    final ranks = cards.where((c) => !c.joker).map((c) => c.rank).toSet();
    return ranks.length <= 1;
  }

  static bool sequence(List<Hand51CardValue> cards) {
    if (cards.length < 3 || cards.length > 13) return false;
    final naturals = cards.where((c) => !c.joker).toList();
    if (naturals.isEmpty) return true;
    if (naturals.map((c) => c.suit).toSet().length != 1) return false;
    final jokers = cards.length - naturals.length;
    bool fits(Iterable<int> input) {
      final ranks = input.toList()..sort();
      if (ranks.toSet().length != ranks.length) return false;
      return ranks.last - ranks.first + 1 - ranks.length <= jokers;
    }

    return fits(naturals.map((c) => c.rank)) ||
        fits(naturals.map((c) => c.rank == 1 ? 14 : c.rank));
  }

  static bool valid(List<Hand51CardValue> cards) =>
      sameRank(cards) || sequence(cards);
}
