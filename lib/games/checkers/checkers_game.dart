import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app_settings.dart';
import '../../core/iphone_game_bridge.dart';
import '../../core/audio_feedback.dart';
import '../../core/pregame_qr_lobby.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import '../../design/app_theme.dart';
import '../../design/browser_art.dart';

import 'checkers_match_status.dart';
import 'checkers_iphone_web.dart';

enum Piece { empty, red, black, redKing, blackKing }

class CheckersMove {
  const CheckersMove({
    required this.fromRow,
    required this.fromCol,
    required this.toRow,
    required this.toCol,
    this.captureRow,
    this.captureCol,
  });

  final int fromRow;
  final int fromCol;
  final int toRow;
  final int toCol;
  final int? captureRow;
  final int? captureCol;

  bool get isCapture => captureRow != null && captureCol != null;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'fromRow': fromRow,
      'fromCol': fromCol,
      'toRow': toRow,
      'toCol': toCol,
      'captureRow': captureRow,
      'captureCol': captureCol,
    };
  }

  factory CheckersMove.fromJson(Map<String, dynamic> json) {
    return CheckersMove(
      fromRow: (json['fromRow'] as num).toInt(),
      fromCol: (json['fromCol'] as num).toInt(),
      toRow: (json['toRow'] as num).toInt(),
      toCol: (json['toCol'] as num).toInt(),
      captureRow: (json['captureRow'] as num?)?.toInt(),
      captureCol: (json['captureCol'] as num?)?.toInt(),
    );
  }
}

class CheckersMoveRules {
  const CheckersMoveRules._();

  /// When one or more captures are available, non-capturing moves are illegal.
  static List<CheckersMove> requireCapture(Iterable<CheckersMove> moves) {
    final allMoves = moves.toList(growable: false);
    final captures =
        allMoves.where((move) => move.isCapture).toList(growable: false);
    return captures.isNotEmpty ? captures : allMoves;
  }

  static List<CheckersMove> capturesFrom(
    Iterable<CheckersMove> legalMoves, {
    required int row,
    required int col,
  }) {
    return legalMoves
        .where(
          (move) =>
              move.isCapture && move.fromRow == row && move.fromCol == col,
        )
        .toList(growable: false);
  }

  /// A capture chain may continue only from the piece that made the last capture.
  static List<CheckersMove> chainedCaptures(
    Iterable<CheckersMove> legalMoves,
    CheckersMove previousMove,
  ) {
    return capturesFrom(
      legalMoves,
      row: previousMove.toRow,
      col: previousMove.toCol,
    );
  }
}

class CheckersGameScreen extends StatefulWidget {
  const CheckersGameScreen(
      {super.key, this.networkCore, this.iphoneBridgeFactory});

  final LocalNetworkCore? networkCore;
  final IphoneGameBridge Function()? iphoneBridgeFactory;

  @override
  State<CheckersGameScreen> createState() => _CheckersGameScreenState();
}

class _CheckersGameScreenState extends State<CheckersGameScreen> {
  final settings = AppSettingsController.instance;
  late int _lastTableColor;
  final random = Random();

  late List<List<Piece>> board;
  StreamSubscription<NetworkMessage>? networkSubscription;
  IphoneGameBridge? _iphoneBridge;
  StreamSubscription<List<IphoneWebPlayer>>? _iphonePlayersSub;
  StreamSubscription<IphoneWebEvent>? _iphoneEventsSub;
  String _iphoneUrl = '';
  String? _blackBrowserSeat;
  bool _blackBrowserConnected = false;
  int get _iphonePlayers => _blackBrowserConnected ? 1 : 0;
  bool get _browserMatchPaused =>
      _blackBrowserSeat != null && !_blackBrowserConnected && !gameFinished;
  bool _showNetworkQrLobby = true;
  int? selectedRow;
  int? selectedCol;
  bool redTurn = true;
  bool playVsBot = true;
  bool botThinking = false;
  Timer? _botMoveTimer;
  bool mustContinueCapture = false;
  String message = 'دور الأحمر';
  CheckersMatchStatus? matchStatus;
  bool resultDialogVisible = false;

  bool get gameFinished => matchStatus?.isFinished ?? false;
  int get redPieceCount => board.expand((row) => row).where(isRedPiece).length;
  int get blackPieceCount =>
      board.expand((row) => row).where(isBlackPiece).length;

