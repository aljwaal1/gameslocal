import 'dart:async';
import 'dart:math';

import 'card_suit_glyph.dart';
import 'card_table_viewport.dart';

import 'package:flutter/material.dart';

import '../../core/app_settings.dart';
import '../../core/audio_feedback.dart';
import '../../design/app_theme.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';

class PlayingCardModel {
  const PlayingCardModel({required this.rank, required this.suit});

  final String rank;
  final String suit;

  int get value {
    switch (rank) {
      case 'A':
        return 1;
      case 'J':
        return 11;
      case 'Q':
        return 12;
      case 'K':
        return 13;
      default:
        return int.tryParse(rank) ?? 0;
    }
  }

  int get scoreValue => rank == 'J' || rank == 'Q' || rank == 'K' ? 10 : 1;
  bool get red => suit == '♥' || suit == '♦';
}

enum LastCollector { player, bot }

class CardsGameScreen extends StatefulWidget {
  const CardsGameScreen({super.key, this.networkCore});

  final LocalNetworkCore? networkCore;

  @override
  State<CardsGameScreen> createState() => _CardsGameScreenState();
}

class _CardsGameScreenState extends State<CardsGameScreen> {
  final Random random = Random();
  final settings = AppSettingsController.instance;
  StreamSubscription<NetworkMessage>? networkSubscription;
  Timer? _botTurnTimer;
  Timer? _initialSyncTimer;
  bool _networkRoundReady = false;
  bool _resetScoreForSeed = true;
  int roundSeed = 0;

  List<PlayingCardModel> deck = [];
  List<PlayingCardModel> table = [];
  List<PlayingCardModel> playerHand = [];
  List<PlayingCardModel> botHand = [];
  List<PlayingCardModel> playerPile = [];
  List<PlayingCardModel> botPile = [];
  final _playerCollections = <List<PlayingCardModel>>[];
  final _botCollections = <List<PlayingCardModel>>[];

  // The card played to take the pile is its public face. Both peers
  // replay the same move, so this needs no additional network message.
  PlayingCardModel? get _lastCaptureFace => switch (lastCollector) {
        LastCollector.player => _playerCollections.last.first,
        LastCollector.bot => _botCollections.last.first,
        null => null,
      };

  List<List<PlayingCardModel>> get _opponentCollections =>
      isNetworkGame && !isHost ? _playerCollections : _botCollections;

  List<PlayingCardModel> _stealable(
          PlayingCardModel card, List<List<PlayingCardModel>> collections) =>
      collections.isNotEmpty && collections.last.first.value == card.value
          ? collections.last
          : const [];

  bool playerTurn = true;
  bool roundFinished = false;
  int playerScore = 0;
  int botScore = 0;
  int playerSteals = 0;
  int botSteals = 0;
  LastCollector? lastCollector;
  String message = 'السراقة: الصور = 10، والباقي = 1';

  bool get isNetworkGame => widget.networkCore != null;
  bool get isHost => widget.networkCore?.state.mode == LocalNetworkMode.host;
  String get inviterName => widget.networkCore?.hostPlayerName ?? 'الداعي';
  bool get isLocalTurn => isNetworkGame
      ? _networkRoundReady && (isHost ? playerTurn : !playerTurn)
      : playerTurn;
  List<PlayingCardModel> get localHand =>
      isNetworkGame && !isHost ? botHand : playerHand;
  String get localPlayerId {
    final players = widget.networkCore?.state.players ?? const <LocalPlayer>[];
    final own = players.where((p) => p.isHost == isHost);
    return own.isNotEmpty ? own.first.id : (isHost ? 'host' : 'client');
  }

  @override
  void initState() {
    super.initState();
    networkSubscription =
        widget.networkCore?.messages.listen(_handleNetworkMessage);
    if (!isNetworkGame || isHost) {
      newRound(resetScore: true);
    } else {
      message = 'بانتظار مزامنة توزيع الأوراق';
    }
    if (isNetworkGame) {
      // A host can announce its seed before the guest screen opens. Keep
      // its hand locked until the guest's existing state request arrives.
      _initialSyncTimer = Timer(
        Duration(milliseconds: isHost ? 250 : 300),
        () {
          _initialSyncTimer = null;
          if (!mounted) return;
          if (isHost) {
            _sendRoundStart(resetScore: _resetScoreForSeed);
          } else {
            _requestRoundState();
          }
        },
      );
    }
  }

