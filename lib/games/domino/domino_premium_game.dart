import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/app_settings.dart';
import '../../core/audio_feedback.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import '../../design/browser_art.dart';
import 'domino_four_player_game.dart';
import 'domino_starting_player.dart';
import 'domino_tile_view.dart';

export 'domino_tile_view.dart';

class DominoGameScreen extends StatefulWidget {
  const DominoGameScreen({super.key, this.networkCore});
  final LocalNetworkCore? networkCore;
  @override
  State<DominoGameScreen> createState() => _DominoGameScreenState();
}

class _DominoGameScreenState extends State<DominoGameScreen> {
  final settings = AppSettingsController.instance;
  final random = Random();
  StreamSubscription<NetworkMessage>? networkSubscription;
  Timer? _botTimer;
  Timer? _networkStartupTimer;
  bool _networkRoundReady = false;
  late final bool _browserMatch;
  int _browserRevision = 0;
  late int _lastTableColor;
  bool? _roundHostWinner;
  int _roundPoints = 0;
  bool _roundBlocked = false;
  static const _syncingRound = 'جارٍ مزامنة الجولة مع اللاعب الآخر…';
  int roundSeed = 0;
  List<DominoTile> stock = <DominoTile>[];
  List<DominoTile> player = <DominoTile>[];
  List<DominoTile> bot = <DominoTile>[];
  List<DominoTile> board = <DominoTile>[];
  DominoTile? lastPlayedTile;
  bool playerTurn = true;
  bool roundFinished = false;
  int playerScore = 0;
  int botScore = 0;
  int roundNumber = 1;
  String message = 'دورك: اختر قطعة مناسبة';

  bool get isNetworkGame => widget.networkCore != null;
  bool get isHost => widget.networkCore?.state.mode == LocalNetworkMode.host;
  bool get _localIsPlayer => !isNetworkGame || isHost;
  bool get _roundReady => !isNetworkGame || _networkRoundReady;
  bool get isLocalTurn => _roundReady && (_localIsPlayer == playerTurn);
  List<DominoTile> get localHand => isNetworkGame && !isHost ? bot : player;
  List<DominoTile> get remoteHand => isNetworkGame && !isHost ? player : bot;

  String get localPlayerId {
    final players = widget.networkCore?.state.players ?? const <LocalPlayer>[];
    final own = players.where((p) => p.isHost == isHost);
    return own.isNotEmpty ? own.first.id : (isHost ? 'host' : 'client');
  }

  String get opponentName {
    if (!isNetworkGame) return 'الروبوت';
    final players = widget.networkCore?.state.players ?? const <LocalPlayer>[];
    final other = players.where((p) => p.isHost != isHost);
    return other.isNotEmpty ? other.first.name : 'اللاعب الآخر';
  }

