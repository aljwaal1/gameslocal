import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/app_settings.dart';
import '../../core/audio_feedback.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import 'chess_piece_view.dart';

const _chessCaptionStyle = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w700,
  color: Color(0xFFC8DBE1),
);

enum ChessSide { white, black }

class ChessPiece {
  const ChessPiece(this.symbol, this.side);
  final String symbol;
  final ChessSide side;
}

class ChessGameScreen extends StatefulWidget {
  const ChessGameScreen({super.key, this.networkCore});

  final LocalNetworkCore? networkCore;

  @override
  State<ChessGameScreen> createState() => _ChessGameScreenState();
}

class _ChessGameScreenState extends State<ChessGameScreen> {
  final AppSettingsController settings = AppSettingsController.instance;
  final Random random = Random();
  StreamSubscription<NetworkMessage>? _networkSubscription;
  Timer? _botTimer;
  late List<ChessPiece?> board;
  ChessSide turn = ChessSide.white;
  int? selected;
  List<int> targets = <int>[];
  String message = 'دور الأبيض';
  final List<List<ChessPiece?>> history = <List<ChessPiece?>>[];
  final _displayMoveHistory = <(int, int)>[];
  final List<ChessSide> turnHistory = <ChessSide>[];
  final List<_CastlingRights> castlingHistory = <_CastlingRights>[];
  bool whiteKingMoved = false;
  bool blackKingMoved = false;
  bool whiteLeftRookMoved = false;
  bool whiteRightRookMoved = false;
  bool blackLeftRookMoved = false;
  bool blackRightRookMoved = false;
  int moveCount = 0;
  bool playVsBot = true;
  bool botThinking = false;

  bool get isNetworkGame => widget.networkCore != null;
  bool get isHost => widget.networkCore?.state.mode != LocalNetworkMode.client;
  ChessSide get localSide => isHost ? ChessSide.white : ChessSide.black;
  String get localPlayerId => widget.networkCore?.localPlayerId ?? 'local';

  @override
  void initState() {
    super.initState();
    playVsBot = !isNetworkGame;
    _networkSubscription =
        widget.networkCore?.messages.listen(_handleNetworkMessage);
    _newGame();
  }

  @override
  void dispose() {
    _cancelBotMove();
    _networkSubscription?.cancel();
    super.dispose();
  }

  void _newGame() {
    _cancelBotMove();
    const blackBack = ['♜', '♞', '♝', '♛', '♚', '♝', '♞', '♜'];
    const whiteBack = ['♖', '♘', '♗', '♕', '♔', '♗', '♘', '♖'];
    board = List<ChessPiece?>.filled(64, null);
    for (var i = 0; i < 8; i++) {
      board[i] = ChessPiece(blackBack[i], ChessSide.black);
      board[8 + i] = const ChessPiece('♟', ChessSide.black);
      board[48 + i] = const ChessPiece('♙', ChessSide.white);
      board[56 + i] = ChessPiece(whiteBack[i], ChessSide.white);
    }
    turn = ChessSide.white;
    history.clear();
    _displayMoveHistory.clear();
    turnHistory.clear();
    castlingHistory.clear();
    whiteKingMoved = false;
    blackKingMoved = false;
    whiteLeftRookMoved = false;
    whiteRightRookMoved = false;
    blackLeftRookMoved = false;
    blackRightRookMoved = false;
    moveCount = 0;
    selected = null;
    targets = <int>[];
    message = isNetworkGame && !isHost ? 'بانتظار نقلة الأبيض' : 'دور الأبيض';
    if (mounted) setState(() {});
    _publishBrowserState();
  }