  @override
  void dispose() {
    _initialSyncTimer?.cancel();
    _botTurnTimer?.cancel();
    networkSubscription?.cancel();
    super.dispose();
  }

  void newRound({bool resetScore = false, int? seed}) {
    _botTurnTimer?.cancel();
    _botTurnTimer = null;
    const ranks = [
      'A',
      '2',
      '3',
      '4',
      '5',
      '6',
      '7',
      '8',
      '9',
      '10',
      'J',
      'Q',
      'K'
    ];
    const suits = ['♥', '♦', '♣', '♠'];
    final cards = <PlayingCardModel>[];
    for (final suit in suits) {
      for (final rank in ranks) {
        cards.add(PlayingCardModel(rank: rank, suit: suit));
      }
    }
    var nextSeed = seed ?? random.nextInt(1 << 31);
    if (seed == null && _networkRoundReady && nextSeed == roundSeed) {
      // A new game must not look like the retransmission of this deal.
      nextSeed = (nextSeed + 1) % (1 << 31);
    }
    roundSeed = nextSeed;
    _resetScoreForSeed = resetScore;
    cards.shuffle(Random(roundSeed));

    deck = cards;
    table = deck.take(4).toList();
    deck = deck.skip(4).toList();
    playerHand = [];
    botHand = [];
    playerPile = [];
    botPile = [];
    _playerCollections.clear();
    _botCollections.clear();
    playerTurn = true;
    roundFinished = false;
    lastCollector = null;
    if (resetScore) {
      playerScore = 0;
      botScore = 0;
      playerSteals = 0;
      botSteals = 0;
    }
    dealHands();
    message = isNetworkGame
        ? (!_networkRoundReady
            ? 'بانتظار مزامنة توزيع الأوراق'
            : (isLocalTurn ? 'دورك: اختر ورقة' : 'بانتظار اللاعب الآخر'))
        : 'دورك: اختر ورقة متشابهة للالتقاط أو السرقة';
    setState(() {});
  }

  void _requestRoundState() {
    if (!isNetworkGame) return;
    widget.networkCore!.sendMove(
        <String, dynamic>{'game': 'cards', 'action': 'stateRequest'},
        senderId: localPlayerId);
  }

  void _sendRoundStart({bool resetScore = false}) {
    if (!isNetworkGame || !isHost) return;
    widget.networkCore!.sendMove(<String, dynamic>{
      'game': 'cards',
      'action': 'start',
      'seed': roundSeed,
      'resetScore': resetScore,
    }, senderId: localPlayerId);
  }

  void _sendCard(PlayingCardModel card) {
    widget.networkCore?.sendMove(<String, dynamic>{
      'game': 'cards',
      'action': 'play',
      'rank': card.rank,
      'suit': card.suit
    }, senderId: localPlayerId);
  }

  void _handleNetworkMessage(NetworkMessage networkMessage) {
    if (!mounted ||
        networkMessage.type != NetworkMessageType.move ||
        networkMessage.senderId == localPlayerId ||
        networkMessage.payload['game'] != 'cards') return;
    final p = networkMessage.payload;
    if (p['action'] == 'stateRequest') {
      if (!isHost) return;
      _initialSyncTimer?.cancel();
      _initialSyncTimer = null;
      _sendRoundStart(resetScore: _resetScoreForSeed);
      if (!_networkRoundReady) {
        setState(() {
          _networkRoundReady = true;
          message = 'دورك: اختر ورقة';
        });
      }
      return;
    }
    if (p['action'] == 'start') {
      if (isHost) return;
      final hosts =
          widget.networkCore!.state.players.where((player) => player.isHost);
      if (hosts.isNotEmpty &&
          !hosts.any((host) => host.id == networkMessage.senderId)) {
        return;
      }
      final seed = (p['seed'] as num?)?.toInt();
      if (seed == null || (_networkRoundReady && seed == roundSeed)) return;
      final firstSeed = !_networkRoundReady;
      _networkRoundReady = true;
      newRound(resetScore: p['resetScore'] == true, seed: seed);
      if (firstSeed) {
        // A request sent before the host screen subscribed may have been
        // dropped. Acknowledge the first seed using the existing request.
        _initialSyncTimer?.cancel();
        _initialSyncTimer = null;
        _requestRoundState();
      }
      return;
    }
    if (p['action'] != 'play' ||
        !_networkRoundReady ||
        isLocalTurn ||
        roundFinished) return;
    final remoteHand = isHost ? botHand : playerHand;
    final index = remoteHand
        .indexWhere((card) => card.rank == p['rank'] && card.suit == p['suit']);
    if (index < 0) return;
    playCard(remoteHand[index], remoteHand, isHost ? botPile : playerPile,
        isHost ? playerPile : botPile,
        isPlayer: !isHost);
    if (checkRoundEnd()) return;
    playerTurn = !playerTurn;
    message += isLocalTurn ? ' • دورك' : ' • بانتظار اللاعب الآخر';
    setState(() {});
  }