  @override
  void initState() {
    super.initState();
    networkSubscription =
        widget.networkCore?.messages.listen(_handleNetworkMessage);
    _browserMatch = isHost && widget.networkCore!.hasLocalBrowserGuest;
    if (_browserMatch) {
      _networkRoundReady = true;
      _lastTableColor = settings.tableColorIndex;
      settings.addListener(_refreshTableArt);
    }
    if (!isNetworkGame || isHost) startRound(resetScore: true);
    if (_browserMatch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _publishBrowserState(advance: false);
      });
    } else if (isNetworkGame && isHost) {
      _networkStartupTimer =
          Timer(const Duration(milliseconds: 250), _sendRoundStart);
    } else if (isNetworkGame) {
      message = _syncingRound;
      _networkStartupTimer =
          Timer(const Duration(milliseconds: 300), _requestRoundState);
    }
  }

  void _refreshTableArt() {
    if (_lastTableColor == settings.tableColorIndex) return;
    _lastTableColor = settings.tableColorIndex;
    _publishBrowserState(advance: false);
  }

  @override
  void dispose() {
    if (_browserMatch) settings.removeListener(_refreshTableArt);
    _botTimer?.cancel();
    _networkStartupTimer?.cancel();
    networkSubscription?.cancel();
    super.dispose();
  }

  void startRound({bool resetScore = false, int? seed, int? round}) {
    _botTimer?.cancel();
    _botTimer = null;
    final tiles = <DominoTile>[];
    for (int a = 0; a <= 6; a++) {
      for (int b = a; b <= 6; b++) {
        tiles.add(DominoTile(a, b));
      }
    }
    roundSeed = seed ?? random.nextInt(1 << 31);
    tiles.shuffle(Random(roundSeed));
    player = tiles.take(7).toList();
    bot = tiles.skip(7).take(7).toList();
    stock = tiles.skip(14).toList();
    board = <DominoTile>[];
    lastPlayedTile = null;
    playerTurn = selectDominoStartingPlayer(<List<(int, int)>>[
          player.map((t) => (t.left, t.right)).toList(growable: false),
          bot.map((t) => (t.left, t.right)).toList(growable: false),
        ]) ==
        0;
    roundFinished = false;
    _roundHostWinner = null;
    _roundPoints = 0;
    _roundBlocked = false;
    if (resetScore) {
      playerScore = 0;
      botScore = 0;
    }
    roundNumber = round ?? (resetScore ? 1 : roundNumber);
    message = isNetworkGame
        ? (_roundReady ? _networkTurnMessage : _syncingRound)
        : (playerTurn
            ? 'الجولة $roundNumber: دورك، اختر قطعة مناسبة'
            : 'الجولة $roundNumber: الكمبيوتر يبدأ...');
    setState(() {});
    _publishBrowserState();
    if (!isNetworkGame && !playerTurn) {
      _scheduleBotMove(const Duration(milliseconds: 500));
    }
  }

  String get _networkTurnMessage => isLocalTurn
      ? 'الجولة $roundNumber: دورك'
      : 'الجولة $roundNumber: بانتظار اللاعب الآخر';

  void _requestRoundState() {
    if (!mounted || !isNetworkGame) return;
    widget.networkCore!.sendMove(
      <String, dynamic>{'game': 'domino', 'action': 'stateRequest'},
      senderId: localPlayerId,
    );
  }

  void _sendRoundStart() {
    if (!mounted || !isNetworkGame || !isHost || _browserMatch) return;
    _networkStartupTimer?.cancel();
    widget.networkCore!.sendMove(<String, dynamic>{
      'game': 'domino',
      'action': 'start',
      'seed': roundSeed,
      'round': roundNumber,
    }, senderId: localPlayerId);
  }

  void _sendDominoAction(String action, {DominoTile? tile}) {
    if (!isNetworkGame || _browserMatch) return;
    widget.networkCore!.sendMove(<String, dynamic>{
      'game': 'domino',
      'action': action,
      if (tile != null) 'left': tile.left,
      if (tile != null) 'right': tile.right,
    }, senderId: localPlayerId);
  }

  // This snapshot is for the authenticated browser seat, never the LAN
  // broadcast. Neither the deal seed nor the host hand/stock order is shared.
  void _publishBrowserState({bool advance = true}) {
    if (!_browserMatch) return;
    if (advance) _browserRevision++;
    final guestCanPlay = bot.any(canPlay);
    widget.networkCore!.publishLocalBrowserState(<String, dynamic>{
      'action': 'browser_domino_state',
      'felt': feltColors().map(browserRgb).toList(growable: false),
      'revision': _browserRevision,
      'round': roundNumber,
      'board': board.map((tile) => [tile.left, tile.right]).toList(),
      'rack': bot
          .map((tile) => {
                'left': tile.left,
                'right': tile.right,
                'playable': canPlay(tile),
              })
          .toList(),
      'hostCount': player.length,
      'stockCount': stock.length,
      'hostScore': playerScore,
      'guestScore': botScore,
      'guestTurn': !playerTurn && !roundFinished,
      'canDraw': !playerTurn && !roundFinished && stock.isNotEmpty,
      'canPass':
          !playerTurn && !roundFinished && stock.isEmpty && !guestCanPlay,
      'finished': roundFinished,
      'outcome': !roundFinished
          ? null
          : _roundHostWinner == null
              ? 'tie'
              : _roundHostWinner!
                  ? 'loss'
                  : 'win',
      'points': _roundPoints,
      'blocked': _roundBlocked,
    });
  }

  void _handleNetworkMessage(NetworkMessage msg) {
    if (!mounted ||
        msg.type != NetworkMessageType.move ||
        msg.senderId == localPlayerId ||
        msg.payload['game'] != 'domino') {
      return;
    }
    final payload = msg.payload;
    var action = payload['action']?.toString();
    if (_browserMatch) {
      if (!widget.networkCore!.isLocalBrowserPlayer(msg.senderId)) return;
      if (action == 'browser_domino_ready') {
        _publishBrowserState(advance: false);
        return;
      }
      if (payload['revision'] != _browserRevision ||
          !_roundReady ||
          roundFinished ||
          isLocalTurn) {
        _publishBrowserState(advance: false);
        return;
      }
      switch (action) {
        case 'browser_domino_play':
          action = 'play';
          break;
        case 'browser_domino_draw':
          if (stock.isEmpty) {
            _publishBrowserState(advance: false);
            return;
          }
          action = 'draw';
          break;
        case 'browser_domino_pass':
          if (stock.isNotEmpty || remoteHand.any(canPlay)) {
            _publishBrowserState(advance: false);
            return;
          }
          action = 'pass';
          break;
        default:
          return;
      }
    }
    if (action == 'stateRequest') {
      if (!isHost) return;
      // The request means the guest is actually listening. Send the shared
      // seed before enabling moves on this ordered connection.
      _sendRoundStart();
      if (!_networkRoundReady) {
        setState(() {
          _networkRoundReady = true;
          message = _networkTurnMessage;
        });
      }
      return;
    }
    if (action == 'start') {
      if (isHost) return;
      final seed = payload['seed'];
      final round = payload['round'];
      if (seed is! int || seed < 0 || round is! int || round < 1) return;
      if (_networkRoundReady && seed == roundSeed && round == roundNumber) {
        return;
      }
      if (!_networkRoundReady) {
        _networkStartupTimer?.cancel();
        // Confirm that the initial seed reached our subscribed screen before
        // making an opening move. An older host treats this as a normal request.
        _requestRoundState();
        _networkRoundReady = true;
      }
      startRound(resetScore: round == 1, seed: seed, round: round);
      return;
    }
    if (!_roundReady || roundFinished || isLocalTurn) return;
    if (action == 'play') {
      final left = payload['left'];
      final right = payload['right'];
      if (left is! int ||
          right is! int ||
          left < 0 ||
          right < left ||
          right > 6) {
        _publishBrowserState(advance: false);
        return;
      }
      final tile = DominoTile(left, right);
      final hand = isHost ? bot : player;
      final index =
          hand.indexWhere((t) => t.left == tile.left && t.right == tile.right);
      if (index < 0 || !canPlay(hand[index])) {
        _publishBrowserState(advance: false);
        return;
      }
      placeTile(hand[index], hand);
      GameFeedback.move(GameAudioTheme.domino);
      if (hand.isEmpty) {
        finishRound(playerWon: !isHost, reason: 'اللاعب الآخر أنهى كل قطعه');
        return;
      }
      if (isBlocked) {
        finishBlockedRound();
        return;
      }
      playerTurn = !playerTurn;
    } else if (action == 'draw' && stock.isNotEmpty) {
      remoteHand.add(stock.removeLast());
      GameFeedback.tap(GameAudioTheme.domino);
      if (isBlocked) {
        finishBlockedRound();
        return;
      }
    } else if (action == 'pass') {
      GameFeedback.tap(GameAudioTheme.domino);
      if (isBlocked) {
        finishBlockedRound();
        return;
      }
      playerTurn = !playerTurn;
    }
    message = isLocalTurn ? 'دورك: اختر قطعة مناسبة' : 'بانتظار اللاعب الآخر';
    setState(() {});
    _publishBrowserState();
  }

  int? get leftEnd => board.isEmpty ? null : board.first.left;
  int? get rightEnd => board.isEmpty ? null : board.last.right;

  List<DominoTile> get sortedPlayerHand {
    final list = List<DominoTile>.from(localHand);
    list.sort((a, b) {
      final ap = canPlay(a) ? 0 : 1;
      final bp = canPlay(b) ? 0 : 1;
      if (ap != bp) return ap.compareTo(bp);
      return b.total.compareTo(a.total);
    });
    return list;
  }

  int pipsOf(List<DominoTile> hand) =>
      hand.fold(0, (sum, tile) => sum + tile.total);
  bool canPlay(DominoTile tile) =>
      board.isEmpty || tile.matches(leftEnd!) || tile.matches(rightEnd!);
  bool get isBlocked =>
      board.isNotEmpty &&
      stock.isEmpty &&
      !player.any(canPlay) &&
      !bot.any(canPlay);

  void playPlayerTile(DominoTile tile) {
    if (!isLocalTurn || roundFinished) return;
    if (!canPlay(tile)) {
      GameFeedback.error(GameAudioTheme.domino);
      setState(
          () => message = 'هذه القطعة لا تناسب الطرفين: $leftEnd أو $rightEnd');
      return;
    }
    GameFeedback.move(GameAudioTheme.domino);
    placeTile(tile, localHand);
    _sendDominoAction('play', tile: tile);
    if (localHand.isEmpty) {
      finishRound(playerWon: isHost || !isNetworkGame, reason: 'أنهيت كل قطعك');
      return;
    }
    if (isBlocked) {
      finishBlockedRound();
      return;
    }
    playerTurn = !playerTurn;
    message = isNetworkGame ? 'بانتظار اللاعب الآخر' : 'الكمبيوتر يفكر...';
    setState(() {});
    _publishBrowserState();
    if (!isNetworkGame) _scheduleBotMove(const Duration(milliseconds: 550));
  }

  void drawTile() {
    if (!isLocalTurn || roundFinished) return;
    if (stock.isEmpty) {
      GameFeedback.error(GameAudioTheme.domino);
      setState(() => message = 'لا توجد قطع للسحب. مرر إذا لا تملك حركة');
      return;
    }
    GameFeedback.tap(GameAudioTheme.domino);
    localHand.add(stock.removeLast());
    _sendDominoAction('draw');
    if (isBlocked) {
      finishBlockedRound();
      return;
    }
    message = localHand.any(canPlay)
        ? 'سحبت قطعة. لديك حركة متاحة'
        : 'سحبت قطعة، ولا توجد حركة مناسبة بعد';
    setState(() {});
    _publishBrowserState();
  }

  void passTurn() {
    if (!isLocalTurn || roundFinished) return;
    if (localHand.any(canPlay)) {
      GameFeedback.error(GameAudioTheme.domino);
      setState(() => message = 'لديك قطعة مناسبة، لا يمكنك التمرير');
      return;
    }
    if (stock.isNotEmpty) {
      GameFeedback.error(GameAudioTheme.domino);
      setState(() => message = 'يجب السحب أولًا ما دامت هناك قطع في السحب');
      return;
    }
    GameFeedback.tap(GameAudioTheme.domino);
    _sendDominoAction('pass');
    if (isBlocked) {
      finishBlockedRound();
      return;
    }
    playerTurn = !playerTurn;
    message = isNetworkGame
        ? 'مررت الدور. بانتظار اللاعب الآخر'
        : 'مررت الدور. الكمبيوتر يلعب...';
    setState(() {});
    _publishBrowserState();
    if (!isNetworkGame) _scheduleBotMove(const Duration(milliseconds: 450));
  }

  void _scheduleBotMove(Duration delay) {
    _botTimer?.cancel();
    _botTimer = Timer(delay, () {
      _botTimer = null;
      if (mounted && !isNetworkGame && !roundFinished && !playerTurn) {
        botMove();
      }
    });
  }

  void botMove() {
    if (roundFinished || playerTurn || isNetworkGame) return;
    var playable = bot.where(canPlay).toList();
    while (playable.isEmpty && stock.isNotEmpty) {
      bot.add(stock.removeLast());
      GameFeedback.tap(GameAudioTheme.domino);
      playable = bot.where(canPlay).toList();
    }
    if (playable.isEmpty) {
      if (isBlocked) {
        finishBlockedRound();
        return;
      }
      message = 'الكمبيوتر مرر الدور. دورك';
      playerTurn = true;
      setState(() {});
      return;
    }
    final chosen = chooseBotTile(playable);
    placeTile(chosen, bot);
    GameFeedback.move(GameAudioTheme.domino);
    if (bot.isEmpty) {
      finishRound(playerWon: false, reason: 'الكمبيوتر أنهى كل قطعه');
      return;
    }
    if (isBlocked) {
      finishBlockedRound();
      return;
    }
    playerTurn = true;
    message = 'دورك: اختر قطعة مناسبة';
    setState(() {});
  }

  DominoTile chooseBotTile(List<DominoTile> playable) {
    switch (settings.botDifficultyFor('domino')) {
      case BotDifficulty.easy:
        return playable[random.nextInt(playable.length)];
      case BotDifficulty.normal:
        playable.sort((a, b) => b.total.compareTo(a.total));
        return playable.first;
      case BotDifficulty.hard:
        playable.sort((a, b) => scoreHardMove(b).compareTo(scoreHardMove(a)));
        return playable.first;
    }
  }

  int scoreHardMove(DominoTile tile) {
    if (board.isEmpty) return tile.total + (tile.isDouble ? 5 : 0);
    final scores = <int>[];
    if (tile.matches(leftEnd!)) {
      final newLeft = tile.right == leftEnd ? tile.left : tile.right;
      scores.add(scoreEndsAfterMove(tile, newLeft, rightEnd!));
    }
    if (tile.matches(rightEnd!)) {
      final newRight = tile.left == rightEnd ? tile.right : tile.left;
      scores.add(scoreEndsAfterMove(tile, leftEnd!, newRight));
    }
    return scores.isEmpty ? tile.total : scores.reduce(max);
  }

  int scoreEndsAfterMove(DominoTile tile, int newLeft, int newRight) {
    final botFuture = bot
        .where((c) => c != tile && (c.matches(newLeft) || c.matches(newRight)))
        .length;
    final playerOptions =
        player.where((c) => c.matches(newLeft) || c.matches(newRight)).length;
    return tile.total +
        (tile.isDouble ? 4 : 0) +
        (botFuture * 3) -
        (playerOptions * 2);
  }

  void finishRound({required bool playerWon, required String reason}) {
    final points = playerWon ? pipsOf(bot) : pipsOf(player);
    _recordWin(playerWon, points);
    final outcome = playerWon == _localIsPlayer
        ? 'فزت بالجولة وربحت $points نقطة'
        : '$opponentName ربح $points نقطة';
    message = '$reason. $outcome';
    roundFinished = true;
    setState(() {});
    _publishBrowserState();
  }

  void _recordWin(bool playerWon, int points) {
    _roundHostWinner = playerWon;
    _roundPoints = points;
    if (playerWon) {
      playerScore += points;
    } else {
      botScore += points;
    }
    if (playerWon == _localIsPlayer) {
      GameFeedback.win(GameAudioTheme.domino);
    } else {
      GameFeedback.lose(GameAudioTheme.domino);
    }
  }

  void finishBlockedRound() {
    final playerPips = pipsOf(player);
    final botPips = pipsOf(bot);
    roundFinished = true;
    _roundBlocked = true;
    if (playerPips == botPips) {
      message = 'اللعبة مغلقة وتعادل بالنقاط';
      GameFeedback.tap(GameAudioTheme.domino);
    } else {
      final playerWon = playerPips < botPips;
      final points = (playerPips - botPips).abs();
      _recordWin(playerWon, points);
      message = playerWon == _localIsPlayer
          ? 'اللعبة مغلقة. قطعك أقل، فزت بـ $points نقطة'
          : 'اللعبة مغلقة. $opponentName قطعه أقل وربح $points نقطة';
    }
    setState(() {});
    _publishBrowserState();
  }

  void _resetMatch() {
    if (isNetworkGame && !isHost) return;
    startRound(resetScore: true);
    if (isNetworkGame) _sendRoundStart();
  }

  void nextRound() {
    if (isNetworkGame && !isHost) {
      setState(() => message =
          'انتظر ${widget.networkCore?.hostPlayerName ?? 'الداعي'} لبدء الجولة الجديدة');
      return;
    }
    GameFeedback.tap(GameAudioTheme.domino);
    roundNumber++;
    startRound();
    if (isNetworkGame) _sendRoundStart();
  }

  void placeTile(DominoTile tile, List<DominoTile> hand) {
    hand.remove(tile);
    if (board.isEmpty) {
      board.add(tile);
      lastPlayedTile = tile;
      return;
    }
    DominoTile placed = tile;
    if (tile.right == leftEnd) {
      board.insert(0, tile);
    } else if (tile.left == leftEnd) {
      placed = tile.flipped();
      board.insert(0, placed);
    } else if (tile.left == rightEnd) {
      board.add(tile);
    } else if (tile.right == rightEnd) {
      placed = tile.flipped();
      board.add(placed);
    }
    lastPlayedTile = placed;
  }

  List<Color> feltColors() {
    switch (settings.tableColorIndex) {
      case 1:
        return const <Color>[Color(0xFF4F2F17), Color(0xFF79502A)];
      case 2:
        return const <Color>[Color(0xFF083A66), Color(0xFF0D6FA6)];
      case 3:
        return const <Color>[Color(0xFF202733), Color(0xFF3A4655)];
      default:
        return const <Color>[Color(0xFF004D3A), Color(0xFF08745A)];
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        final playableCount = localHand.where(canPlay).length;
        return Scaffold(
          backgroundColor: const Color(0xFF11241F),
          appBar: AppBar(
            backgroundColor: const Color(0xFF142D25),
            foregroundColor: Colors.white,
            title: const Text('الدومينو'),
            actions: <Widget>[
              if (!isNetworkGame)
                IconButton(
                  tooltip: '4 لاعبين محليًا',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const DominoFourPlayerScreen()),
                  ),
                  icon: const Icon(Icons.groups_rounded),
                ),
              IconButton(
                tooltip: 'إعادة المباراة',
                onPressed: _roundReady && _localIsPlayer ? _resetMatch : null,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[Color(0xFF18372E), Color(0xFF0E211C)],
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final summary = _ScoreHeader(
                    opponentName: opponentName,
                    playerScore: _localIsPlayer ? playerScore : botScore,
                    opponentScore: _localIsPlayer ? botScore : playerScore,
                    opponentTiles: remoteHand.length,
                    roundNumber: roundNumber,
                    message: message,
                    isLocalTurn: isLocalTurn,
                  );
                  final table = Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                    child: _PremiumBoard(
                      board: board,
                      lastPlayedTile: lastPlayedTile,
                      stockCount: stock.length,
                      leftEnd: leftEnd,
                      rightEnd: rightEnd,
                      feltColors: feltColors(),
                      onDraw: isLocalTurn && !roundFinished && stock.isNotEmpty
                          ? drawTile
                          : null,
                      handCanMatchLeft: isLocalTurn &&
                          !roundFinished &&
                          leftEnd != null &&
                          localHand.any((tile) => tile.matches(leftEnd!)),
                      handCanMatchRight: isLocalTurn &&
                          !roundFinished &&
                          rightEnd != null &&
                          localHand.any((tile) => tile.matches(rightEnd!)),
                    ),
                  );
                  final actions = Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: _ActionStrip(
                      stockCount: stock.length,
                      playableCount: playableCount,
                      roundFinished: roundFinished,
                      synchronized: _roundReady,
                      playerTurn: isLocalTurn,
                      onDraw: drawTile,
                      onPass: passTurn,
                      onNextRound: nextRound,
                    ),
                  );
                  final hand = _PlayerHand(
                    tiles: sortedPlayerHand,
                    playerTurn: isLocalTurn,
                    roundFinished: roundFinished,
                    canPlay: canPlay,
                    onPlay: playPlayerTile,
                  );
                  if (constraints.maxWidth >= 540 &&
                      constraints.maxHeight < 500) {
                    return Row(children: [
                      Expanded(flex: 6, child: table),
                      SizedBox(
                        width: 260,
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                  child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: SizedBox(
                                          width: 260, child: summary))),
                              actions,
                              hand,
                            ]),
                      ),
                    ]);
                  }
                  return Column(children: [
                    summary,
                    Expanded(child: table),
                    actions,
                    const SizedBox(height: 5),
                    hand,
                    const SizedBox(height: 8),
                  ]);
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScoreHeader extends StatelessWidget {
  const _ScoreHeader({
    required this.opponentName,
    required this.playerScore,
    required this.opponentScore,
    required this.opponentTiles,
    required this.roundNumber,
    required this.message,
    required this.isLocalTurn,
  });
  final String opponentName;
  final int playerScore;
  final int opponentScore;
  final int opponentTiles;
  final int roundNumber;
  final String message;
  final bool isLocalTurn;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 3),
      child: Column(children: <Widget>[
        Row(children: <Widget>[
          Expanded(
            child: _PlayerSummary(
              name: opponentName,
              score: opponentScore,
              tiles: opponentTiles,
              emphasized: !isLocalTurn,
            ),
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0x24FFFFFF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x32FFFFFF)),
            ),
            child: Column(children: <Widget>[
              const Icon(Icons.casino_rounded,
                  color: Color(0xFFFFD98B), size: 20),
              Text('جولة $roundNumber',
                  style: const TextStyle(color: Colors.white70, fontSize: 10)),
            ]),
          ),
          Expanded(
            child: _PlayerSummary(
              name: 'أنت',
              score: playerScore,
              emphasized: isLocalTurn,
            ),
          ),
        ]),
        const SizedBox(height: 7),
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color:
                isLocalTurn ? const Color(0x3319D3A2) : const Color(0x22FFFFFF),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isLocalTurn
                  ? const Color(0x6634D399)
                  : const Color(0x22FFFFFF),
            ),
          ),
          child: Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
          ),
        ),
      ]),
    );
  }
}

