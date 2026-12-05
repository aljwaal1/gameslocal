import 'dart:async';
import 'dart:math';
import 'hand51_card_layout.dart';
import 'hand51_card_face.dart';
import '../cards/card_suit_glyph.dart';
import '../cards/card_table_viewport.dart';
import 'package:flutter/material.dart';
import '../../core/app_settings.dart';
import '../../core/audio_feedback.dart';
import '../../core/network/local_network_core.dart';

class Hand51GameScreen extends StatefulWidget {
  const Hand51GameScreen({super.key, this.networkCore});
  final LocalNetworkCore? networkCore;
  @override
  State<Hand51GameScreen> createState() => _Hand51GameScreenState();
}

class _Hand51GameScreenState extends State<Hand51GameScreen> {
  final rnd = Random();
  final settings = AppSettingsController.instance;
  List<_C> deck = [], me = [], bot = [], discard = [];
  List<List<_C>> melds = [];
  List<List<_C>> pendingOpening = [];
  final Set<String> selected = {};
  int round = 1, myPenalty = 0, botPenalty = 0;
  bool myOpened = false,
      botOpened = false,
      myTurn = true,
      drew = false,
      finished = false;
  String message = 'دورك: اسحب ورقة';
  Timer? _botTurnTimer;

  @override
  void initState() {
    super.initState();
    _deal(reset: true);
  }

  @override
  void dispose() {
    _botTurnTimer?.cancel();
    super.dispose();
  }

  int value(_C c) => c.joker || c.rank == 1 ? 11 : (c.rank >= 10 ? 10 : c.rank);
  int penalty(List<_C> h, bool opened) =>
      opened ? h.fold(0, (s, c) => s + value(c)) : 100;

  void _deal({bool reset = false}) {
    _botTurnTimer?.cancel();
    _botTurnTimer = null;
    if (reset) {
      round = 1;
      myPenalty = 0;
      botPenalty = 0;
    }
    final all = <_C>[];
    for (final s in ['♠', '♥', '♦', '♣'])
      for (int r = 1; r <= 13; r++) all.add(_C(s, r));
    all.add(const _C('★', 0, joker: true, copy: 1));
    all.add(const _C('★', 0, joker: true, copy: 2));
    all.shuffle(rnd);
    me = all.take(13).toList();
    bot = all.skip(13).take(13).toList();
    deck = all.skip(26).toList();
    _sortHand(bySuit: true);
    discard = [deck.removeLast()];
    melds = [];
    pendingOpening = [];
    selected.clear();
    myOpened = false;
    botOpened = false;
    myTurn = true;
    drew = false;
    finished = false;
    message = 'الجولة $round: اسحب من الرزمة أو آخر ورقة';
    setState(() {});
  }

  void drawDeck() {
    if (!myTurn || drew || finished || deck.isEmpty) return;
    me.add(deck.removeLast());
    _sortHand(bySuit: true);
    drew = true;
    GameFeedback.tap(GameAudioTheme.cards);
    setState(() => message = 'اختر مجموعة للنزول أو ورقة للرمي');
  }

  void drawDiscard() {
    if (!myTurn || drew || finished || discard.isEmpty) return;
    me.add(discard.removeLast());
    _sortHand(bySuit: true);
    drew = true;
    GameFeedback.capture(GameAudioTheme.cards);
    setState(() => message = 'أخذت آخر ورقة مرمية');
  }

  List<_C> get picks => me.where((c) => selected.contains(c.id)).toList();

  String _handCardLabel(int index) {
    final card = me[index];
    if (card.joker) return 'الورقة ${index + 1}: جوكر';
    return 'الورقة ${index + 1}: ${card.label}، '
        '${CardSuitGlyph.suitName(card.suit)}';
  }