  void _startNextRound() {
    if (isNetworkGame && !isHost) {
      setState(() => message = 'انتظر $inviterName لبدء الجولة الجديدة');
      return;
    }
    newRound();
    if (isNetworkGame) _sendRoundStart();
  }

  void _resetMatch() {
    if (isNetworkGame && !isHost) {
      setState(() => message = '$inviterName وحده يستطيع تصفير المباراة');
      return;
    }
    newRound(resetScore: true);
    if (isNetworkGame) _sendRoundStart(resetScore: true);
  }

  void dealHands() {
    while (playerHand.length < 4 && deck.isNotEmpty) {
      playerHand.add(deck.removeLast());
    }
    while (botHand.length < 4 && deck.isNotEmpty) {
      botHand.add(deck.removeLast());
    }
  }

  int scoreOfCards(List<PlayingCardModel> cards) =>
      cards.fold(0, (sum, card) => sum + card.scoreValue);

  void playPlayerCard(PlayingCardModel card) {
    if (!isLocalTurn || roundFinished) return;
    GameFeedback.move(GameAudioTheme.cards);
    final ownPile = isNetworkGame && !isHost ? botPile : playerPile;
    final opponentPile = isNetworkGame && !isHost ? playerPile : botPile;
    playCard(card, localHand, ownPile, opponentPile,
        isPlayer: !isNetworkGame || isHost);
    if (isNetworkGame) _sendCard(card);
    if (checkRoundEnd()) return;
    playerTurn = !playerTurn;
    message = isNetworkGame ? 'بانتظار اللاعب الآخر' : 'الكمبيوتر يفكر...';
    setState(() {});
    if (!isNetworkGame) {
      _botTurnTimer?.cancel();
      _botTurnTimer = Timer(const Duration(milliseconds: 550), () {
        _botTurnTimer = null;
        if (mounted && !roundFinished && !playerTurn) botMove();
      });
    }
  }

  void botMove() {
    if (!mounted || roundFinished) return;
    final chosen = chooseBotCard();
    if (chosen != null) {
      playCard(chosen, botHand, botPile, playerPile, isPlayer: false);
    }
    if (checkRoundEnd()) return;
    setState(() {
      playerTurn = true;
      message = '$message • دورك';
    });
  }

  PlayingCardModel? chooseBotCard() {
    if (botHand.isEmpty) return null;

    final tablePlayable =
        botHand.where((card) => table.any(_floorMatchFor(card))).toList();
    for (final card in tablePlayable) {
      if (table.every(_floorMatchFor(card))) return card;
    }
    final stealPlayable = botHand
        .where((card) => _stealable(card, _playerCollections).isNotEmpty)
        .toList();

    switch (settings.botDifficultyFor('cards')) {
      case BotDifficulty.easy:
        if (tablePlayable.isNotEmpty && random.nextBool())
          return tablePlayable.first;
        return botHand[random.nextInt(botHand.length)];
      case BotDifficulty.normal:
        if (tablePlayable.isNotEmpty) return tablePlayable.first;
        if (stealPlayable.isNotEmpty && random.nextBool())
          return stealPlayable.first;
        return botHand[random.nextInt(botHand.length)];
      case BotDifficulty.hard:
        final allGood = [...tablePlayable, ...stealPlayable];
        if (allGood.isNotEmpty) {
          allGood.sort(
              (a, b) => _botCaptureScore(b).compareTo(_botCaptureScore(a)));
          return allGood.first;
        }
        return botHand[random.nextInt(botHand.length)];
    }
  }