  void _publishBrowserState() {
    final core = widget.networkCore;
    if (core == null || !isHost) return;
    const white = {'♔': 'K', '♕': 'Q', '♖': 'R', '♗': 'B', '♘': 'N', '♙': 'P'};
    const black = {'♚': 'k', '♛': 'q', '♜': 'r', '♝': 'b', '♞': 'n', '♟': 'p'};
    final last = _displayMoveHistory.lastOrNull;
    core.publishLocalBrowserState(<String, dynamic>{
      'action': 'browser_chess_state',
      'board': board
          .map(
            (piece) => piece == null
                ? '.'
                : (white[piece.symbol] ?? black[piece.symbol] ?? '.'),
          )
          .join(),
      'turn': turn.name,
      'checked': _isKingInCheck(turn),
      'finished': _gameFinished,
      'message': message,
      'moveCount': moveCount,
      'last': last == null ? null : <int>[last.$1, last.$2],
      'legal': List<List<int>>.generate(board.length, (index) {
        final piece = board[index];
        return turn == ChessSide.black &&
                !_gameFinished &&
                piece != null &&
                piece.side == ChessSide.black
            ? _legalMoves(index, piece)
            : const <int>[];
      }),
    });
  }

  void _tap(int index) {
    if (botThinking || (isNetworkGame && turn != localSide)) return;
    final piece = board[index];
    if (selected != null && targets.contains(index)) {
      final from = selected!;
      _makeMove(from, index, notifyPeer: isNetworkGame);
      return;
    }
    if (piece == null ||
        piece.side != turn ||
        message.startsWith('كش مات') ||
        message.startsWith('تعادل')) {
      setState(() {
        selected = null;
        targets = <int>[];
      });
      return;
    }
    setState(() {
      selected = index;
      targets = _legalMoves(index, piece);
    });
  }

  void _makeMove(int from, int to, {required bool notifyPeer}) {
    final moving = board[from];
    if (moving == null ||
        moving.side != turn ||
        !_legalMoves(from, moving).contains(to)) {
      return;
    }
    history.add(List<ChessPiece?>.from(board));
    turnHistory.add(turn);
    castlingHistory.add(_CastlingRights(
      whiteKingMoved,
      blackKingMoved,
      whiteLeftRookMoved,
      whiteRightRookMoved,
      blackLeftRookMoved,
      blackRightRookMoved,
    ));
    moveCount++;
    _displayMoveHistory.add((from, to));
    board[to] = moving;
    board[from] = null;
    _applyCastlingRookMove(moving, from, to);
    _markCastlingPieceMoved(moving, from);
    if ((moving.symbol == '♙' && to ~/ 8 == 0) ||
        (moving.symbol == '♟' && to ~/ 8 == 7)) {
      board[to] = ChessPiece(
        moving.side == ChessSide.white ? '♕' : '♛',
        moving.side,
      );
    }
    selected = null;
    targets = <int>[];
    turn = turn == ChessSide.white ? ChessSide.black : ChessSide.white;
    _updateStatus();
    _publishBrowserState();
    if (notifyPeer) {
      widget.networkCore?.sendMove(
        <String, dynamic>{'action': 'chess_move', 'from': from, 'to': to},
        senderId: localPlayerId,
      );
    }
    setState(() {});
    if (playVsBot && turn == ChessSide.black && !_gameFinished) {
      _scheduleBotMove();
    }
  }

  bool get _gameFinished =>
      message.startsWith('كش مات') || message.startsWith('تعادل');

  void _updateStatus() {
    final checked = _isKingInCheck(turn);
    final hasMove = _hasAnyLegalMove(turn);
    if (checked && !hasMove) {
      message = turn == ChessSide.white
          ? 'كش مات — فاز الأسود'
          : 'كش مات — فاز الأبيض';
      GameFeedback.win(GameAudioTheme.chess);
    } else if (!checked && !hasMove) {
      message = 'تعادل — لا توجد نقلة قانونية';
      GameFeedback.tap(GameAudioTheme.chess);
    } else {
      message = _turnMessage(checked);
      GameFeedback.move(GameAudioTheme.chess);
    }
  }