  bool get networkMode =>
      widget.networkCore != null &&
      widget.networkCore!.state.mode != LocalNetworkMode.idle;
  bool get localPlayerIsRed =>
      widget.networkCore?.state.mode != LocalNetworkMode.client;
  bool get isMyNetworkTurn => !networkMode || redTurn == localPlayerIsRed;
  bool get hasAndroidGuest =>
      _blackBrowserSeat == null &&
      (widget.networkCore?.state.players
              .any((LocalPlayer player) => !player.isHost) ??
          false);
  Set<String> get forcedCaptureSources => allLegalMoves(forRed: redTurn)
      .where((move) => move.isCapture)
      .map((move) => '${move.fromRow},${move.fromCol}')
      .toSet();

  @override
  void initState() {
    super.initState();
    _lastTableColor = settings.tableColorIndex;
    settings.addListener(_refreshTableArt);
    playVsBot = !networkMode;
    networkSubscription =
        widget.networkCore?.messages.listen(_handleNetworkMessage);
    resetBoard();
    if (networkMode && localPlayerIsRed) {
      unawaited(_startIphoneBridge());
    }
  }

  void _refreshTableArt() {
    if (_lastTableColor == settings.tableColorIndex) return;
    _lastTableColor = settings.tableColorIndex;
    _broadcastIphoneState();
  }

  @override
  void dispose() {
    settings.removeListener(_refreshTableArt);
    _botMoveTimer?.cancel();
    networkSubscription?.cancel();
    _iphonePlayersSub?.cancel();
    _iphoneEventsSub?.cancel();
    unawaited(_iphoneBridge?.dispose());
    super.dispose();
  }

  void resetBoard() {
    _botMoveTimer?.cancel();
    _botMoveTimer = null;
    board = List.generate(8, (_) => List.filled(8, Piece.empty));

    for (int r = 1; r <= 2; r++) {
      for (int c = 0; c < 8; c++) {
        board[r][c] = Piece.black;
      }
    }
    for (int r = 5; r <= 6; r++) {
      for (int c = 0; c < 8; c++) {
        board[r][c] = Piece.red;
      }
    }

    selectedRow = null;
    selectedCol = null;
    redTurn = true;
    botThinking = false;
    mustContinueCapture = false;
    matchStatus = null;
    resultDialogVisible = false;
    message = currentTurnMessage();
    if (mounted) setState(() {});
    _broadcastIphoneState();
  }

  void requestBoardReset() {
    if (networkMode) {
      GameFeedback.error(GameAudioTheme.checkers);
      setState(() => message =
          'إعادة الضبط متوقفة أثناء اللعب عبر Wi‑Fi حتى لا تختلف اللوحة بين الجهازين');
      return;
    }

    resetBoard();
  }

  bool isRedPiece(Piece p) => p == Piece.red || p == Piece.redKing;
  bool isBlackPiece(Piece p) => p == Piece.black || p == Piece.blackKing;
  bool isKing(Piece p) => p == Piece.redKing || p == Piece.blackKing;
  bool isCurrentPlayerPiece(Piece p) =>
      redTurn ? isRedPiece(p) : isBlackPiece(p);
  bool pieceBelongsToTurn(Piece p, bool forRed) =>
      forRed ? isRedPiece(p) : isBlackPiece(p);
  bool opponentForTurn(Piece p, bool forRed) =>
      forRed ? isBlackPiece(p) : isRedPiece(p);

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

  Set<String> get possibleTargets {
    if (selectedRow == null || selectedCol == null) return {};
    final moves = allLegalMoves(forRed: redTurn)
        .where((m) => m.fromRow == selectedRow && m.fromCol == selectedCol)
        .map((m) => '${m.toRow},${m.toCol}')
        .toSet();
    return moves;
  }

  void tapCell(int r, int c) => _tapCell(r, c);