class _PlayerSummary extends StatelessWidget {
  const _PlayerSummary({
    required this.name,
    required this.score,
    this.tiles,
    required this.emphasized,
  });
  final String name;
  final int score;
  final int? tiles;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: emphasized ? const Color(0x25FFD98B) : const Color(0x12FFFFFF),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: emphasized ? const Color(0x77FFD98B) : const Color(0x20FFFFFF),
        ),
      ),
      child: Column(children: <Widget>[
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style:
              const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          '$score',
          style: const TextStyle(
              color: Color(0xFFFFE0A3),
              fontSize: 23,
              fontWeight: FontWeight.w900),
        ),
        if (tiles != null)
          Text('$tiles قطع',
              style: const TextStyle(color: Colors.white54, fontSize: 10)),
      ]),
    );
  }
}

class _PremiumBoard extends StatelessWidget {
  const _PremiumBoard({
    required this.board,
    required this.lastPlayedTile,
    required this.stockCount,
    required this.leftEnd,
    required this.rightEnd,
    required this.feltColors,
    required this.onDraw,
    required this.handCanMatchLeft,
    required this.handCanMatchRight,
  });
  final bool handCanMatchLeft, handCanMatchRight;
  final List<DominoTile> board;
  final DominoTile? lastPlayedTile;
  final int stockCount;
  final int? leftEnd;
  final int? rightEnd;
  final List<Color> feltColors;
  final VoidCallback? onDraw;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFF507267),
            Color(0xFF203A31),
            Color(0xFF567E70)
          ],
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: const <BoxShadow>[
          BoxShadow(
              color: Color(0x99000000), blurRadius: 20, offset: Offset(0, 8)),
        ],
      ),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: feltColors,
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x5532D6A0), width: 1.5),
          boxShadow: const <BoxShadow>[
            BoxShadow(
                color: Color(0x77000000), blurRadius: 16, spreadRadius: 1),
          ],
        ),
        child: Column(children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              textDirection: TextDirection.ltr,
              children: [
                Expanded(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: _EndBadge(
                            label: 'الطرف الأيسر',
                            value: leftEnd,
                            matched: handCanMatchLeft))),
                Tooltip(
                  message: 'مخزون السحب: $stockCount',
                  child: Semantics(
                    button: onDraw != null,
                    label: 'مخزون السحب',
                    child: InkWell(
                      onTap: onDraw,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 5),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.layers_rounded,
                              color: Color(0xFFFFE1A8), size: 15),
                          const SizedBox(width: 4),
                          Text('$stockCount',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900)),
                        ]),
                      ),
                    ),
                  ),
                ),
                Expanded(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: _EndBadge(
                            label: 'الطرف الأيمن',
                            value: rightEnd,
                            matched: handCanMatchRight))),
              ],
            ),
          ),
          Expanded(
            child: board.isEmpty
                ? const Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.casino_outlined,
                              color: Colors.white38, size: 46),
                          SizedBox(height: 8),
                          Text(
                            'ابدأ بأي قطعة من يدك',
                            style: TextStyle(
                                color: Colors.white70,
                                fontSize: 16,
                                fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                    ),
                  )
                : _GeometricDominoChain(
                    board: board, lastPlayedTile: lastPlayedTile),
          ),
        ]),
      ),
    );
  }
}