  bool Function(PlayingCardModel) _floorMatchFor(PlayingCardModel played) =>
      (floorCard) => played.rank == 'J' || floorCard.value == played.value;

  int _botCaptureScore(PlayingCardModel card) =>
      card.scoreValue +
      table
          .where(_floorMatchFor(card))
          .fold<int>(0, (score, c) => score + c.scoreValue) +
      scoreOfCards(_stealable(card, _playerCollections));

  void playCard(
    PlayingCardModel card,
    List<PlayingCardModel> hand,
    List<PlayingCardModel> ownPile,
    List<PlayingCardModel> opponentPile, {
    required bool isPlayer,
  }) {
    hand.remove(card);

    final ownCollections = isPlayer ? _playerCollections : _botCollections;
    final opponentCollections = isPlayer ? _botCollections : _playerCollections;
    final floorMatch = _floorMatchFor(card);
    final tableMatches = table.where(floorMatch).toList();
    final stolen = _stealable(card, opponentCollections);
    if (tableMatches.isEmpty && stolen.isEmpty) {
      table.add(card);
      message = isPlayer
          ? 'لا يوجد متشابه، وضعت الورقة على الأرض'
          : 'المنافس وضع ورقة على الأرض';
    } else {
      table.removeWhere(floorMatch);
      if (stolen.isNotEmpty) {
        opponentCollections.removeLast();
        opponentPile.removeWhere(stolen.contains);
      }

      final collection = [card, ...tableMatches, ...stolen];
      ownCollections.add(collection);
      ownPile.addAll(collection);
      lastCollector = isPlayer ? LastCollector.player : LastCollector.bot;

      final gained = scoreOfCards(collection);
      if (isPlayer) {
        playerScore += gained;
        if (stolen.isNotEmpty) playerSteals++;
      } else {
        botScore += gained;
        if (stolen.isNotEmpty) botSteals++;
      }
      final localPlay = isNetworkGame ? isPlayer == isHost : isPlayer;
      final rival = isNetworkGame ? 'المنافس' : 'الكمبيوتر';
      if (stolen.isNotEmpty) {
        message =
            localPlay ? 'سرقت آخر رزمة للمنافس' : '$rival سرق آخر رزمة لك';
      } else {
        message = localPlay
            ? 'التقطت أوراقًا وربحت $gained نقطة'
            : '$rival التقط أوراقًا';
      }
      GameFeedback.capture(GameAudioTheme.cards);
    }

    if (playerHand.isEmpty && botHand.isEmpty && deck.isNotEmpty) {
      dealHands();
    }
  }

  bool checkRoundEnd() {
    if (deck.isEmpty && playerHand.isEmpty && botHand.isEmpty) {
      roundFinished = true;
      if (table.isNotEmpty && lastCollector != null) {
        final remainingScore = scoreOfCards(table);
        if (lastCollector == LastCollector.player) {
          playerPile.addAll(table);
          playerScore += remainingScore;
        } else {
          botPile.addAll(table);
          botScore += remainingScore;
        }
        table.clear();
      }
      final int localScore = isNetworkGame && !isHost ? botScore : playerScore;
      final int opponentScore =
          isNetworkGame && !isHost ? playerScore : botScore;
      if (localScore > opponentScore) {
        message = 'انتهت الجولة: فزت $localScore مقابل $opponentScore';
        GameFeedback.win(GameAudioTheme.cards);
      } else if (opponentScore > localScore) {
        message = isNetworkGame
            ? 'انتهت الجولة: فاز اللاعب الآخر $opponentScore مقابل $localScore'
            : 'انتهت الجولة: فاز الكمبيوتر $opponentScore مقابل $localScore';
        GameFeedback.lose(GameAudioTheme.cards);
      } else {
        message = 'انتهت الجولة بتعادل $localScore - $opponentScore';
        GameFeedback.tap(GameAudioTheme.cards);
      }
      setState(() {});
      return true;
    }
    setState(() {});
    return false;
  }

  bool canCaptureOrSteal(PlayingCardModel card) =>
      table.any(_floorMatchFor(card)) ||
      _stealable(card, _opponentCollections).isNotEmpty;