  void _tapCell(int r, int c, {bool fromIphone = false}) {
    if (gameFinished || botThinking || _browserMatchPaused) return;
    if (playVsBot && !redTurn) return;
    if (networkMode && !(fromIphone ? !redTurn : isMyNetworkTurn)) {
      GameFeedback.error(GameAudioTheme.checkers);
      setState(() => message = 'انتظر حركة اللاعب الآخر');
      return;
    }

    final piece = board[r][c];
    if (isCurrentPlayerPiece(piece) &&
        !mustContinueCapture &&
        (selectedRow != r || selectedCol != c)) {
      final moves = allLegalMoves(forRed: redTurn);
      if (!moves.any((move) => move.fromRow == r && move.fromCol == c)) {
        GameFeedback.error(GameAudioTheme.checkers);
        setState(() => message = moves.any((move) => move.isCapture)
            ? 'الأسر إجباري • اختر الحجر المعلَّم'
            : 'هذا الحجر لا يملك نقلة متاحة');
        return;
      }
    }
    if (selectedRow == null) {
      if (isCurrentPlayerPiece(piece)) {
        GameFeedback.tap(GameAudioTheme.checkers);
        setState(() {
          selectedRow = r;
          selectedCol = c;
          message = 'اختر خانة للحركة';
        });
      }
      return;
    }

    final sr = selectedRow!;
    final sc = selectedCol!;

    if (sr == r && sc == c) {
      if (mustContinueCapture) {
        GameFeedback.error(GameAudioTheme.checkers);
        setState(() => message = 'يجب إكمال الأكل بالحجر نفسه');
        return;
      }
      GameFeedback.tap(GameAudioTheme.checkers);
      setState(() {
        selectedRow = null;
        selectedCol = null;
        message = currentTurnMessage();
      });
      return;
    }

    if (board[r][c] != Piece.empty) {
      if (isCurrentPlayerPiece(board[r][c])) {
        if (mustContinueCapture) {
          GameFeedback.error(GameAudioTheme.checkers);
          setState(() => message = 'يجب إكمال الأكل بالحجر نفسه');
          return;
        }
        GameFeedback.tap(GameAudioTheme.checkers);
        setState(() {
          selectedRow = r;
          selectedCol = c;
        });
      }
      return;
    }

    final move = legalMoveFor(sr, sc, r, c, redTurn);
    if (move == null) {
      GameFeedback.error(GameAudioTheme.checkers);
      setState(() => message = 'حركة غير صحيحة');
      return;
    }

    if (move.isCapture) {
      GameFeedback.capture(GameAudioTheme.checkers);
    } else {
      GameFeedback.move(GameAudioTheme.checkers);
    }
    applyMove(move);
    if (networkMode && !fromIphone && _blackBrowserSeat == null) {
      widget.networkCore!.sendMove(move.toJson(), senderId: _localPlayerId());
    }
    if (updateMatchStatus()) {
      setState(() {});
      _broadcastIphoneState();
      return;
    }
    if (continueCaptureIfAvailable(move)) {
      setState(() {});
      _broadcastIphoneState();
      return;
    }
    finishTurn();
  }

  CheckersMove? buildMoveIfValid(int sr, int sc, int r, int c, bool forRed) {
    final moving = board[sr][sc];
    if (!pieceBelongsToTurn(moving, forRed)) return null;
    if (board[r][c] != Piece.empty) return null;

    final dr = r - sr;
    final dc = c - sc;
    final absDr = dr.abs();
    final absDc = dc.abs();
    final movingIsKing = isKing(moving);
    final forwardOk =
        movingIsKing || (forRed ? dr == -1 || dr == -2 : dr == 1 || dr == 2);

    if (!forwardOk || absDr != absDc || (absDr != 1 && absDr != 2)) return null;

    if (absDr == 2) {
      final midR = (sr + r) ~/ 2;
      final midC = (sc + c) ~/ 2;
      if (!opponentForTurn(board[midR][midC], forRed)) return null;
      return CheckersMove(
          fromRow: sr,
          fromCol: sc,
          toRow: r,
          toCol: c,
          captureRow: midR,
          captureCol: midC);
    }

    return CheckersMove(fromRow: sr, fromCol: sc, toRow: r, toCol: c);
  }

  void applyMove(CheckersMove move) {
    final moving = board[move.fromRow][move.fromCol];
    board[move.toRow][move.toCol] = promoteIfNeeded(moving, move.toRow);
    board[move.fromRow][move.fromCol] = Piece.empty;
    if (move.isCapture) {
      board[move.captureRow!][move.captureCol!] = Piece.empty;
    }
  }

  CheckersMove? legalMoveFor(int sr, int sc, int r, int c, bool forRed) {
    for (final move in allLegalMoves(forRed: forRed)) {
      if (move.fromRow == sr &&
          move.fromCol == sc &&
          move.toRow == r &&
          move.toCol == c) {
        return move;
      }
    }
    return null;
  }

  List<CheckersMove> captureMovesFrom(int row, int col, bool forRed) {
    return CheckersMoveRules.capturesFrom(
      allLegalMoves(forRed: forRed),
      row: row,
      col: col,
    );
  }

  bool continueCaptureIfAvailable(CheckersMove move) {
    if (!move.isCapture) return false;
    final captures = captureMovesFrom(move.toRow, move.toCol, redTurn);
    if (captures.isEmpty) return false;

    selectedRow = move.toRow;
    selectedCol = move.toCol;
    mustContinueCapture = true;
    message = 'أكمل الأكل بالحجر نفسه';
    return true;
  }