class _DominoPlacement {
  const _DominoPlacement({
    required this.tile,
    required this.center,
    required this.horizontal,
    required this.visualTile,
    required this.scale,
    required this.index,
  });
  final DominoTile tile;
  final Offset center;
  final bool horizontal;
  final DominoTile visualTile;
  final double scale;
  final int index;
}

class _ChainLayout {
  const _ChainLayout(this.placements, this.bounds, this.multiplier);
  final List<_DominoPlacement> placements;
  final Rect bounds;
  final double multiplier;
}

class _GeometricDominoChain extends StatelessWidget {
  const _GeometricDominoChain(
      {required this.board, required this.lastPlayedTile});
  final List<DominoTile> board;
  final DominoTile? lastPlayedTile;

  double _progressiveScale(int index, int count) {
    if (count <= 3) return 1;
    final distanceFromEnd = min(index, count - 1 - index);
    return max(.76, 1 - distanceFromEnd * .055);
  }

  _ChainLayout _buildLayout(Size size, double multiplier) {
    const margin = 10.0;
    final maxWidth = max(100.0, size.width - margin * 2);
    final placements = <_DominoPlacement>[];
    var x = 0.0;
    var y = 0.0;
    var direction = 1;
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;

    for (int i = 0; i < board.length; i++) {
      final localScale = _progressiveScale(i, board.length) * multiplier;
      final longSide = 54.0 * localScale;
      final shortSide = 29.0 * localScale;
      final remainingRight = maxWidth - x;
      final remainingLeft = x;
      final shouldTurn = direction > 0
          ? remainingRight < longSide && placements.isNotEmpty
          : remainingLeft < longSide && placements.isNotEmpty;

      late bool horizontal;
      late Offset center;
      late DominoTile visual;

      if (shouldTurn) {
        horizontal = false;
        center = Offset(x, y + longSide / 2);
        visual = board[i];
        y += longSide;
        direction *= -1;
      } else {
        horizontal = true;
        if (direction > 0) {
          center = Offset(x + longSide / 2, y);
          visual = board[i];
          x += longSide;
        } else {
          center = Offset(x - longSide / 2, y);
          visual = board[i].flipped();
          x -= longSide;
        }
      }

      final width = horizontal ? longSide : shortSide;
      final height = horizontal ? shortSide : longSide;
      minX = min(minX, center.dx - width / 2);
      maxX = max(maxX, center.dx + width / 2);
      minY = min(minY, center.dy - height / 2);
      maxY = max(maxY, center.dy + height / 2);
      placements.add(_DominoPlacement(
        tile: board[i],
        center: center,
        horizontal: horizontal,
        visualTile: visual,
        scale: localScale,
        index: i,
      ));
    }

    if (placements.isEmpty) {
      return const _ChainLayout(<_DominoPlacement>[], Rect.zero, 1);
    }
    return _ChainLayout(
      placements,
      Rect.fromLTRB(minX, minY, maxX, maxY),
      multiplier,
    );
  }