  void _selectHandCard(int index) {
    if (!myTurn || !drew || finished || index < 0 || index >= me.length) return;
    final card = me[index];
    setState(() {
      if (!selected.add(card.id)) selected.remove(card.id);
      final chosen = picks;
      message = switch (chosen.length) {
        0 => 'اختر ورقة للرمي أو مجموعة للنزول',
        1 => 'محددة للرمي: ${chosen.single.label} ${chosen.single.suit}',
        _ => '${chosen.length} أوراق محددة للنزول • للرمي اختر ورقة واحدة',
      };
    });
    GameFeedback.tap(GameAudioTheme.cards);
  }

  int get pendingOpeningPoints =>
      pendingOpening.expand((x) => x).fold(0, (s, c) => s + value(c));

  void _sortHand({required bool bySuit}) {
    const suitOrder = {'♠': 0, '♥': 1, '♦': 2, '♣': 3, '★': 4};
    me.sort((a, b) {
      if (a.joker != b.joker) return a.joker ? 1 : -1;
      if (bySuit) {
        final suit = (suitOrder[a.suit] ?? 9).compareTo(suitOrder[b.suit] ?? 9);
        if (suit != 0) return suit;
      }
      final ar = a.rank == 1 ? 14 : a.rank;
      final br = b.rank == 1 ? 14 : b.rank;
      final rank = ar.compareTo(br);
      if (rank != 0) return rank;
      return (suitOrder[a.suit] ?? 9).compareTo(suitOrder[b.suit] ?? 9);
    });
    if (mounted) setState(() {});
  }

  bool sameRank(List<_C> x) {
    if (x.length < 3) return false;
    final n = x.where((c) => !c.joker).toList();
    if (n.isEmpty) return true;
    return n.every((c) => c.rank == n.first.rank);
  }

  bool sequence(List<_C> x) {
    if (x.length < 3) return false;
    final n = x.where((c) => !c.joker).toList();
    if (n.isEmpty) return true;
    if (n.map((c) => c.suit).toSet().length != 1) return false;
    final jok = x.where((c) => c.joker).length;
    bool fits(List<int> r) {
      r.sort();
      if (r.toSet().length != r.length) return false;
      int gaps = 0;
      for (int i = 1; i < r.length; i++) gaps += r[i] - r[i - 1] - 1;
      return gaps <= jok;
    }

    if (fits(n.map((c) => c.rank).toList())) return true;
    return fits(n.map((c) => c.rank == 1 ? 14 : c.rank).toList()); // A after K
  }

  bool valid(List<_C> x) => sameRank(x) || sequence(x);

  void meld() {
    final x = picks;
    if (!myTurn || !drew || finished || x.length < 3) return;
    if (!valid(x)) {
      GameFeedback.error(GameAudioTheme.cards);
      setState(() => message = 'المجموعة غير صحيحة');
      return;
    }
    final pts = x.fold(0, (s, c) => s + value(c));
    me.removeWhere((c) => selected.contains(c.id));
    selected.clear();
    if (myOpened) {
      melds.add(List.of(x));
      message = 'نزول صحيح بقيمة $pts';
    } else {
      pendingOpening.add(List.of(x));
      message = 'مجموع فتحك الآن $pendingOpeningPoints من 51';
    }
    GameFeedback.capture(GameAudioTheme.cards);
    setState(() {});
  }

  void confirmOpening() {
    if (myOpened || pendingOpeningPoints < 51 || finished) return;
    melds.addAll(pendingOpening.map(List<_C>.of));
    pendingOpening.clear();
    myOpened = true;
    GameFeedback.win(GameAudioTheme.cards);
    message = 'تم فتح 51 — يمكنك الآن التركيب على أي مجموعة';
    if (me.isEmpty) {
      finish(true);
      return;
    }
    setState(() {});
  }

  void cancelOpening() {
    if (myOpened || pendingOpening.isEmpty) return;
    me.addAll(pendingOpening.expand((x) => x));
    pendingOpening.clear();
    selected.clear();
    message = 'تم إلغاء مجموعات الفتح';
    setState(() {});
  }