  bool updateMatchStatus() {
    final status = CheckersMatchEvaluator.evaluate(
      redPieces: redPieceCount,
      blackPieces: blackPieceCount,
      redHasMove: allLegalMoves(forRed: true).isNotEmpty,
      blackHasMove: allLegalMoves(forRed: false).isNotEmpty,
    );
    matchStatus = status;
    if (!status.isFinished) return false;

    selectedRow = null;
    selectedCol = null;
    botThinking = false;
    mustContinueCapture = false;
    message = status.resultText;
    if (status.winner == CheckersWinner.draw) {
      GameFeedback.tap(GameAudioTheme.checkers);
    } else {
      final bool localWon = status.winner ==
          (localPlayerIsRed ? CheckersWinner.red : CheckersWinner.black);
      if (!playVsBot && !networkMode || localWon) {
        GameFeedback.win(GameAudioTheme.checkers);
      } else {
        GameFeedback.lose(GameAudioTheme.checkers);
      }
    }
    _showMatchResultDialog(status);
    return true;
  }

  void _showMatchResultDialog(CheckersMatchStatus status) {
    if (resultDialogVisible || !mounted) return;
    resultDialogVisible = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('انتهت المباراة'),
          content: Text(status.resultText),
          actions: [
            if (!networkMode)
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  resetBoard();
                },
                icon: const Icon(Icons.replay),
                label: const Text('مباراة جديدة'),
              ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      ).whenComplete(() {
        if (mounted) resultDialogVisible = false;
      });
    });
  }

  void finishTurn() {
    mustContinueCapture = false;
    if (updateMatchStatus()) {
      setState(() {});
      return;
    }

    redTurn = !redTurn;
    selectedRow = null;
    selectedCol = null;
    message = currentTurnMessage();
    setState(() {});
    _broadcastIphoneState();

    if (playVsBot && !redTurn) runBotMove();
  }

  String currentTurnMessage() {
    if (networkMode) {
      if (isMyNetworkTurn)
        return localPlayerIsRed ? 'أنت الأحمر - دورك' : 'أنت الأسود - دورك';
      return 'انتظار اللاعب الآخر';
    }
    if (playVsBot) return redTurn ? 'أنت الأحمر - دورك' : 'الكمبيوتر يفكر...';
    return redTurn ? 'دور الأحمر' : 'دور الأسود';
  }

  bool get _botMayMove =>
      mounted && playVsBot && !networkMode && !redTurn && !gameFinished;

  void runBotMove() {
    if (!_botMayMove || botThinking) return;
    setState(() {
      botThinking = true;
      message = 'الكمبيوتر يفكر...';
    });
    _botMoveTimer = Timer(const Duration(milliseconds: 550), () {
      _botMoveTimer = null;
      if (_botMayMove) _applyBotMove(chooseBotMove());
    });
  }

  void _applyBotMove(CheckersMove? move) {
    if (move == null) {
      updateMatchStatus();
      setState(() {});
      return;
    }

    GameFeedback.move(GameAudioTheme.checkers);
    applyMove(move);
    if (updateMatchStatus()) {
      setState(() {});
      return;
    }

    final nextCaptures = move.isCapture
        ? captureMovesFrom(move.toRow, move.toCol, false)
        : const <CheckersMove>[];
    if (nextCaptures.isNotEmpty) {
      setState(() => message = 'الكمبيوتر يكمل الأكل...');
      _botMoveTimer = Timer(const Duration(milliseconds: 350), () {
        _botMoveTimer = null;
        if (_botMayMove) {
          _applyBotMove(nextCaptures[random.nextInt(nextCaptures.length)]);
        }
      });
      return;
    }

    redTurn = true;
    botThinking = false;
    message = currentTurnMessage();
    setState(() {});
    _broadcastIphoneState();
  }

  CheckersMove? chooseBotMove() {
    final moves = allLegalMoves(forRed: false);
    if (moves.isEmpty) return null;

    switch (settings.botDifficultyFor('checkers')) {
      case BotDifficulty.easy:
        return moves[random.nextInt(moves.length)];
      case BotDifficulty.normal:
        final captures = moves.where((m) => m.isCapture).toList();
        if (captures.isNotEmpty) return captures.first;
        moves.sort((a, b) => b.toRow.compareTo(a.toRow));
        return moves.first;
      case BotDifficulty.hard:
        moves.sort((a, b) => scoreMove(b).compareTo(scoreMove(a)));
        return moves.first;
    }
  }

  int scoreMove(CheckersMove move) {
    int score = 0;
    if (move.isCapture) score += 50;
    final moving = board[move.fromRow][move.fromCol];
    if (moving == Piece.black && move.toRow == 7) score += 40;
    if (moving == Piece.blackKing) score += 10;
    score += move.toRow * 2;
    if (move.toCol > 0 && move.toCol < 7) score += 4;
    return score;
  }

  List<CheckersMove> allLegalMoves({required bool forRed}) {
    final moves = <CheckersMove>[];
    for (int r = 0; r < 8; r++) {
      for (int c = 0; c < 8; c++) {
        final piece = board[r][c];
        if (!pieceBelongsToTurn(piece, forRed)) continue;
        final directions = isKing(piece)
            ? const [
                [-1, -1],
                [-1, 1],
                [1, -1],
                [1, 1]
              ]
            : forRed
                ? const [
                    [-1, -1],
                    [-1, 1]
                  ]
                : const [
                    [1, -1],
                    [1, 1]
                  ];

        for (final d in directions) {
          final oneR = r + d[0];
          final oneC = c + d[1];
          if (inside(oneR, oneC)) {
            final move = buildMoveIfValid(r, c, oneR, oneC, forRed);
            if (move != null) moves.add(move);
          }

          final twoR = r + d[0] * 2;
          final twoC = c + d[1] * 2;
          if (inside(twoR, twoC)) {
            final move = buildMoveIfValid(r, c, twoR, twoC, forRed);
            if (move != null) moves.add(move);
          }
        }
      }
    }
    return CheckersMoveRules.requireCapture(moves);
  }

  bool inside(int r, int c) => r >= 0 && r < 8 && c >= 0 && c < 8;

  Piece promoteIfNeeded(Piece piece, int row) {
    if (piece == Piece.red && row == 0) return Piece.redKing;
    if (piece == Piece.black && row == 7) return Piece.blackKing;
    return piece;
  }

  String _localPlayerId() {
    final LocalNetworkCore? core = widget.networkCore;
    if (core == null || core.localPlayerId == 'system') {
      return localPlayerIsRed ? 'host-checkers' : 'client-checkers';
    }
    return core.localPlayerId;
  }

  void _handleNetworkMessage(NetworkMessage networkMessage) {
    if (!mounted ||
        !networkMode ||
        _blackBrowserSeat != null ||
        gameFinished ||
        isMyNetworkTurn ||
        networkMessage.type != NetworkMessageType.move ||
        networkMessage.senderId == _localPlayerId()) {
      return;
    }

    try {
      final move = CheckersMove.fromJson(networkMessage.payload);
      if (mustContinueCapture &&
          (selectedRow != move.fromRow || selectedCol != move.fromCol)) {
        return;
      }

      final validMove = legalMoveFor(
          move.fromRow, move.fromCol, move.toRow, move.toCol, redTurn);
      if (validMove == null) return;

      GameFeedback.move(GameAudioTheme.checkers);
      applyMove(validMove);
      if (updateMatchStatus()) {
        setState(() {});
        return;
      }
      if (continueCaptureIfAvailable(validMove)) {
        message = 'اللاعب الآخر يكمل الأكل...';
        setState(() {});
        return;
      }
      finishTurn();
    } catch (_) {
      setState(() => message = 'وصلت حركة غير صالحة من اللاعب الآخر');
    }
  }

  Future<void> _startIphoneBridge() async {
    final bridge = widget.iphoneBridgeFactory?.call() ??
        IphoneGameBridge(html: checkersIphoneHtml, port: 40450);
    _iphoneBridge = bridge;
    _iphonePlayersSub = bridge.players.stream.listen((players) {
      if (!mounted) return;
      setState(() {
        if (_blackBrowserSeat == null &&
            !hasAndroidGuest &&
            players.isNotEmpty) {
          _blackBrowserSeat = players.first.id;
        }
        _blackBrowserConnected =
            players.any((player) => player.id == _blackBrowserSeat);
        if (_browserMatchPaused) {
          message = 'انقطع اتصال الأسود. أعد فتح الغرفة للعب مجددًا.';
        }
      });
      _broadcastIphoneState();
    });
    _iphoneEventsSub = bridge.events.stream.listen((event) {
      if (event.type != 'tap' ||
          event.playerId != _blackBrowserSeat ||
          !_blackBrowserConnected ||
          redTurn ||
          gameFinished) {
        return;
      }
      final row = (event.data['row'] as num?)?.toInt() ?? -1;
      final col = (event.data['col'] as num?)?.toInt() ?? -1;
      if (!inside(row, col)) return;
      _tapCell(row, col, fromIphone: true);
      _broadcastIphoneState();
    });
    try {
      final url = await bridge.start();
      if (mounted) setState(() => _iphoneUrl = url);
      _broadcastIphoneState();
    } catch (_) {
      if (mounted) setState(() => _iphoneUrl = 'تعذر تشغيل رابط الآيفون');
    }
  }

  void _broadcastIphoneState() {
    final bridge = _iphoneBridge;
    if (bridge == null) return;
    final blackMoves = !redTurn && !gameFinished
        ? allLegalMoves(forRed: false)
        : const <CheckersMove>[];
    final usableMoves = blackMoves.where((move) =>
        !mustContinueCapture ||
        (move.fromRow == selectedRow && move.fromCol == selectedCol));
    final sources =
        usableMoves.map((move) => '${move.fromRow},${move.fromCol}').toSet();
    final captures = usableMoves.where((move) => move.isCapture);
    final forced =
        captures.map((move) => '${move.fromRow},${move.fromCol}').toSet();
    final captureTargets = captures
        .where((move) =>
            move.fromRow == selectedRow && move.fromCol == selectedCol)
        .map((move) => '${move.toRow},${move.toCol}')
        .toSet();
    final targets = possibleTargets.toList();
    bridge.broadcastToPlayers((playerId) {
      final seated = playerId == _blackBrowserSeat;
      final canPlay =
          seated && _blackBrowserConnected && !redTurn && !gameFinished;
      return <String, dynamic>{
        'type': 'state',
        'tableColor': browserRgb(tableColor),
        'message': message,
        'redTurn': redTurn,
        'seat': seated,
        'canPlay': canPlay,
        'finished': gameFinished,
        'redCount': redPieceCount,
        'blackCount': blackPieceCount,
        'selected':
            canPlay && selectedRow != null ? '$selectedRow,$selectedCol' : '',
        'sources': canPlay ? sources.toList() : const <String>[],
        'targets': canPlay ? targets : const <String>[],
        'forced': canPlay ? forced.toList() : const <String>[],
        'captureTargets': canPlay ? captureTargets.toList() : const <String>[],
        'board': board
            .map((row) => row.map((piece) => piece.name).toList())
            .toList(),
      };
    });
  }

  Future<void> _showBrowserQr() async {
    if (!_iphoneUrl.startsWith('http') || hasAndroidGuest) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('الضامة عبر QR'),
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
            const SizedBox(height: 8),
            SelectableText(_iphoneUrl, textAlign: TextAlign.center),
            Text('المتصلون: $_iphonePlayers'),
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
    if (networkMode &&
        localPlayerIsRed &&
        _showNetworkQrLobby &&
        !hasAndroidGuest) {
      return PregameQrLobby(
        title: 'الضامة • دعوة لاعب',
        url: _iphoneUrl,
        connectedPlayers: _iphonePlayers,
        accent: const Color(0xFFE11D48),
        onStart: () {
          GameFeedback.tap(GameAudioTheme.checkers);
          setState(() => _showNetworkQrLobby = false);
          _broadcastIphoneState();
        },
      );
    }
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        final interactive = !gameFinished &&
            !_browserMatchPaused &&
            !botThinking &&
            isMyNetworkTurn &&
            (!playVsBot || redTurn);
        final targets = interactive ? possibleTargets : const <String>{};
        final sources = interactive
            ? allLegalMoves(forRed: redTurn)
                .map((move) => '${move.fromRow},${move.fromCol}')
                .toSet()
            : const <String>{};
        final captureSources =
            interactive ? forcedCaptureSources : const <String>{};
        final captureTargets = interactive && selectedRow != null
            ? captureMovesFrom(selectedRow!, selectedCol!, redTurn)
                .map((move) => '${move.toRow},${move.toCol}')
                .toSet()
            : const <String>{};
        return Scaffold(
          backgroundColor: const Color(0xFFF4F7FC),
          appBar: AppBar(
            title: const Text('الضامة',
                style: TextStyle(fontWeight: FontWeight.w900)),
            actions: [
              if (networkMode &&
                  localPlayerIsRed &&
                  _iphoneUrl.startsWith('http') &&
                  !hasAndroidGuest)
                IconButton(
                    tooltip: 'QR للمتصفح',
                    onPressed: _showBrowserQr,
                    icon: const Icon(Icons.qr_code_2_rounded)),
              IconButton(
                tooltip: 'إعادة المباراة',
                onPressed: requestBoardReset,
                icon: const Icon(Icons.refresh_rounded),
              )
            ],
          ),
          body: SafeArea(
            child: LayoutBuilder(builder: (context, constraints) {
              final landscape =
                  constraints.maxWidth > constraints.maxHeight * 1.4;
              final panelWidth = min(280.0, constraints.maxWidth * .44);
              final panel = Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                      colors: <Color>[
                        Color(0xFFFFFFFF),
                        Color(0xFFF5FAF9),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: const Color(0x1A0F172A)),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(
                        color: Color(0x140F172A),
                        blurRadius: 14,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(11),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: redTurn
                                    ? const Color(0x16E11D48)
                                    : const Color(0x120F172A),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                redTurn
                                    ? Icons.circle_rounded
                                    : Icons.circle_outlined,
                                color: redTurn
                                    ? const Color(0xFFE11D48)
                                    : const Color(0xFF0F172A),
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                                child: Semantics(
                              liveRegion: true,
                              child: Text(message,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold)),
                            )),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                                child: _InfoChip(
                                    label: 'المستوى',
                                    value: networkMode
                                        ? 'شبكة'
                                        : settings
                                            .botDifficultyTextFor('checkers'))),
                            const SizedBox(width: 8),
                            Expanded(
                                child: _InfoChip(
                                    label: 'الوضع',
                                    value: networkMode
                                        ? 'جهازان'
                                        : playVsBot
                                            ? 'ضد الكمبيوتر'
                                            : 'لاعبان')),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                                child: _InfoChip(
                                    label: 'أحجار الأحمر',
                                    value: '$redPieceCount')),
                            const SizedBox(width: 8),
                            Expanded(
                                child: _InfoChip(
                                    label: 'أحجار الأسود',
                                    value: '$blackPieceCount')),
                          ],
                        ),
                        if (gameFinished) ...[
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            onPressed: networkMode ? null : resetBoard,
                            icon: const Icon(Icons.replay),
                            label: Text(networkMode
                                ? 'انتهت المباراة'
                                : 'مباراة جديدة'),
                          ),
                        ],
                        if (!networkMode) ...[
                          const SizedBox(height: 10),
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                  value: false,
                                  label: Text('لاعب ضد لاعب'),
                                  icon: Icon(Icons.people_alt_rounded)),
                              ButtonSegment(
                                  value: true,
                                  label: Text('ضد الكمبيوتر'),
                                  icon: Icon(Icons.smart_toy_rounded)),
                            ],
                            selected: {playVsBot},
                            onSelectionChanged: (value) {
                              if (value.first == playVsBot) return;
                              setState(() => playVsBot = value.first);
                              resetBoard();
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
              final playArea = Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[
                              tableColor.withValues(alpha: .98),
                              tableColor.withValues(alpha: .72),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: const Color(0xFFF5B82E),
                            width: 3,
                          ),
                          boxShadow: const <BoxShadow>[
                            BoxShadow(
                              color: Color(0x42000000),
                              blurRadius: 22,
                              offset: Offset(0, 10),
                            ),
                            BoxShadow(
                              color: Color(0x33F5B82E),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: GridView.builder(
                            padding: EdgeInsets.zero,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 8),
                            itemCount: 64,
                            itemBuilder: (context, index) {
                              final r = index ~/ 8;
                              final c = index % 8;
                              return _BoardCell(
                                row: r,
                                col: c,
                                piece: board[r][c],
                                selected: selectedRow == r && selectedCol == c,
                                possibleMove: targets.contains('$r,$c'),
                                forcedCapture: captureSources.contains('$r,$c'),
                                captureTarget: captureTargets.contains('$r,$c'),
                                interactive: interactive &&
                                    ((r + c).isOdd ||
                                        sources.contains('$r,$c') ||
                                        targets.contains('$r,$c')),
                                onTap: () => tapCell(r, c),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
              return landscape
                  ? Row(children: [
                      SizedBox(
                        width: panelWidth,
                        child: Center(
                            child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: SizedBox(width: panelWidth, child: panel),
                        )),
                      ),
                      playArea,
                    ])
                  : Column(children: [panel, playArea]);
            }),
          ),
        );
      },
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 10),
      decoration: BoxDecoration(
          color: AppColors.primary.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14)),
      child: Column(
        children: [
          Text(value,
              style: const TextStyle(
                  fontWeight: FontWeight.bold, color: AppColors.primaryDark)),
          Text(label,
              style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        ],
      ),
    );
  }
}