  Color get tableColor {
    switch (settings.tableColorIndex) {
      case 1:
        return const Color(0xFF6B4F2A);
      case 2:
        return const Color(0xFF1E3A8A);
      case 3:
        return const Color(0xFF111827);
      default:
        return AppColors.primaryDark;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('الشدة / السراقة'),
            actions: [
              IconButton(
                  onPressed: _resetMatch,
                  tooltip: 'تصفير المباراة',
                  icon: const Icon(Icons.refresh))
            ],
          ),
          body: SafeArea(
            child: CardTableViewport(
                child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 3, 10, 7),
              child: Column(
                children: [
                  _StatusCard(
                    message: message,
                    playerScore: playerScore,
                    botScore: botScore,
                    deckCount: deck.length,
                    tableCount: table.length,
                    playerSteals: playerSteals,
                    botSteals: botSteals,
                    botLevel: settings.botDifficultyTextFor('cards'),
                  ),
                  const SizedBox(height: 8),
                  _OpponentPanel(
                    count: (isNetworkGame && !isHost ? playerHand : botHand)
                        .length,
                    pile: (isNetworkGame && !isHost ? playerPile : botPile)
                        .length,
                    name: isNetworkGame ? 'المنافس' : 'الكمبيوتر',
                    lastCapture: _lastCaptureFace,
                    exposed: _opponentCollections.isEmpty
                        ? null
                        : _opponentCollections.last.first,
                    exposedCount: _opponentCollections.isEmpty
                        ? 0
                        : _opponentCollections.last.length,
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                            colors: [tableColor, tableColor.withOpacity(0.72)]),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: table.isEmpty
                          ? const Center(
                              child: Text('لا توجد أوراق على الأرض',
                                  style: TextStyle(color: Colors.white)))
                          : SingleChildScrollView(
                              child: Wrap(
                              alignment: WrapAlignment.center,
                              runAlignment: WrapAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final card in table)
                                  PlayingCardView(card: card, compact: true)
                              ],
                            )),
                    ),
                  ),
                  const SizedBox(height: 8),
                  PlayingCardHand(
                    cards: localHand,
                    enabled: isLocalTurn && !roundFinished,
                    highlightFor: canCaptureOrSteal,
                    onSelected: (index) => playPlayerCard(localHand[index]),
                  ),
                  if (roundFinished)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _startNextRound,
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('جولة جديدة'),
                      ),
                    ),
                ],
              ),
            )),
          ),
        );
      },
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.message,
    required this.playerScore,
    required this.botScore,
    required this.deckCount,
    required this.tableCount,
    required this.playerSteals,
    required this.botSteals,
    required this.botLevel,
  });

  final String message;
  final int playerScore;
  final int botScore;
  final int deckCount;
  final int tableCount;
  final int playerSteals;
  final int botSteals;
  final String botLevel;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(7),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.style, color: Color(0xFF7B2CBF)),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold))),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                _MiniStat(label: 'نقاطك', value: '$playerScore'),
                _MiniStat(label: 'الكمبيوتر', value: '$botScore'),
                _MiniStat(label: 'المستوى', value: botLevel),
                _MiniStat(label: 'الرزمة', value: '$deckCount'),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                    child: Text('سرقاتك / له: $playerSteals / $botSteals',
                        maxLines: 2, style: const TextStyle(fontSize: 10))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OpponentPanel extends StatelessWidget {
  const _OpponentPanel({
    required this.count,
    required this.pile,
    required this.name,
    required this.lastCapture,
    required this.exposed,
    required this.exposedCount,
  });
  final int count;
  final int pile;
  final String name;
  final PlayingCardModel? lastCapture;
  final PlayingCardModel? exposed;
  final int exposedCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.smart_toy, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                  child: Text('$name: $count ورقات • المجموع: $pile',
                      maxLines: 2, style: const TextStyle(fontSize: 12))),
              if (exposed case final card?) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'رزمة المنافس\n${card.rank}${card.suit} · $exposedCount',
                    key: const ValueKey('cards-opponent-exposed'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: card.red ? const Color(0xffb01025) : Colors.black,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (lastCapture case final card?) ...[
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              label: 'آخر ورقة ملمومة: ${card.rank} ${card.suit}',
              excludeSemantics: true,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Flexible(
                    child: Text(
                      'آخر ورقة ملمومة',
                      style: TextStyle(
                        color: AppColors.primaryDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xfff7f8fc),
                      border: Border.all(color: const Color(0xffcbcede)),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '${card.rank}${card.suit}',
                        key: const ValueKey('cards-last-capture-face'),
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          color:
                              card.red ? const Color(0xffb01025) : Colors.black,
                          fontWeight: FontWeight.w900,
                          fontSize: 21,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 5),
        decoration: BoxDecoration(
            color: AppColors.primary.withOpacity(0.08),
            borderRadius: BorderRadius.circular(12)),
        child: Column(
          children: [
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontWeight: FontWeight.w900, color: AppColors.primaryDark)),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          ],
        ),
      ),
    );
  }
}

