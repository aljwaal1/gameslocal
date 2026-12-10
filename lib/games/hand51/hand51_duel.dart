import 'dart:math';

import 'hand51_rules.dart';

enum Hand51Op {
  drawDeck,
  drawDiscard,
  meld,
  confirm,
  cancel,
  extend,
  discard,
  next,
  restart
}

class Hand51Card {
  const Hand51Card(this.id);
  final int id;
  static const suits = ['♠', '♥', '♦', '♣'];
  bool get joker => id >= 52;
  int get rank => joker ? 0 : id % 13 + 1;
  String get suit => joker ? '★' : suits[id ~/ 13];
  String get label => joker
      ? 'J'
      : switch (rank) {
          1 => 'A',
          11 => 'J',
          12 => 'Q',
          13 => 'K',
          _ => '$rank'
        };
  int get points => Hand51Rules.points(rank, joker);
  Hand51CardValue get shape => (suit: suit, rank: rank, joker: joker);
}

class Hand51Command {
  const Hand51Command(this.op, this.revision,
      {this.cards = const [], this.meld});
  final Hand51Op op;
  final int revision;
  final List<int> cards;
  final int? meld;

  static Hand51Command? parse(Map raw) {
    if (raw['action'] != 'hand51_act') return null;
    final revision = raw['revision'], name = raw['op'];
    if (revision is! int || revision < 0 || name is! String) return null;
    final op = Hand51Op.values.where((op) => op.name == name).firstOrNull;
    if (op == null || op == Hand51Op.next || op == Hand51Op.restart)
      return null;
    final rawCards = raw['cards'];
    if (rawCards != null && rawCards is! List) return null;
    final ids = rawCards as List? ?? const [];
    if (ids.length > 14 ||
        ids.any((x) => x is! int || x < 0 || x > 53) ||
        ids.toSet().length != ids.length) return null;
    if ((op == Hand51Op.discard || op == Hand51Op.extend) && ids.length != 1)
      return null;
    if (op == Hand51Op.meld && ids.length < 3) return null;
    if (op != Hand51Op.meld &&
        op != Hand51Op.discard &&
        op != Hand51Op.extend &&
        ids.isNotEmpty) return null;
    final meld = raw['meld'];
    if (op == Hand51Op.extend && (meld is! int || meld < 0 || meld > 17))
      return null;
    return Hand51Command(op, revision,
        cards: ids.cast<int>(),
        meld: op == Hand51Op.extend ? meld as int : null);
  }

  Map<String, dynamic> toJson() => {
        'action': 'hand51_act',
        'revision': revision,
        'op': op.name,
        if (cards.isNotEmpty) 'cards': cards,
        if (meld != null) 'meld': meld,
      };
}

/// Exactly two seats. The host is the only writer of the stock and scores.
class Hand51Duel {
  Hand51Duel({List<int> Function()? dealOrder})
      : _dealOrder = dealOrder ?? _shuffle {
    _deal();
  }

  static final Random _random = Random.secure();
  static List<int> _shuffle() => List.generate(54, (i) => i)..shuffle(_random);
  final List<int> Function() _dealOrder;
  final _hands = [<int>[], <int>[]];
  final _pending = [<List<int>>[], <List<int>>[]];
  final _melds = <List<int>>[];
  final _stock = <int>[];
  final _discard = <int>[];
  final _opened = [false, false];
  final _score = [0, 0];
  int _round = 1;
  int _seat = 0;
  int _revision = 0;
  int? _winner;
  bool _drew = false;

  int get revision => _revision;
  bool get _ended => _winner != null;
  bool get _matchEnded => _ended && _round == 3;

  void _deal() {
    final cards = _dealOrder();
    if (cards.length != 54 ||
        cards.toSet().length != 54 ||
        cards.any((id) => id < 0 || id > 53)) {
      throw ArgumentError('A Hand 51 deck needs 54 unique cards');
    }
    for (var i = 0; i < 2; i++) {
      _hands[i]
        ..clear()
        ..addAll(cards.skip(i * 13).take(13));
      _pending[i].clear();
      _opened[i] = false;
    }
    _stock
      ..clear()
      ..addAll(cards.skip(26));
    _discard
      ..clear()
      ..add(_stock.removeLast());
    _melds.clear();
    _seat = (_round - 1) % 2;
    _winner = null;
    _drew = false;
  }

  int _points(Iterable<int> ids) =>
      ids.fold<int>(0, (sum, id) => sum + Hand51Card(id).points);
  bool _valid(List<int> ids) =>
      ids.toSet().length == ids.length &&
      Hand51Rules.valid(ids.map((id) => Hand51Card(id).shape).toList());