  void _handleNetworkMessage(NetworkMessage networkMessage) {
    if (!mounted || networkMessage.senderId == localPlayerId) return;
    if (networkMessage.type == NetworkMessageType.disconnect) {
      setState(() => message = 'انقطع اتصال اللاعب الآخر');
      return;
    }
    if (networkMessage.type != NetworkMessageType.move) return;
    final payload = networkMessage.payload;
    if (payload['action'] == 'browser_chess_state_request') {
      if (widget.networkCore?.isLocalBrowserPlayer(networkMessage.senderId) ??
          false) {
        _publishBrowserState();
      }
    } else if (payload['action'] == 'chess_move') {
      if (turn == localSide || _gameFinished) return;
      final from = _squareFromPayload(payload['from']);
      final to = _squareFromPayload(payload['to']);
      if (from != null && to != null) _makeMove(from, to, notifyPeer: false);
    } else if (payload['action'] == 'chess_reset') {
      _newGame();
    }
  }

  int? _squareFromPayload(Object? value) {
    if (value is! num ||
        !value.isFinite ||
        value < 0 ||
        value >= 64 ||
        value != value.toInt()) {
      return null;
    }
    return value.toInt();
  }

  String _turnMessage(bool checked) {
    final side = turn == ChessSide.white ? 'الأبيض' : 'الأسود';
    return checked ? 'كش على $side' : 'دور $side';
  }

  void _undo() {
    if (history.isEmpty || isNetworkGame) return;
    _cancelBotMove();
    setState(() {
      // Against the robot, return to the last decision the human made.
      // Undo one ply if the reply is pending, or two if it is on the board.
      do {
        board = history.removeLast();
        _displayMoveHistory.removeLast();
        turn = turnHistory.removeLast();
        final rights = castlingHistory.removeLast();
        whiteKingMoved = rights.whiteKingMoved;
        blackKingMoved = rights.blackKingMoved;
        whiteLeftRookMoved = rights.whiteLeftRookMoved;
        whiteRightRookMoved = rights.whiteRightRookMoved;
        blackLeftRookMoved = rights.blackLeftRookMoved;
        blackRightRookMoved = rights.blackRightRookMoved;
      } while (playVsBot && turn == ChessSide.black && history.isNotEmpty);
      moveCount = history.length;
      selected = null;
      targets = <int>[];
      message = _turnMessage(_isKingInCheck(turn));
    });
    GameFeedback.tap(GameAudioTheme.chess);
  }

  void _cancelBotMove() {
    _botTimer?.cancel();
    _botTimer = null;
    botThinking = false;
  }

  void _scheduleBotMove() {
    _cancelBotMove();
    setState(() {
      botThinking = true;
      message = "الروبوت (${settings.botDifficultyTextFor('chess')}) يفكر...";
    });
    _botTimer = Timer(const Duration(milliseconds: 520), () {
      _botTimer = null;
      if (!mounted || !playVsBot || turn != ChessSide.black || _gameFinished) {
        return;
      }
      final moves = _allMoves(ChessSide.black);
      botThinking = false;
      if (moves.isEmpty) {
        _updateStatus();
        setState(() {});
        return;
      }
      final chosen = _chooseBotMove(moves);
      _makeMove(chosen.$1, chosen.$2, notifyPeer: false);
    });
  }

  List<(int, int)> _allMoves(ChessSide side) {
    final result = <(int, int)>[];
    for (var from = 0; from < board.length; from++) {
      final piece = board[from];
      if (piece == null || piece.side != side) continue;
      for (final to in _legalMoves(from, piece)) {
        result.add((from, to));
      }
    }
    return result;
  }