/// A single-row hand that never wraps outside its hit-test area.
class PlayingCardHand extends StatelessWidget {
  const PlayingCardHand(
      {super.key,
      required this.cards,
      required this.onSelected,
      this.enabled = true,
      this.highlightFor});

  final List<PlayingCardModel> cards;
  final ValueChanged<int> onSelected;
  final bool enabled;
  final bool Function(PlayingCardModel card)? highlightFor;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < cards.length; i++)
            Padding(
              padding: EdgeInsets.only(right: i == cards.length - 1 ? 0 : 8),
              child: InkWell(
                key: ValueKey('playing-hand-$i'),
                borderRadius: BorderRadius.circular(12),
                onTap: enabled ? () => onSelected(i) : null,
                child: Opacity(
                  opacity: enabled ? 1 : .5,
                  child: PlayingCardView(
                      card: cards[i],
                      highlight: highlightFor?.call(cards[i]) ?? false),
                ),
              ),
            ),
        ]),
      );
}

class PlayingCardView extends StatelessWidget {
  const PlayingCardView(
      {super.key,
      required this.card,
      this.compact = false,
      this.highlight = false});

  final PlayingCardModel card;
  final bool compact;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scale = max(1.0, MediaQuery.textScalerOf(context).scale(1));
    final mainColor =
        card.red ? const Color(0xFFB01025) : const Color(0xFF111827);
    final rankSize = compact ? 24.0 : 30.0;
    final suitSize = compact ? 24.0 : 32.0;
    Widget corner(Key key) =>
        Row(key: key, mainAxisSize: MainAxisSize.min, children: [
          Text(card.rank,
              maxLines: 1,
              style: TextStyle(
                  fontSize: compact ? 11 : 12,
                  fontWeight: FontWeight.w900,
                  color: mainColor,
                  height: 1)),
          const SizedBox(width: 2),
          CardSuitGlyph(
            suit: card.suit,
            size: (compact ? 11 : 12) * scale,
            color: mainColor,
          ),
        ]);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: (compact ? 64.0 : 72.0) * scale,
      height: (compact ? 100.0 : 112.0) * scale,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: highlight ? AppColors.accent : mainColor.withOpacity(.25),
            width: highlight ? 3 : 1.4),
        boxShadow: [
          BoxShadow(
              color: highlight
                  ? AppColors.accent.withOpacity(.45)
                  : Colors.black26,
              blurRadius: highlight ? 10 : 7,
              offset: const Offset(0, 3))
        ],
      ),
      child: Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(children: [
            Positioned(
                top: 5,
                left: 5,
                child: corner(const ValueKey('card-top-corner'))),
            Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(card.rank,
                  key: const ValueKey('card-main-rank'),
                  maxLines: 1,
                  style: TextStyle(
                      fontSize: rankSize,
                      fontWeight: FontWeight.w900,
                      color: mainColor,
                      height: .95)),
              const SizedBox(height: 3),
              CardSuitGlyph(
                key: const ValueKey('card-main-suit'),
                suit: card.suit,
                size: suitSize * scale,
                color: mainColor,
                announce: true,
              ),
              const SizedBox(height: 2),
              Text('${card.scoreValue}',
                  style: TextStyle(
                      fontSize: compact ? 8 : 9,
                      fontWeight: FontWeight.bold,
                      color: AppColors.muted,
                      height: 1)),
            ])),
            Positioned(
                bottom: 5,
                right: 5,
                child: Transform.rotate(
                    angle: pi,
                    child: corner(const ValueKey('card-bottom-corner')))),
          ])),
    );
  }
}