  /// Called on the host for both seats. Returns an Arabic explanation on refusal.
  String? play(int seat, Hand51Op op,
      {required int revision, List<int> cards = const [], int? meld}) {
    if ((seat != 0 && seat != 1) || revision != _revision)
      return 'الحالة تغيّرت؛ حاول من جديد.';
    if (op == Hand51Op.next || op == Hand51Op.restart) {
      if (seat != 0 ||
          !_ended ||
          (op == Hand51Op.next && _matchEnded) ||
          (op == Hand51Op.restart && !_matchEnded))
        return 'لا يمكن بدء جولة الآن.';
      if (op == Hand51Op.next) {
        _round++;
      } else {
        _round = 1;
        _score[0] = _score[1] = 0;
      }
      _deal();
      _revision++;
      return null;
    }
    if (_ended || _seat != seat) return 'انتظر دورك.';
    final hand = _hands[seat], pending = _pending[seat];
    if (op == Hand51Op.drawDeck || op == Hand51Op.drawDiscard) {
      final pile = op == Hand51Op.drawDeck ? _stock : _discard;
      if (_drew || pile.isEmpty) return 'لا يمكن السحب الآن.';
      hand.add(pile.removeLast());
      _drew = true;
      _revision++;
      return null;
    }
    if (!_drew) return 'اسحب ورقة أولًا.';
    if (cards.toSet().length != cards.length || !cards.every(hand.contains)) {
      return 'اختر أوراقًا من يدك.';
    }
    switch (op) {
      case Hand51Op.meld:
        if (!_valid(cards)) return 'المجموعة غير صحيحة.';
        hand.removeWhere(cards.contains);
        (_opened[seat] ? _melds : pending).add(List.of(cards));
        if (_opened[seat] && hand.isEmpty) _finish(seat);
      case Hand51Op.confirm:
        if (_opened[seat] || _points(pending.expand((x) => x)) < 51)
          return 'يلزم 51 نقطة على الأقل للفتح.';
        _opened[seat] = true;
        _melds.addAll(pending);
        pending.clear();
        if (hand.isEmpty) _finish(seat);
      case Hand51Op.cancel:
        if (pending.isEmpty || _opened[seat])
          return 'لا توجد مجموعات فتح لإلغائها.';
        hand.addAll(pending.expand((x) => x));
        pending.clear();
      case Hand51Op.extend:
        if (!_opened[seat] ||
            cards.length != 1 ||
            meld == null ||
            meld < 0 ||
            meld >= _melds.length) return 'اختر ورقة ومجموعة بعد الفتح.';
        final card = cards.single, base = _melds[meld];
        final natural = !Hand51Card(card).joker;
        final index =
            natural ? base.indexWhere((id) => Hand51Card(id).joker) : -1;
        if (index >= 0) {
          final replacement = List<int>.of(base)..[index] = card;
          if (_valid(replacement)) {
            _melds[meld] = replacement;
            hand.remove(card);
            hand.add(base[index]);
            _revision++;
            return null;
          }
        }
        final extended = [...base, card];
        if (!_valid(extended)) return 'هذه الورقة لا تركب على المجموعة.';
        hand.remove(card);
        _melds[meld] = extended;
        if (hand.isEmpty) _finish(seat);
      case Hand51Op.discard:
        if (cards.length != 1 || pending.isNotEmpty)
          return 'اختر ورقة واحدة وأكّد الفتح أو ألغِه أولًا.';
        final card = cards.single;
        hand.remove(card);
        _discard.add(card);
        if (hand.isEmpty) {
          _finish(seat);
        } else {
          _seat = 1 - seat;
          _drew = false;
        }
      default:
        return 'لا يمكن تنفيذ هذه الحركة.';
    }
    _revision++;
    return null;
  }

  void _finish(int seat) {
    if (_ended) return;
    _winner = seat;
    final other = 1 - seat;
    _score[other] += _opened[other] ? _points(_hands[other]) : 100;
  }

  Map<String, dynamic> view(int seat, {String? notice}) {
    final other = 1 - seat;
    final hand = List<int>.of(_hands[seat])..sort();
    final turnMine = _seat == seat && !_ended;
    return {
      'action': 'hand51_state',
      'revision': _revision,
      'round': _round,
      'turnMine': turnMine,
      'drew': turnMine && _drew,
      'stockCount': _stock.length,
      'discard': _discard.lastOrNull,
      'hand': hand,
      'opponentCount':
          _hands[other].length + _pending[other].expand((x) => x).length,
      'melds': _melds.map(List<int>.of).toList(),
      'opening': _pending[seat].map(List<int>.of).toList(),
      'openingPoints': _points(_pending[seat].expand((x) => x)),
      'opened': _opened[seat],
      'opponentOpened': _opened[other],
      'ownPenalty': _score[seat],
      'opponentPenalty': _score[other],
      if (_ended) 'roundWinner': _winner == seat ? 'me' : 'other',
      'roundFinished': _ended,
      'matchFinished': _matchEnded,
      if (_matchEnded)
        'matchWinner': _score[seat] == _score[other]
            ? 'tie'
            : _score[seat] < _score[other]
                ? 'me'
                : 'other',
      if (notice != null) 'notice': notice,
    };
  }
}