class _BoardCell extends StatelessWidget {
  const _BoardCell({
    required this.row,
    required this.col,
    required this.piece,
    required this.selected,
    required this.possibleMove,
    required this.forcedCapture,
    required this.captureTarget,
    required this.interactive,
    required this.onTap,
  });
  final int row;
  final int col;
  final Piece piece;
  final bool selected, possibleMove, forcedCapture, captureTarget, interactive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = (row + col).isOdd;
    final pieceName = switch (piece) {
      Piece.empty => 'فارغة',
      Piece.red => 'حجر أحمر',
      Piece.black => 'حجر أسود',
      Piece.redKing => 'ملك أحمر',
      Piece.blackKing => 'ملك أسود',
    };
    final label = [
      'الصف ${row + 1}، العمود ${col + 1}، $pieceName',
      if (selected) 'محدد',
      if (forcedCapture) 'أسر إجباري',
      if (possibleMove) captureTarget ? 'وجهة أسر' : 'نقلة متاحة',
    ].join('، ');
    final paintColor = dark ? const Color(0xFF345461) : const Color(0xFFE7D9B9);
    final edge = selected
        ? const Color(0xFFFFD99A)
        : forcedCapture
            ? const Color(0xFFFF9361)
            : possibleMove
                ? const Color(0xFF9AFFDB)
                : Colors.transparent;
    return Semantics(
      label: label,
      selected: selected,
      button: dark || interactive,
      enabled: interactive,
      onTap: interactive ? onTap : null,
      excludeSemantics: true,
      child: GestureDetector(
        key: ValueKey('checkers-cell-$row-$col'),
        behavior: HitTestBehavior.opaque,
        onTap: interactive ? onTap : null,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.alphaBlend(Colors.white.withAlpha(30), paintColor),
                paintColor,
              ],
            ),
            border: Border.all(
                color: edge, width: edge == Colors.transparent ? 0 : 2),
          ),
          child: LayoutBuilder(builder: (context, size) {
            final extent = min(size.maxWidth, size.maxHeight);
            return Stack(alignment: Alignment.center, children: [
              if (possibleMove && piece == Piece.empty)
                Container(
                  width: extent * (captureTarget ? .60 : .36),
                  height: extent * (captureTarget ? .60 : .36),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0x257DFFD4),
                    border:
                        Border.all(color: const Color(0xFFA4FFE5), width: 1.4),
                  ),
                  child: captureTarget
                      ? Icon(Icons.close,
                          size: extent * .36, color: const Color(0xFFD1FFF2))
                      : null,
                ),
              if (piece != Piece.empty)
                _PieceView(piece: piece, diameter: extent * .83),
              if (forcedCapture)
                Positioned(
                  top: 1,
                  right: 1,
                  child: Icon(Icons.bolt_rounded,
                      size: extent * .37,
                      color: const Color(0xFFFFD09F),
                      shadows: const [
                        Shadow(color: Colors.black, blurRadius: 3),
                      ]),
                ),
            ]);
          }),
        ),
      ),
    );
  }
}