  void addToMeld(int index) {
    if (!myOpened || picks.length != 1 || !myTurn || !drew) return;
    final card = picks.first;
    final original = melds[index];

    // If a natural card can legally replace a joker, return that joker to the hand.
    if (!card.joker && original.any((x) => x.joker)) {
      for (int j = 0; j < original.length; j++) {
        if (!original[j].joker) continue;
        final test = List<_C>.of(original);
        final joker = test[j];
        test[j] = card;
        if (valid(test)) {
          melds[index] = test;
          me.remove(card);
          me.add(joker);
          selected.clear();
          GameFeedback.capture(GameAudioTheme.cards);
          message = 'استبدلت الجوكر بالورقة الأصلية وأخذت الجوكر';
          setState(() {});
          return;
        }
      }
    }

    final test = [...original, card];
    if (!valid(test)) {
      GameFeedback.error(GameAudioTheme.cards);
      setState(() => message = 'هذه الورقة لا تركب على المجموعة');
      return;
    }
    melds[index] = test;
    me.remove(card);
    selected.clear();
    GameFeedback.move(GameAudioTheme.cards);
    message = 'تم تركيب الورقة على المجموعة';
    if (me.isEmpty) {
      finish(true);
      return;
    }
    setState(() {});
  }

  void throwSelected() {
    if (!myTurn || !drew || finished) return;
    if (pendingOpening.isNotEmpty) {
      GameFeedback.error(GameAudioTheme.cards);
      setState(() => message = 'أكد أو ألغِ مجموعات الفتح قبل رمي ورقة');
      return;
    }
    if (picks.length != 1) {
      GameFeedback.error(GameAudioTheme.cards);
      setState(() => message = 'اختر ورقة واحدة فقط للرمي');
      return;
    }
    final c = picks.first;
    final removed = me.remove(c);
    if (!removed) {
      GameFeedback.error(GameAudioTheme.cards);
      setState(() => message = 'تعذر رمي الورقة — اخترها من جديد');
      return;
    }
    discard.add(c);
    selected.clear();
    GameFeedback.move(GameAudioTheme.cards);
    if (me.isEmpty) {
      finish(true);
      return;
    }
    myTurn = false;
    drew = false;
    setState(() => message =
        'رميت ${c.label}${c.joker ? ' ★' : ' ${c.suit}'} — الروبوت يلعب...');
    _botTurnTimer?.cancel();
    _botTurnTimer = Timer(const Duration(milliseconds: 550), () {
      _botTurnTimer = null;
      if (mounted && !finished && !myTurn) botMove();
    });
  }

  List<_C>? findMeldFor(List<_C> hand) {
    for (int r = 1; r <= 13; r++) {
      final x = hand.where((c) => c.joker || c.rank == r).toList();
      if (x.length >= 3) {
        for (int k = min(5, x.length); k >= 3; k--) {
          final p = x.take(k).toList();
          if (valid(p)) return p;
        }
      }
    }
    for (final s in ['♠', '♥', '♦', '♣']) {
      final suited = hand.where((c) => c.joker || c.suit == s).toList()
        ..sort((a, b) => a.rank.compareTo(b.rank));
      for (int a = 0; a < suited.length; a++) {
        for (int b = a + 2; b < suited.length; b++) {
          final p = suited.sublist(a, b + 1);
          if (valid(p)) return p;
        }
      }
    }
    return null;
  }