  (int, int) _chooseBotMove(List<(int, int)> moves) {
    final difficulty = settings.botDifficultyFor('chess');
    if (difficulty == BotDifficulty.easy) {
      return moves[random.nextInt(moves.length)];
    }
    final scored = <((int, int), int)>[
      for (final move in moves) (move, _scoreBotMove(move.$1, move.$2)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    if (difficulty == BotDifficulty.normal) {
      final useful = scored.where((entry) => entry.$2 >= 100).toList();
      return useful.isEmpty
          ? moves[random.nextInt(moves.length)]
          : useful[random.nextInt(useful.length.clamp(1, 3).toInt())].$1;
    }
    return scored.first.$1;
  }

  int _scoreBotMove(int from, int to) {
    final moving = board[from]!;
    final captured = board[to];
    var score = _pieceValue(captured?.symbol) * 100;
    final original = board[to];
    board[to] = moving;
    board[from] = null;
    if (_isKingInCheck(ChessSide.white)) score += 35;
    if (_isSquareAttacked(to, ChessSide.white)) {
      score -= _pieceValue(moving.symbol) * 35;
    }
    final row = to ~/ 8;
    final column = to % 8;
    score += 8 - ((row - 3).abs() + (column - 3).abs());
    board[from] = moving;
    board[to] = original;
    return score;
  }

  int _pieceValue(String? symbol) {
    if (symbol == null) return 0;
    if ('♙♟'.contains(symbol)) return 1;
    if ('♘♞♗♝'.contains(symbol)) return 3;
    if ('♖♜'.contains(symbol)) return 5;
    if ('♕♛'.contains(symbol)) return 9;
    return 0;
  }

  void _resetGame({bool notifyPeer = true}) {
    _newGame();
    if (isNetworkGame && notifyPeer) {
      widget.networkCore?.sendMove(
        <String, dynamic>{'action': 'chess_reset'},
        senderId: localPlayerId,
      );
    }
  }

  List<int> _legalMoves(int index, ChessPiece piece) {
    return _moves(index, piece).where((target) {
      final captured = board[target];
      if (captured?.symbol == '♔' || captured?.symbol == '♚') return false;
      final original = board[index];
      board[target] = original;
      board[index] = null;
      final leavesKingChecked = _isKingInCheck(piece.side);
      board[index] = original;
      board[target] = captured;
      return !leavesKingChecked;
    }).toList();
  }

  bool _hasAnyLegalMove(ChessSide side) {
    for (var i = 0; i < board.length; i++) {
      final piece = board[i];
      if (piece != null &&
          piece.side == side &&
          _legalMoves(i, piece).isNotEmpty) return true;
    }
    return false;
  }

  bool _isKingInCheck(ChessSide side) {
    final kingSymbol = side == ChessSide.white ? '♔' : '♚';
    final king = board.indexWhere((piece) => piece?.symbol == kingSymbol);
    if (king < 0) return true;
    final opponent =
        side == ChessSide.white ? ChessSide.black : ChessSide.white;
    return _isSquareAttacked(king, opponent);
  }

  bool _isSquareAttacked(int square, ChessSide bySide) {
    final targetRow = square ~/ 8;
    final targetCol = square % 8;
    for (var i = 0; i < board.length; i++) {
      final piece = board[i];
      if (piece == null || piece.side != bySide) continue;
      final row = i ~/ 8;
      final col = i % 8;
      if ('♙♟'.contains(piece.symbol)) {
        final direction = bySide == ChessSide.white ? -1 : 1;
        if (targetRow == row + direction && (targetCol - col).abs() == 1)
          return true;
      } else if ('♔♚'.contains(piece.symbol)) {
        if ((targetRow - row).abs() <= 1 && (targetCol - col).abs() <= 1)
          return true;
      } else if (_moves(i, piece).contains(square)) {
        return true;
      }
    }
    return false;
  }

  List<int> _moves(int index, ChessPiece piece) {
    final r = index ~/ 8, c = index % 8;
    final out = <int>[];
    void add(int nr, int nc) {
      if (nr < 0 || nr > 7 || nc < 0 || nc > 7) return;
      final target = board[nr * 8 + nc];
      if (target == null || target.side != piece.side) out.add(nr * 8 + nc);
    }

    void ray(int dr, int dc) {
      var nr = r + dr, nc = c + dc;
      while (nr >= 0 && nr < 8 && nc >= 0 && nc < 8) {
        final i = nr * 8 + nc, target = board[i];
        if (target == null) {
          out.add(i);
        } else {
          if (target.side != piece.side) out.add(i);
          break;
        }
        nr += dr;
        nc += dc;
      }
    }

    if ('♙♟'.contains(piece.symbol)) {
      final d = piece.side == ChessSide.white ? -1 : 1;
      final one = (r + d) * 8 + c;
      if (r + d >= 0 && r + d < 8 && board[one] == null) {
        out.add(one);
        final start = piece.side == ChessSide.white ? 6 : 1;
        final two = (r + d * 2) * 8 + c;
        if (r == start && board[two] == null) out.add(two);
      }
      for (final dc in [-1, 1]) {
        final nr = r + d, nc = c + dc;
        if (nr >= 0 && nr < 8 && nc >= 0 && nc < 8) {
          final target = board[nr * 8 + nc];
          if (target != null && target.side != piece.side) out.add(nr * 8 + nc);
        }
      }
    } else if ('♘♞'.contains(piece.symbol)) {
      for (final d in const [
        [-2, -1],
        [-2, 1],
        [-1, -2],
        [-1, 2],
        [1, -2],
        [1, 2],
        [2, -1],
        [2, 1]
      ]) add(r + d[0], c + d[1]);
    } else if ('♔♚'.contains(piece.symbol)) {
      for (var dr = -1; dr <= 1; dr++)
        for (var dc = -1; dc <= 1; dc++)
          if (dr != 0 || dc != 0) add(r + dr, c + dc);
      _addCastlingMoves(index, piece, out);
    } else {
      if ('♖♜♕♛'.contains(piece.symbol))
        for (final d in const [
          [-1, 0],
          [1, 0],
          [0, -1],
          [0, 1]
        ]) ray(d[0], d[1]);
      if ('♗♝♕♛'.contains(piece.symbol))
        for (final d in const [
          [-1, -1],
          [-1, 1],
          [1, -1],
          [1, 1]
        ]) ray(d[0], d[1]);
    }
    return out;
  }

  void _addCastlingMoves(int index, ChessPiece king, List<int> out) {
    final isWhite = king.side == ChessSide.white;
    final row = isWhite ? 7 : 0;
    final home = row * 8 + 4;
    if (index != home ||
        _isKingInCheck(king.side) ||
        (isWhite ? whiteKingMoved : blackKingMoved)) return;
    final opponent = isWhite ? ChessSide.black : ChessSide.white;
    final rookSymbol = isWhite ? '♖' : '♜';
    final leftRookMoved = isWhite ? whiteLeftRookMoved : blackLeftRookMoved;
    final rightRookMoved = isWhite ? whiteRightRookMoved : blackRightRookMoved;
    final kingSideRook = board[row * 8 + 7];
    if (!rightRookMoved &&
        kingSideRook?.symbol == rookSymbol &&
        board[row * 8 + 5] == null &&
        board[row * 8 + 6] == null &&
        !_isSquareAttacked(row * 8 + 5, opponent) &&
        !_isSquareAttacked(row * 8 + 6, opponent)) {
      out.add(row * 8 + 6);
    }
    final queenSideRook = board[row * 8];
    if (!leftRookMoved &&
        queenSideRook?.symbol == rookSymbol &&
        board[row * 8 + 1] == null &&
        board[row * 8 + 2] == null &&
        board[row * 8 + 3] == null &&
        !_isSquareAttacked(row * 8 + 3, opponent) &&
        !_isSquareAttacked(row * 8 + 2, opponent)) {
      out.add(row * 8 + 2);
    }
  }

  void _applyCastlingRookMove(ChessPiece? moving, int from, int to) {
    if (moving == null ||
        !'♔♚'.contains(moving.symbol) ||
        (to - from).abs() != 2) return;
    final row = from ~/ 8;
    if (to > from) {
      board[row * 8 + 5] = board[row * 8 + 7];
      board[row * 8 + 7] = null;
    } else {
      board[row * 8 + 3] = board[row * 8];
      board[row * 8] = null;
    }
  }

  void _markCastlingPieceMoved(ChessPiece? piece, int from) {
    if (piece == null) return;
    if (piece.symbol == '♔') whiteKingMoved = true;
    if (piece.symbol == '♚') blackKingMoved = true;
    if (from == 56) whiteLeftRookMoved = true;
    if (from == 63) whiteRightRookMoved = true;
    if (from == 0) blackLeftRookMoved = true;
    if (from == 7) blackRightRookMoved = true;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الشطرنج'), actions: [
        if (!isNetworkGame)
          IconButton(
            onPressed: () {
              setState(() => playVsBot = !playVsBot);
              _resetGame(notifyPeer: false);
            },
            tooltip:
                playVsBot ? 'التحويل إلى لاعبين محليًا' : 'اللعب ضد الروبوت',
            icon: Icon(
                playVsBot ? Icons.smart_toy_rounded : Icons.people_rounded),
          ),
        IconButton(
            onPressed: history.isEmpty || isNetworkGame ? null : _undo,
            tooltip: 'تراجع',
            icon: const Icon(Icons.undo)),
        IconButton(
            onPressed: _resetGame,
            tooltip: 'لعبة جديدة',
            icon: const Icon(Icons.refresh))
      ]),
      body: SafeArea(
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF192D35), Color(0xFF0C141E)],
            ),
          ),
          child: LayoutBuilder(builder: (context, box) {
            final boardView = Center(child: _buildBoard());
            if (box.maxWidth >= 520 && box.maxWidth > box.maxHeight * 1.4) {
              final statusWidth = (box.maxWidth * .40).clamp(180.0, 270.0);
              return Row(children: [
                Expanded(child: boardView),
                SizedBox(
                  width: statusWidth,
                  child: _fitStatus(statusWidth),
                ),
              ]);
            }
            return Column(children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight * .40),
                child: _fitStatus(box.maxWidth.clamp(0.0, 540.0)),
              ),
              Expanded(child: boardView),
            ]);
          }),
        ),
      ),
    );
  }

  // Keep the board and its status in a fixed viewport. At extreme text
  // sizes or short windows, only the status scales down to its allocation.
  Widget _fitStatus(double width) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topCenter,
        child: SizedBox(width: width, child: _buildStatus()),
      );

  Widget _buildStatus() {
    final checked = _isKingInCheck(turn);
    final notice = checked ? const Color(0xFFFFAA91) : const Color(0xFF91E6CE);
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 540),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A2837),
        border: Border.all(color: const Color(0xFF36525D)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(children: [
              ExcludeSemantics(
                child: Icon(
                  checked ? Icons.warning_amber_rounded : Icons.circle,
                  size: 17,
                  color: checked
                      ? notice
                      : turn == ChessSide.white
                          ? const Color(0xFFFFEBC4)
                          : const Color(0xFF9AB1C3),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: notice,
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text('نقلة $moveCount', style: _chessCaptionStyle),
              Text(
                isNetworkGame
                    ? (localSide == ChessSide.white
                        ? 'أنت تلعب بالأبيض'
                        : 'أنت تلعب بالأسود')
                    : playVsBot
                        ? "ضد الروبوت • المستوى ${settings.botDifficultyTextFor('chess')}"
                        : 'لاعبان على الجهاز',
                style: _chessCaptionStyle,
              ),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 5),
            Text(
              targets.isEmpty ? 'لا توجد نقلة لهذه القطعة' : 'اختر خانة مضيئة',
              style: _chessCaptionStyle,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBoard() {
    final reversed = isNetworkGame && !isHost;
    final checked = _isKingInCheck(turn);
    return Padding(
      padding: const EdgeInsets.all(8),
      child: AspectRatio(
        aspectRatio: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF273C4B),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x99000000), blurRadius: 16, spreadRadius: 1),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Directionality(
                // Arabic chrome must never mirror ordinary chess coordinates.
                textDirection: TextDirection.ltr,
                child: GridView.builder(
                  padding: EdgeInsets.zero,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 8,
                  ),
                  itemCount: 64,
                  itemBuilder: (context, visibleIndex) {
                    final index = reversed ? 63 - visibleIndex : visibleIndex;
                    return _buildSquare(index, visibleIndex, checked);
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSquare(int index, int visibleIndex, bool checked) {
    final row = index ~/ 8, col = index % 8;
    final piece = board[index];
    final kind = piece == null ? null : ChessPieceKind.fromSymbol(piece.symbol);
    final target = targets.contains(index);
    final isSelected = selected == index;
    final inCheck =
        checked && kind == ChessPieceKind.king && piece?.side == turn;
    final lastMove = _displayMoveHistory.lastOrNull;
    final isRecent = index == lastMove?.$1 || index == lastMove?.$2;
    final dark = (row + col).isOdd;
    final file = 'abcdefgh'[col];
    final rank = '${8 - row}';
    final coordinate = '$file$rank';
    final base = dark ? const Color(0xFF437267) : const Color(0xFFEADFC3);
    final squareColor = inCheck
        ? const Color(0xFFCF776C)
        : isSelected
            ? const Color(0xFFF1BE62)
            : isRecent
                ? Color.lerp(base, const Color(0xFFF7DC60), .48)!
                : base;
    final coordinateColor = dark && !isSelected && !isRecent && !inCheck
        ? const Color(0xFFFFF2CC)
        : const Color(0xFF203437);
    final canPlay =
        !_gameFinished && !botThinking && (!isNetworkGame || turn == localSide);
    final accessibleTap = canPlay && (target || piece?.side == turn);
    final label = [
      coordinate,
      if (kind == null)
        'خانة فارغة'
      else
        "${kind.arabicName} ${piece!.side == ChessSide.white ? 'أبيض' : 'أسود'}",
      if (target) piece == null ? 'نقلة متاحة' : 'أخذ قطعة متاح',
      if (isRecent) 'آخر نقلة',
      if (inCheck) 'الملك في كش',
    ].join('، ');
    return Semantics(
      key: ValueKey('chess-square-$coordinate'),
      container: true,
      label: label,
      textDirection: TextDirection.rtl,
      button: accessibleTap,
      selected: isSelected,
      onTap: accessibleTap ? () => _tap(index) : null,
      excludeSemantics: true,
      child: Material(
        color: squareColor,
        child: InkWell(
          onTap: canPlay ? () => _tap(index) : null,
          child: LayoutBuilder(builder: (context, box) {
            final tile = box.maxWidth;
            final coordinateStyle = TextStyle(
              color: coordinateColor,
              fontWeight: FontWeight.w900,
              fontSize: (tile * .3).clamp(8.0, 12.0),
              height: 1,
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                if (visibleIndex % 8 == 0)
                  Positioned(
                    top: 2,
                    left: 2,
                    child: Text(rank,
                        textScaler: TextScaler.noScaling,
                        style: coordinateStyle),
                  ),
                if (visibleIndex ~/ 8 == 7)
                  Positioned(
                    bottom: 2,
                    right: 2,
                    child: Text(file,
                        textScaler: TextScaler.noScaling,
                        style: coordinateStyle),
                  ),
                if (piece != null)
                  Padding(
                    padding: EdgeInsets.all(tile * .12),
                    child: ChessPieceView(
                      symbol: piece.symbol,
                      light: piece.side == ChessSide.white,
                    ),
                  ),
                if (target)
                  Center(
                    child: Container(
                      width: tile * (piece == null ? .26 : .93),
                      height: tile * (piece == null ? .26 : .93),
                      decoration: BoxDecoration(
                        color: piece == null ? const Color(0xFF95F9CE) : null,
                        border: Border.all(
                          color: piece == null
                              ? const Color(0xFF174338)
                              : const Color(0xFF701B29),
                          width: piece == null ? 1.2 : 2.3,
                        ),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                if (inCheck || isSelected)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: inCheck
                            ? const Color(0xFF701B29)
                            : const Color(0xFF774000),
                        width: 2,
                      ),
                    ),
                  ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

class _CastlingRights {
  const _CastlingRights(
      this.whiteKingMoved,
      this.blackKingMoved,
      this.whiteLeftRookMoved,
      this.whiteRightRookMoved,
      this.blackLeftRookMoved,
      this.blackRightRookMoved);
  final bool whiteKingMoved,
      blackKingMoved,
      whiteLeftRookMoved,
      whiteRightRookMoved,
      blackLeftRookMoved,
      blackRightRookMoved;
}