  _ChainLayout _fit(Size size) {
    var multiplier = 1.0;
    var layout = _buildLayout(size, multiplier);
    while ((layout.bounds.height > max(0, size.height - 12) ||
            layout.bounds.width > max(0, size.width - 12)) &&
        multiplier > .22) {
      multiplier *= .88;
      layout = _buildLayout(size, multiplier);
    }
    return layout;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final size = Size(constraints.maxWidth, constraints.maxHeight);
      final layout = _fit(size);
      final dx = (size.width - layout.bounds.width) / 2 - layout.bounds.left;
      final dy = (size.height - layout.bounds.height) / 2 - layout.bounds.top;
      final translated = Offset(dx, dy);

      return Stack(
        clipBehavior: Clip.hardEdge,
        children: <Widget>[
          for (final placement in layout.placements)
            Positioned(
              left: placement.center.dx +
                  translated.dx -
                  (placement.horizontal ? 54.0 : 29.0) * placement.scale / 2,
              top: placement.center.dy +
                  translated.dy -
                  (placement.horizontal ? 29.0 : 54.0) * placement.scale / 2,
              child: TweenAnimationBuilder<double>(
                key: ValueKey<String>('${placement.index}-${placement.tile}'),
                duration: const Duration(milliseconds: 230),
                curve: Curves.easeOutBack,
                tween: Tween<double>(
                  begin: placement.tile.toString() == lastPlayedTile?.toString()
                      ? .82
                      : 1,
                  end: 1,
                ),
                builder: (context, entryScale, child) => Transform.scale(
                  scale: entryScale,
                  child: child,
                ),
                child: DominoTileView(
                  tile: placement.visualTile,
                  compact: true,
                  horizontal: placement.horizontal,
                  scale: placement.scale,
                  lastPlayed:
                      placement.tile.toString() == lastPlayedTile?.toString(),
                ),
              ),
            ),
        ],
      );
    });
  }
}