  void botMove() {
    if (!mounted || finished) return;
    if (discard.isNotEmpty &&
        bot.any((c) => !c.joker && c.rank == discard.last.rank)) {
      bot.add(discard.removeLast());
    } else if (deck.isNotEmpty) {
      bot.add(deck.removeLast());
    }

    final difficulty = settings.botDifficultyFor('hand51');
    final maxMelds = switch (difficulty) {
      BotDifficulty.easy => 1,
      BotDifficulty.normal => 2,
      BotDifficulty.hard => 4,
    };

    if (!botOpened) {
      final temp = List<_C>.of(bot);
      final opening = <List<_C>>[];
      int total = 0;
      for (int i = 0; i < maxMelds; i++) {
        final x = findMeldFor(temp);
        if (x == null) break;
        opening.add(x);
        total += x.fold(0, (s, c) => s + value(c));
        temp.removeWhere(x.contains);
        if (total >= 51) break;
      }
      if (total >= 51) {
        bot
          ..clear()
          ..addAll(temp);
        melds.addAll(opening);
        botOpened = true;
      }
    } else {
      for (int i = 0; i < maxMelds; i++) {
        final x = findMeldFor(bot);
        if (x == null) break;
        bot.removeWhere(x.contains);
        melds.add(x);
      }
    }

    if (botOpened) {
      bool placed = true;
      while (placed && bot.isNotEmpty) {
        placed = false;
        for (final card in List<_C>.of(bot)) {
          for (int i = 0; i < melds.length; i++) {
            final test = [...melds[i], card];
            if (valid(test)) {
              melds[i] = test;
              bot.remove(card);
              placed = true;
              break;
            }
          }
          if (placed) break;
        }
        if (difficulty == BotDifficulty.easy) break;
      }
    }

    if (bot.isEmpty) {
      finish(false);
      return;
    }
    bot.sort((a, b) => value(b).compareTo(value(a)));
    final throwCard = bot.firstWhere((x) => !x.joker, orElse: () => bot.first);
    bot.remove(throwCard);
    discard.add(throwCard);
    myTurn = true;
    drew = false;
    message = 'دورك: اسحب ورقة';
    setState(() {});
  }

  void finish(bool iWon) {
    finished = true;
    final p = iWon ? 0 : penalty(me, myOpened),
        b = iWon ? penalty(bot, botOpened) : 0;
    myPenalty += p;
    botPenalty += b;
    message = iWon
        ? 'فزت بالجولة — الروبوت عليه $b نقطة'
        : 'الروبوت أنهى أوراقه — عليك $p نقطة';
    iWon
        ? GameFeedback.win(GameAudioTheme.cards)
        : GameFeedback.lose(GameAudioTheme.cards);
    setState(() {});
  }

  void next() {
    if (round >= 3) {
      final win = myPenalty < botPenalty;
      showDialog(
          context: context,
          builder: (_) => AlertDialog(
                title: Text(win ? 'فزت بالمباراة 🎉' : 'انتهت المباراة'),
                content: Text(
                    'مجموعك: $myPenalty\nالروبوت: $botPenalty\nالأقل نقاطًا يفوز.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('إغلاق')),
                  FilledButton(
                      onPressed: () {
                        Navigator.pop(context);
                        _deal(reset: true);
                      },
                      child: const Text('مباراة جديدة'))
                ],
              ));
      return;
    }
    round++;
    _deal();
  }

