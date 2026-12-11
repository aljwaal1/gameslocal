import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app_settings.dart';
import '../../core/audio_feedback.dart';
import '../../core/pregame_qr_lobby.dart';
import '../../core/iphone_game_bridge.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import 'xo_iphone_bridge.dart';

enum XoCell { empty, x, o }

class XoGameScreen extends StatefulWidget {
  const XoGameScreen({super.key, this.networkCore, this.iphoneBridgeFactory});

  final LocalNetworkCore? networkCore;
  final IphoneGameBridge Function()? iphoneBridgeFactory;

  @override
  State<XoGameScreen> createState() => _XoGameScreenState();
}

class _XoGameScreenState extends State<XoGameScreen>
    with SingleTickerProviderStateMixin {
  final AppSettingsController settings = AppSettingsController.instance;
  final Random random = Random();
  late final AnimationController lineController = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 350));

  List<XoCell> cells = List<XoCell>.filled(9, XoCell.empty);
  bool xTurn = true;
  bool playVsBot = true;
  bool botThinking = false;
  String message = 'أنت X - دورك';
  List<int> winLine = <int>[];
  int xWins = 0;
  int oWins = 0;
  int draws = 0;
  bool roundCounted = false;
  bool connectionLost = false;

  Timer? _botTimer;
  StreamSubscription<NetworkMessage>? networkSubscription;
  IphoneGameBridge? _iphoneBridge;
  StreamSubscription<List<IphoneWebPlayer>>? _iphonePlayersSub;
  StreamSubscription<IphoneWebEvent>? _iphoneEventsSub;
  List<IphoneWebPlayer> _iphonePlayers = <IphoneWebPlayer>[];
  String _iphoneUrl = '';
  bool _showNetworkQrLobby = true;

  bool get isNetworkGame => widget.networkCore != null;
  bool get isHost => widget.networkCore?.state.mode == LocalNetworkMode.host;
  XoCell get localMark => isHost ? XoCell.x : XoCell.o;

  String get localPlayerId {
    final players = widget.networkCore?.state.players ?? const <LocalPlayer>[];
    final matching = players.where((player) => player.isHost == isHost);
    return matching.isNotEmpty
        ? matching.first.id
        : (isHost ? 'host' : 'client');
  }

  String get _hostId {
    final players = widget.networkCore?.state.players ?? const <LocalPlayer>[];
    final host = players.where((player) => player.isHost);
    return host.isNotEmpty ? host.first.id : 'host';
  }

  String get _opponentId {
    final players = widget.networkCore?.state.players ?? const <LocalPlayer>[];
    final guest = players.where((player) => !player.isHost);
    if (guest.isNotEmpty) return guest.first.id;
    return _iphonePlayers.firstOrNull?.id ?? '';
  }

  String get _turnId => xTurn ? _hostId : _opponentId;

  @override
  void initState() {
    super.initState();
    if (isNetworkGame) {
      playVsBot = false;
      message = isHost ? 'أنت X - دورك' : 'أنت O - بانتظار دور X';
      networkSubscription =
          widget.networkCore!.messages.listen(_handleNetworkMessage);
      if (isHost) _startIphoneBridge();
    }
  }

  Future<void> _startIphoneBridge() async {
    final bridge = widget.iphoneBridgeFactory?.call() ?? createXoIphoneBridge();
    _iphoneBridge = bridge;
    _iphonePlayersSub = bridge.players.stream.listen((players) {
      if (!mounted) return;
      setState(() => _iphonePlayers = players);
      _broadcastWebState();
    });
    _iphoneEventsSub = bridge.events.stream.listen((event) {
      if (event.type == 'move') {
        final index = (event.data['index'] as num?)?.toInt() ?? -1;
        _place(index, XoCell.o, senderId: event.playerId, notify: false);
      } else if (event.type == 'reset' &&
          event.playerId == _opponentId &&
          !connectionLost &&
          roundCounted) {
        _resetBoard(notifyPeer: true);
      }
    });
    try {
      final url = await bridge.start();
      if (mounted) setState(() => _iphoneUrl = url);
      _broadcastWebState();
    } catch (_) {
      if (mounted) setState(() => _iphoneUrl = 'تعذر تشغيل رابط الآيفون');
    }
  }

  @override
  void dispose() {
    _cancelBotMove();
    networkSubscription?.cancel();
    _iphonePlayersSub?.cancel();
    _iphoneEventsSub?.cancel();
    unawaited(_iphoneBridge?.dispose());
    lineController.dispose();
    super.dispose();
  }

  void _handleNetworkMessage(NetworkMessage networkMessage) {
    if (!mounted || networkMessage.senderId == localPlayerId) return;
    if (networkMessage.type == NetworkMessageType.disconnect) {
      _cancelBotMove();
      setState(() {
        connectionLost = true;
        message = 'انقطع اتصال اللاعب الآخر.';
      });
      return;
    }
    if (connectionLost || networkMessage.type != NetworkMessageType.move)
      return;
    final action = networkMessage.payload['action']?.toString();
    if (action == 'reset') {
      _resetBoard(notifyPeer: false);
      return;
    }
    if (action == 'xo_state' && !isHost) {
      final raw = networkMessage.payload['cells'];
      if (raw is! List || raw.length != 9) return;
      final previousLine = winLine.join(',');
      setState(() {
        cells = raw.map((value) {
          final name = value.toString();
          return XoCell.values.firstWhere(
            (cell) => cell.name == name,
            orElse: () => XoCell.empty,
          );
        }).toList();
        xTurn = networkMessage.payload['xTurn'] == true;
        xWins = (networkMessage.payload['xWins'] as num?)?.toInt() ?? xWins;
        oWins = (networkMessage.payload['oWins'] as num?)?.toInt() ?? oWins;
        draws = (networkMessage.payload['draws'] as num?)?.toInt() ?? draws;
        final remoteLine = networkMessage.payload['winLine'];
        winLine = remoteLine is List
            ? remoteLine
                .whereType<int>()
                .where((i) => i >= 0 && i < 9)
                .toSet()
                .toList()
            : <int>[];
        roundCounted = networkMessage.payload['finished'] == true;
        if (!roundCounted || winLine.length != 3) winLine = <int>[];
        message = roundCounted
            ? (winLine.isEmpty
                ? 'تعادل'
                : 'فاز ${cells[winLine.first].name.toUpperCase()}')
            : (xTurn ? 'أنت O - بانتظار دور X' : 'أنت O - دورك');
      });
      if (winLine.isNotEmpty && previousLine != winLine.join(',')) {
        lineController.forward(from: 0);
      } else if (winLine.isEmpty && previousLine.isNotEmpty) {
        lineController.reset();
      }
      return;
    }
    final index = (networkMessage.payload['index'] as num?)?.toInt() ?? -1;
    final mark =
        networkMessage.payload['mark'] == XoCell.x.name ? XoCell.x : XoCell.o;
    if (action == 'place') {
      _place(index, mark, senderId: networkMessage.senderId, notify: false);
    }
  }

  void _resetBoard({required bool notifyPeer}) {
    _cancelBotMove();
    setState(() {
      cells = List<XoCell>.filled(9, XoCell.empty);
      xTurn = true;
      winLine = <int>[];
      lineController.reset();
      roundCounted = false;
      if (!isNetworkGame) connectionLost = false;
      message = isNetworkGame
          ? (isHost ? 'أنت X - دورك' : 'أنت O - بانتظار دور X')
          : (playVsBot ? 'أنت X - دورك' : 'دور X');
    });
    if (notifyPeer && isNetworkGame) {
      widget.networkCore?.sendMove(
        <String, dynamic>{'action': 'reset'},
        senderId: localPlayerId,
      );
    }
    _syncState();
  }

  void reset() => _resetBoard(notifyPeer: true);

  void resetScore() {
    setState(() {
      xWins = 0;
      oWins = 0;
      draws = 0;
    });
    reset();
  }

  void tapCell(int index) {
    final mark = xTurn ? XoCell.x : XoCell.o;
    if (isNetworkGame && mark != localMark) return;
    _place(index, mark, senderId: localPlayerId, notify: true);
  }

  void _place(
    int index,
    XoCell mark, {
    required String senderId,
    required bool notify,
  }) {
    if (connectionLost ||
        index < 0 ||
        index >= cells.length ||
        cells[index] != XoCell.empty ||
        winLine.isNotEmpty ||
        botThinking ||
        roundCounted) return;
    if (playVsBot && !xTurn && senderId != 'bot') return;
    if (mark != (xTurn ? XoCell.x : XoCell.o)) return;
    if (isHost && isNetworkGame && senderId != _turnId) return;

    setState(() => cells[index] = mark);
    GameFeedback.tap(GameAudioTheme.xo);
    if (notify && isNetworkGame) {
      widget.networkCore?.sendMove(
        <String, dynamic>{'action': 'place', 'index': index, 'mark': mark.name},
        senderId: localPlayerId,
      );
    }
    afterMove();
  }

  void afterMove() {
    final winner = findWinner();
    if (winner != null) {
      if (!roundCounted) {
        winner == XoCell.x ? xWins++ : oWins++;
        roundCounted = true;
      }
      setState(() => message = winner == XoCell.x ? 'فاز X' : 'فاز O');
      final bool localWon = isNetworkGame
          ? winner == localMark
          : (!playVsBot || winner == XoCell.x);
      if (localWon) {
        GameFeedback.win(GameAudioTheme.xo);
        lineController.forward(from: 0);
      } else {
        GameFeedback.lose(GameAudioTheme.xo);
        lineController.forward(from: 0);
      }
      _syncState();
      return;
    }
    if (!cells.contains(XoCell.empty)) {
      if (!roundCounted) {
        draws++;
        roundCounted = true;
      }
      setState(() => message = 'تعادل');
      GameFeedback.tap(GameAudioTheme.xo);
      _syncState();
      return;
    }

    xTurn = !xTurn;
    message = isNetworkGame
        ? ((xTurn ? XoCell.x : XoCell.o) == localMark
            ? 'أنت ${localMark.name.toUpperCase()} - دورك'
            : 'دور اللاعب الآخر')
        : (playVsBot
            ? (xTurn ? 'أنت X - دورك' : 'الكمبيوتر يفكر...')
            : (xTurn ? 'دور X' : 'دور O'));
    setState(() {});
    _syncState();
    if (playVsBot && !xTurn) runBot();
  }

  void _syncState() {
    if (!isHost) return;
    _broadcastWebState();
    widget.networkCore?.sendMove(
      <String, dynamic>{
        'action': 'xo_state',
        'cells': cells.map((cell) => cell.name).toList(),
        'xTurn': xTurn,
        'message': message,
        'xWins': xWins,
        'oWins': oWins,
        'draws': draws,
        'winLine': winLine,
        'finished': roundCounted,
      },
      senderId: localPlayerId,
    );
  }

  void _broadcastWebState() {
    _iphoneBridge?.broadcastToPlayers((playerId) => <String, dynamic>{
          'type': 'state',
          'seat': playerId == _opponentId,
          'canReset':
              playerId == _opponentId && roundCounted && !connectionLost,
          'cells': cells
              .map(
                  (cell) => cell == XoCell.empty ? '' : cell.name.toUpperCase())
              .toList(),
          'turnId': _turnId,
          'message': message,
          'xWins': xWins,
          'oWins': oWins,
          'draws': draws,
          'finished': roundCounted,
        });
  }

  void _cancelBotMove() {
    _botTimer?.cancel();
    _botTimer = null;
    botThinking = false;
  }

  void runBot() {
    _cancelBotMove();
    setState(() => botThinking = true);
    _botTimer = Timer(const Duration(milliseconds: 450), () {
      _botTimer = null;
      if (!mounted || !playVsBot || xTurn || roundCounted || connectionLost) {
        return;
      }
      final move = chooseBotMove();
      botThinking = false;
      if (move >= 0) _place(move, XoCell.o, senderId: 'bot', notify: false);
    });
  }

  int chooseBotMove() {
    final empty = <int>[
      for (var i = 0; i < cells.length; i++)
        if (cells[i] == XoCell.empty) i,
    ];
    if (empty.isEmpty) return -1;

    final difficulty = settings.botDifficultyFor('xo');
    if (difficulty == BotDifficulty.easy) {
      return empty[random.nextInt(empty.length)];
    }

    final win = findBestMoveFor(XoCell.o);
    if (win >= 0) return win;
    final block = findBestMoveFor(XoCell.x);
    if (block >= 0) return block;

    if (difficulty == BotDifficulty.hard) {
      if (cells[4] == XoCell.empty) return 4;
      final corners = <int>[0, 2, 6, 8]
          .where((index) => cells[index] == XoCell.empty)
          .toList();
      if (corners.isNotEmpty) return corners[random.nextInt(corners.length)];
    }

    return empty[random.nextInt(empty.length)];
  }

  int findBestMoveFor(XoCell player) {
    for (var i = 0; i < 9; i++) {
      if (cells[i] != XoCell.empty) continue;
      final copy = List<XoCell>.from(cells)..[i] = player;
      if (winnerOf(copy) == player) return i;
    }
    return -1;
  }

  XoCell? findWinner() {
    const lines = <List<int>>[
      <int>[0, 1, 2],
      <int>[3, 4, 5],
      <int>[6, 7, 8],
      <int>[0, 3, 6],
      <int>[1, 4, 7],
      <int>[2, 5, 8],
      <int>[0, 4, 8],
      <int>[2, 4, 6],
    ];
    for (final line in lines) {
      final first = cells[line.first];
      if (first != XoCell.empty &&
          first == cells[line[1]] &&
          first == cells[line[2]]) {
        winLine = line;
        return first;
      }
    }
    return null;
  }

  XoCell? winnerOf(List<XoCell> board) {
    const lines = <List<int>>[
      <int>[0, 1, 2],
      <int>[3, 4, 5],
      <int>[6, 7, 8],
      <int>[0, 3, 6],
      <int>[1, 4, 7],
      <int>[2, 5, 8],
      <int>[0, 4, 8],
      <int>[2, 4, 6],
    ];
    for (final line in lines) {
      final first = board[line.first];
      if (first != XoCell.empty &&
          first == board[line[1]] &&
          first == board[line[2]]) return first;
    }
    return null;
  }

  Future<void> _showBrowserQr() async {
    if (!_iphoneUrl.startsWith('http')) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('اللعب عبر QR'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            QrImageView(
              data: _iphoneUrl,
              size: (MediaQuery.sizeOf(dialogContext).shortestSide * .58)
                  .clamp(120.0, 320.0)
                  .toDouble(),
              backgroundColor: Colors.white,
            ),
            const SizedBox(height: 10),
            SelectableText(_iphoneUrl, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text('المتصلون: ${_iphonePlayers.length}'),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasAndroidGuest =
        widget.networkCore?.state.players.any((player) => !player.isHost) ??
            false;
    if (isNetworkGame && isHost && _showNetworkQrLobby && !hasAndroidGuest) {
      return PregameQrLobby(
        title: 'إكس أو • دعوة لاعب',
        url: _iphoneUrl,
        connectedPlayers: _iphonePlayers.length,
        accent: const Color(0xFF7C3AED),
        onStart: () {
          GameFeedback.tap(GameAudioTheme.xo);
          setState(() => _showNetworkQrLobby = false);
          _broadcastWebState();
        },
      );
    }
    final turn = xTurn ? XoCell.x : XoCell.o;
    final finished = roundCounted || winLine.isNotEmpty;
    final highlight = connectionLost
        ? const Color(0xFFFF9CA8)
        : winLine.isNotEmpty
            ? _xoMint
            : finished
                ? _xoText
                : _xoColor(turn);
    final canPlay = !finished &&
        !connectionLost &&
        !botThinking &&
        (!isNetworkGame || turn == localMark);
    return Scaffold(
      backgroundColor: _xoBackground,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: _xoBackground,
        foregroundColor: Colors.white,
        centerTitle: true,
        title:
            const Text('إكس أو', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: <Widget>[
          if (isHost && isNetworkGame && _iphoneUrl.startsWith('http'))
            IconButton(
                tooltip: 'QR للمتصفح',
                onPressed: _showBrowserQr,
                icon: const Icon(Icons.qr_code_2_rounded)),
          IconButton(
              tooltip: 'جولة جديدة',
              onPressed: reset,
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth > constraints.maxHeight * 1.3;
            final compact =
                constraints.maxHeight < 620 || constraints.maxWidth < 350;
            final pad = compact ? 10.0 : 16.0;
            final panelWidth = (constraints.maxWidth * .41).clamp(140.0, 280.0);
            final panel = _sidePanel(
              compact: compact,
              turn: turn,
              accent: highlight,
              finished: finished,
            );
            final board = Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Container(
                    padding: EdgeInsets.all(compact ? 7 : 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFF111C32),
                      borderRadius: BorderRadius.circular(25),
                      border: Border.all(color: const Color(0xFF354761)),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF18253E), Color(0xFF101829)],
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x80050812),
                          blurRadius: 24,
                          offset: Offset(0, 12),
                        )
                      ],
                    ),
                    child: LayoutBuilder(
                      builder: (context, area) {
                        final side = area.maxWidth;
                        final gap = (side * .028).clamp(4.0, 11.0);
                        final direction = Directionality.of(context);
                        return Stack(
                          children: [
                            GridView.builder(
                              padding: EdgeInsets.zero,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: 9,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: gap,
                                mainAxisSpacing: gap,
                              ),
                              itemBuilder: (context, index) {
                                final value = cells[index];
                                final playable =
                                    canPlay && value == XoCell.empty;
                                return _tile(index, value,
                                    playable: playable,
                                    winning: winLine.contains(index),
                                    compact: compact);
                              },
                            ),
                            if (winLine.isNotEmpty)
                              IgnorePointer(
                                child: AnimatedBuilder(
                                  animation: lineController,
                                  builder: (context, _) => CustomPaint(
                                    size: Size.square(side),
                                    painter: _XoWinLinePainter(
                                      winLine,
                                      MediaQuery.disableAnimationsOf(context)
                                          ? 1
                                          : lineController.value,
                                      gap,
                                      direction,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            );
            return DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(.42, -.63),
                  radius: 1.2,
                  colors: [Color(0xFF1E2140), _xoBackground],
                ),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, 5, pad, pad),
                child: wide
                    ? Row(children: [
                        SizedBox(
                          width: panelWidth,
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(width: panelWidth, child: panel),
                            ),
                          ),
                        ),
                        SizedBox(width: pad),
                        board,
                      ])
                    : Column(children: [
                        panel,
                        SizedBox(height: compact ? 8 : 14),
                        board,
                      ]),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _sidePanel(
      {required bool compact,
      required XoCell turn,
      required Color accent,
      required bool finished}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding:
              EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 8 : 11),
          decoration: BoxDecoration(
            color: const Color(0xFF172139),
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: accent.withAlpha(105)),
          ),
          child: Row(children: [
            Container(
              width: 29,
              height: 29,
              decoration: BoxDecoration(
                color: accent.withAlpha(30),
                shape: BoxShape.circle,
              ),
              child: Icon(
                connectionLost
                    ? Icons.link_off_rounded
                    : winLine.isNotEmpty
                        ? Icons.emoji_events_rounded
                        : finished
                            ? Icons.balance_rounded
                            : turn == XoCell.x
                                ? Icons.close_rounded
                                : Icons.circle_outlined,
                color: accent,
                size: 19,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: accent,
                    fontSize: compact ? 15 : 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
          ]),
        ),
        SizedBox(height: compact ? 6 : 10),
        if (!isNetworkGame)
          Row(children: [
            Expanded(
                child: _modeButton(
              label: 'ضد صديق',
              icon: Icons.people_alt_rounded,
              bot: false,
            )),
            const SizedBox(width: 6),
            Expanded(
                child: _modeButton(
              label: 'ضد الكمبيوتر',
              icon: Icons.smart_toy_rounded,
              bot: true,
            )),
          ])
        else
          Text(
            isHost ? 'أنت X • اللعب عبر الشبكة' : 'أنت O • اللعب عبر الشبكة',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: _xoColor(localMark), fontWeight: FontWeight.w700),
          ),
        SizedBox(height: compact ? 7 : 11),
        Row(children: [
          Expanded(
              child: _ScorePill(
            label: 'X',
            value: xWins,
            color: _xoColor(XoCell.x),
            active: turn == XoCell.x && !finished && !connectionLost,
          )),
          const SizedBox(width: 6),
          Expanded(
              child: _ScorePill(
            label: 'تعادل',
            value: draws,
            color: _xoText,
            active: finished && winLine.isEmpty,
          )),
          const SizedBox(width: 6),
          Expanded(
              child: _ScorePill(
            label: 'O',
            value: oWins,
            color: _xoColor(XoCell.o),
            active: turn == XoCell.o && !finished && !connectionLost,
          )),
        ]),
      ],
    );
  }

  Widget _modeButton(
      {required String label, required IconData icon, required bool bot}) {
    final selected = playVsBot == bot;
    return Semantics(
      selected: selected,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: selected ? const Color(0xFFF5E9FF) : _xoText,
          backgroundColor:
              selected ? const Color(0xFF362956) : const Color(0xFF151E32),
          side: BorderSide(
              color:
                  selected ? const Color(0xFFAB8DF3) : const Color(0xFF3B4963)),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
          minimumSize: const Size(0, 44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        ),
        onPressed: () {
          if (selected) return;
          GameFeedback.uiTap();
          playVsBot = bot;
          reset();
        },
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 14),
          const SizedBox(width: 4),
          Flexible(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(label, textAlign: TextAlign.center),
              if (bot && selected)
                Text(settings.botDifficultyTextFor('xo'),
                    style:
                        const TextStyle(fontSize: 9, color: Color(0xFFE2CFFF))),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _tile(int index, XoCell value,
      {required bool playable, required bool winning, required bool compact}) {
    final empty = value == XoCell.empty;
    final mark = empty ? '' : value.name.toUpperCase();
    final tint = winning ? _xoMint : _xoColor(value);
    final radius = BorderRadius.circular(compact ? 12 : 18);
    final noMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      key: ValueKey('xo-cell-$index'),
      label: 'الصف ${index ~/ 3 + 1}، العمود ${index % 3 + 1}، '
          '${empty ? 'فارغة' : mark}${winning ? '، ضمن خط الفوز' : ''}',
      button: true,
      enabled: playable,
      onTap: playable ? () => tapCell(index) : null,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(
                    tint.withAlpha(empty ? 10 : 55), const Color(0xFF283752)),
                Color.alphaBlend(
                    tint.withAlpha(empty ? 0 : 23), const Color(0xFF18243A)),
              ],
            ),
            border: Border.all(
              color: winning ? _xoMint : tint.withAlpha(empty ? 77 : 148),
              width: winning ? 2.1 : 1.2,
            ),
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: playable ? () => tapCell(index) : null,
            child: empty
                ? Center(
                    child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF7890AF)
                            .withAlpha(playable ? 150 : 62)),
                  ))
                : Padding(
                    padding: const EdgeInsets.all(9),
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey(mark),
                        tween: Tween(begin: .72, end: 1),
                        duration: noMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 215),
                        curve: Curves.easeOutBack,
                        builder: (context, scale, child) => Transform.scale(
                          scale: scale,
                          child: child,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(mark,
                              style: TextStyle(
                                height: 1,
                                fontSize: 67,
                                fontWeight: FontWeight.w900,
                                color: _xoColor(value),
                                shadows: [
                                  Shadow(
                                      color: _xoColor(value).withAlpha(110),
                                      blurRadius: 14),
                                  const Shadow(
                                      color: Color(0xAA0B0F1D),
                                      offset: Offset(0, 3),
                                      blurRadius: 1),
                                ],
                              )),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

const _xoBackground = Color(0xFF0C1323);
const _xoText = Color(0xFFB5C4DD);
const _xoMint = Color(0xFF7DF4C1);

Color _xoColor(XoCell cell) => switch (cell) {
      XoCell.x => const Color(0xFFC1A3FF),
      XoCell.o => const Color(0xFFFFB468),
      XoCell.empty => const Color(0xFF849DC0),
    };

class _ScorePill extends StatelessWidget {
  const _ScorePill(
      {required this.label,
      required this.value,
      required this.color,
      required this.active});
  final String label;
  final int value;
  final Color color;
  final bool active;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
              color.withAlpha(active ? 34 : 15), _xoBackground),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: color.withAlpha(active ? 175 : 64)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w800, fontSize: 12)),
          Text(value.toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 16)),
        ]),
      );
}

class _XoWinLinePainter extends CustomPainter {
  const _XoWinLinePainter(this.line, this.progress, this.gap, this.direction);
  final List<int> line;
  final double progress, gap;
  final TextDirection direction;

  Offset _center(int index, Size size) {
    final row = index ~/ 3;
    final col = direction == TextDirection.rtl ? 2 - index % 3 : index % 3;
    final cell = (size.width - gap * 2) / 3;
    return Offset(col * (cell + gap) + cell / 2, row * (cell + gap) + cell / 2);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (line.length != 3 || progress == 0) return;
    final start = _center(line.first, size), end = _center(line.last, size);
    final current =
        Offset.lerp(start, end, Curves.easeOutCubic.transform(progress))!;
    canvas.drawLine(
        start,
        current,
        Paint()
          ..color = const Color(0x8E45E6A4)
          ..strokeWidth = 10
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawLine(
        start,
        current,
        Paint()
          ..color = _xoMint
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(covariant _XoWinLinePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.line != line ||
      oldDelegate.gap != gap ||
      oldDelegate.direction != direction;
}