class _EndBadge extends StatelessWidget {
  const _EndBadge(
      {required this.label, required this.value, required this.matched});
  final bool matched;
  final String label;
  final int? value;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xAA102923),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: matched ? const Color(0xFF53EABB) : Colors.white24),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          Text(label, style: const TextStyle(color: Colors.white, fontSize: 9)),
          const SizedBox(width: 5),
          Text(
            value?.toString() ?? '—',
            style: TextStyle(
                color:
                    matched ? const Color(0xFF85FFD4) : const Color(0xFFFFE0A3),
                fontWeight: FontWeight.w900),
          ),
        ]),
      );
}

class _ActionStrip extends StatelessWidget {
  const _ActionStrip({
    required this.stockCount,
    required this.playableCount,
    required this.roundFinished,
    required this.synchronized,
    required this.playerTurn,
    required this.onDraw,
    required this.onPass,
    required this.onNextRound,
  });
  final int stockCount;
  final int playableCount;
  final bool roundFinished;
  final bool synchronized;
  final bool playerTurn;
  final VoidCallback onDraw;
  final VoidCallback onPass;
  final VoidCallback onNextRound;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, constraints) => Row(children: <Widget>[
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0E6F55),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 44),
                ),
                onPressed: !synchronized ||
                        !playerTurn ||
                        roundFinished ||
                        stockCount == 0
                    ? null
                    : onDraw,
                icon: const Icon(Icons.add_circle_outline_rounded, size: 19),
                label: Text('سحب ($stockCount)'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFFD98B),
                  side: const BorderSide(color: Color(0x66FFD98B)),
                  minimumSize: const Size(0, 44),
                ),
                onPressed: !synchronized
                    ? null
                    : (roundFinished
                        ? onNextRound
                        : playerTurn && stockCount == 0 && playableCount == 0
                            ? onPass
                            : null),
                icon: Icon(roundFinished
                    ? Icons.play_arrow_rounded
                    : Icons.skip_next_rounded),
                label: Text(roundFinished ? 'جولة جديدة' : 'تمرير'),
              ),
            ),
            if (constraints.maxWidth >= 285) ...[
              const SizedBox(width: 8),
              Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Text(
                  playerTurn && !roundFinished ? '$playableCount متاحة' : '—',
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
            ],
          ]));
}