  @override
  Widget build(BuildContext context) {
    final top = discard.isEmpty ? null : discard.last;
    return Scaffold(
        backgroundColor: const Color(0xFF17181D),
        appBar: AppBar(
            title: const Text('Hand 51'),
            centerTitle: true,
            backgroundColor: const Color(0xFF17181D),
            foregroundColor: Colors.white),
        body: SafeArea(
            child: CardTableViewport(
                child: Column(children: [
          Padding(
              padding: const EdgeInsets.all(10),
              child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                      color: const Color(0xFF1D4E3F),
                      borderRadius: BorderRadius.circular(18)),
                  child: Column(children: [
                    Row(children: [
                      stat('الجولة', '$round/3'),
                      stat('نقاطك', '$myPenalty'),
                      stat('الروبوت', '$botPenalty'),
                      stat('يده', '${bot.length}')
                    ]),
                    const SizedBox(height: 6),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                              scale: Tween<double>(begin: .96, end: 1)
                                  .animate(animation),
                              child: child)),
                      child: Container(
                        key: ValueKey<String>(message),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                            color: myOpened
                                ? const Color(0x3322C55E)
                                : Colors.white10,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: myOpened
                                    ? const Color(0x6622C55E)
                                    : Colors.white12)),
                        child: Text(message,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800)),
                      ),
                    )
                  ]))),
          Expanded(
              child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xFF147A43), Color(0xFF0C5A35)]),
                      borderRadius: BorderRadius.circular(28),
                      border:
                          Border.all(color: const Color(0xFFC8A45B), width: 3),
                      boxShadow: const [
                        BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 18,
                            offset: Offset(0, 10))
                      ]),
                  child: SingleChildScrollView(
                      child: Column(children: [
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                const Icon(Icons.smart_toy_rounded,
                                    color: Colors.white70, size: 24),
                                const SizedBox(height: 4),
                                Text('الروبوت • ${bot.length} ورقة',
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 12)),
                                const SizedBox(height: 4),
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  for (var i = 0; i < min(bot.length, 4); i++)
                                    Padding(
                                        padding: const EdgeInsets.only(left: 2),
                                        child: backCard(small: true))
                                ]),
                              ])),
                          const SizedBox(width: 8),
                          deckButton('الرزمة\n${deck.length}', drawDeck),
                          const SizedBox(width: 12),
                          InkWell(
                            onTap: myTurn && !finished
                                ? (drew ? throwSelected : drawDiscard)
                                : null,
                            child: top == null
                                ? deckSlot('الرمي')
                                : Stack(alignment: Alignment.center, children: [
                                    card(top, small: true),
                                    if (drew && picks.length == 1)
                                      Positioned.fill(
                                          child: Container(
                                              decoration: BoxDecoration(
                                                  borderRadius:
                                                      BorderRadius.circular(7),
                                                  border: Border.all(
                                                      color: const Color(
                                                          0xFFFFD166),
                                                      width: 3)))),
                                  ]),
                          ),
                        ]),
                    const SizedBox(height: 8),
                    if (melds.isEmpty && pendingOpening.isEmpty)
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('اسحب ورقة ثم كوّن مجموعات أو تسلسلات',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: Colors.white70,
                                  fontWeight: FontWeight.w700)))
                    else
                      Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < melds.length; i++)
                              InkWell(
                                  onTap: () => addToMeld(i),
                                  child: Container(
                                    padding: const EdgeInsets.all(5),
                                    decoration: BoxDecoration(
                                        color: Colors.black12,
                                        borderRadius: BorderRadius.circular(12),
                                        border:
                                            Border.all(color: Colors.white12)),
                                    child: meldCards(melds[i]),
                                  )),
                            for (final group in pendingOpening)
                              Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                    color: const Color(0x33FFD166),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: const Color(0xFFFFD166),
                                        width: 2)),
                                child: meldCards(group),
                              ),
                          ]),
                  ])))),
          Container(
              decoration: const BoxDecoration(
                  color: Color(0xFF17181D),
                  border: Border(top: BorderSide(color: Color(0x33FFFFFF)))),
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
              child: Column(children: [
                Row(children: [
                  const Text('أوراقك',
                      style: TextStyle(
                          color: Colors.white70,
                          fontWeight: FontWeight.w800,
                          fontSize: 12)),
                  const Spacer(),
                  IconButton(
                      onPressed: () => _sortHand(bySuit: true),
                      tooltip: 'ترتيب حسب النوع',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.filter_alt_rounded,
                          color: Color(0xFFFFD166), size: 20)),
                  IconButton(
                      onPressed: () => _sortHand(bySuit: false),
                      tooltip: 'ترتيب حسب الرقم',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.sort_rounded,
                          color: Colors.white70, size: 20)),
                ]),
                Hand51HandView(
                  cardCount: me.length,
                  selectedIndices: {
                    for (var i = 0; i < me.length; i++)
                      if (selected.contains(me[i].id)) i
                  },
                  enabled: myTurn && drew && !finished,
                  semanticLabelFor: _handCardLabel,
                  onSelected: _selectHandCard,
                  cardBuilder: (context, index) =>
                      card(me[index], picked: selected.contains(me[index].id)),
                ),
                const SizedBox(height: 7),
                Row(children: [
                  Expanded(
                      child: FilledButton.icon(
                          onPressed:
                              myTurn && drew && picks.length >= 3 ? meld : null,
                          icon: const Icon(Icons.call_merge),
                          style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              disabledForegroundColor: Colors.white60,
                              disabledBackgroundColor: Colors.white10),
                          label: Text(myOpened ? 'نزول مجموعة' : 'أضف للفتح',
                              maxLines: 2, textAlign: TextAlign.center))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: FilledButton.tonalIcon(
                          onPressed: myTurn &&
                                  drew &&
                                  picks.length == 1 &&
                                  pendingOpening.isEmpty &&
                                  !finished
                              ? throwSelected
                              : null,
                          style: FilledButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              disabledForegroundColor: Colors.white60,
                              disabledBackgroundColor: Colors.white10),
                          icon: const Icon(Icons.delete_sweep),
                          label: Text(
                              picks.length == 1
                                  ? 'ارمِ ${picks.first.label}${picks.first.joker ? ' ★' : ' ${picks.first.suit}'}'
                                  : 'اختر ورقة للرمي',
                              maxLines: 2,
                              textAlign: TextAlign.center)))
                ]),
                if (!myOpened && pendingOpening.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Row(children: [
                      Expanded(
                          child: FilledButton.icon(
                        onPressed:
                            pendingOpeningPoints >= 51 ? confirmOpening : null,
                        icon: const Icon(Icons.verified_rounded),
                        label: Text('تأكيد الفتح $pendingOpeningPoints / 51'),
                      )),
                      const SizedBox(width: 7),
                      IconButton(
                          onPressed: cancelOpening,
                          tooltip: 'إلغاء مجموعات الفتح',
                          icon: const Icon(Icons.undo_rounded,
                              color: Colors.white70)),
                    ]),
                  ),
                if (finished)
                  Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                              onPressed: next,
                              child: Text(round >= 3
                                  ? 'النتيجة النهائية'
                                  : 'الجولة التالية'))))
              ]))
        ]))));
  }

  Widget meldCards(List<_C> cards) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final c in cards)
            Padding(
                padding: const EdgeInsets.all(1), child: card(c, small: true))
        ]),
      );

  Widget stat(String a, String b) => Expanded(
          child: Column(children: [
        Text(b,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w900)),
        Text(a, style: const TextStyle(color: Colors.white60, fontSize: 10))
      ]));
  Widget deckButton(String t, VoidCallback f) =>
      InkWell(onTap: f, child: deckSlot(t));

  Widget deckSlot(String t) => Container(
      width: 62,
      height: 82,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: const Color(0xFF173D31),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: Colors.white24)),
      child: Text(t,
          textAlign: TextAlign.center,
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.w800)));
  Widget backCard({bool small = false}) => Container(
        width: small ? 20 : 46,
        height: small ? 30 : 70,
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(small ? 3 : 9),
            border: Border.all(color: Colors.white70, width: small ? .7 : 1.2),
            gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF7E1024),
                  Color(0xFFC6283B),
                  Color(0xFF6A0B1D)
                ]),
            boxShadow: small
                ? null
                : const [
                    BoxShadow(
                        color: Color(0x55000000),
                        blurRadius: 6,
                        offset: Offset(0, 3))
                  ]),
        child: small
            ? null
            : Center(
                child: Container(
                    width: 26,
                    height: 44,
                    decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: Colors.white54),
                        color: const Color(0x22FFFFFF)),
                    child: const Icon(Icons.auto_awesome,
                        color: Colors.white70, size: 16))),
      );

  Widget card(_C c,
          {bool small = false, bool picked = false, VoidCallback? onTap}) =>
      GestureDetector(
        onTap: onTap,
        child: Hand51CardFace(
            rank: c.label,
            suit: c.suit,
            joker: c.joker,
            compact: small,
            picked: picked),
      );
}

class _C {
  const _C(this.suit, this.rank, {this.joker = false, this.copy = 0});
  final String suit;
  final int rank;
  final bool joker;
  final int copy;
  String get id => joker ? 'J$copy' : '$suit-$rank';
  String get label => rank == 1
      ? 'A'
      : rank == 11
          ? 'J'
          : rank == 12
              ? 'Q'
              : rank == 13
                  ? 'K'
                  : '$rank';
}