class _PieceView extends StatelessWidget {
  const _PieceView({required this.piece, required this.diameter});
  final Piece piece;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final isRed = piece == Piece.red || piece == Piece.redKing;
    final king = piece == Piece.redKing || piece == Piece.blackKing;
    final colors = isRed
        ? const [Color(0xFFFF9571), Color(0xFFE54342), Color(0xFF8D2130)]
        : const [Color(0xFF7D90A8), Color(0xFF293A52), Color(0xFF0A1324)];
    final rim = isRed ? const Color(0xFFFFBA9C) : const Color(0xFFBACBE2);
    return Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: const Alignment(-.38, -.54),
          radius: 1.06,
          colors: colors,
          stops: const [.04, .55, 1],
        ),
        border: Border.all(color: rim, width: diameter * .055),
        boxShadow: const [
          BoxShadow(blurRadius: 4, offset: Offset(0, 2), color: Colors.black54)
        ],
      ),
      child: Stack(alignment: Alignment.center, children: [
        Container(
          width: diameter * .72,
          height: diameter * .72,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: rim.withAlpha(147), width: .8),
          ),
        ),
        if (king)
          Icon(Icons.workspace_premium,
              color: const Color(0xFFFFDF82),
              size: diameter * .59,
              shadows: const [
                Shadow(color: Colors.black54, blurRadius: 3),
              ]),
      ]),
    );
  }
}