class _PlayerHand extends StatelessWidget {
  const _PlayerHand({
    required this.tiles,
    required this.playerTurn,
    required this.roundFinished,
    required this.canPlay,
    required this.onPlay,
  });
  final List<DominoTile> tiles;
  final bool playerTurn;
  final bool roundFinished;
  final bool Function(DominoTile tile) canPlay;
  final void Function(DominoTile tile) onPlay;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(8, 9, 8, 7),
        decoration: const BoxDecoration(
          color: Color(0xFF132A23),
          border: Border(top: BorderSide(color: Color(0x554A7969))),
        ),
        child: SizedBox(
          height: 94,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemCount: tiles.length,
            separatorBuilder: (_, __) => const SizedBox(width: 5),
            itemBuilder: (context, index) {
              final tile = tiles[index];
              final enabled = playerTurn && !roundFinished && canPlay(tile);
              return AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: enabled ? 1 : 0.76,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 180),
                  offset: enabled ? const Offset(0, -0.05) : Offset.zero,
                  child: InkWell(
                    onTap: enabled ? () => onPlay(tile) : null,
                    borderRadius: BorderRadius.circular(12),
                    child: Align(
                        alignment: Alignment.center,
                        child: DominoTileView(tile: tile, playable: enabled)),
                  ),
                ),
              );
            },
          ),
        ),
      );
}
