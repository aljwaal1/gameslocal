import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/audio_feedback.dart';

import 'domino_blocked_result.dart';
import 'domino_starting_player.dart';
import 'domino_turn_order.dart';
import 'domino_tile_view.dart';

class DominoFourPlayerScreen extends StatefulWidget {
  const DominoFourPlayerScreen({super.key});

  @override
  State<DominoFourPlayerScreen> createState() => _DominoFourPlayerScreenState();
}

class _DominoFourPlayerScreenState extends State<DominoFourPlayerScreen> {
  final turns = DominoTurnOrder(playerCount: 4);
  List<List<_Tile>> hands = [];
  final List<_Tile> board = [];
  int? left, right;
  int consecutivePasses = 0;
  bool gameFinished = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    _newGame();
  }

  void _newGame() {
    final deck = <_Tile>[
      for (var a = 0; a <= 6; a++)
        for (var b = a; b <= 6; b++) _Tile(a, b),
    ]..shuffle(Random());
    hands = List.generate(
      4,
      (player) => deck.sublist(player * 7, player * 7 + 7),
    );
    final startingPlayer = selectDominoStartingPlayer(
      hands
          .map(
            (hand) =>
                hand.map((tile) => (tile.a, tile.b)).toList(growable: false),
          )
          .toList(growable: false),
    );
    board.clear();
    left = null;
    right = null;
    turns.reset(startingPlayer: startingPlayer);
    consecutivePasses = 0;
    gameFinished = false;
    message = 'يبدأ اللاعب ${startingPlayer + 1} لأنه يحمل أقوى قطعة';
    if (mounted) setState(() {});
  }

  bool _legal(_Tile tile) =>
      board.isEmpty ||
      tile.a == left ||
      tile.b == left ||
      tile.a == right ||
      tile.b == right;

  void _finishBlockedGame() {
    final result = calculateDominoBlockedResult(
      hands
          .map(
            (hand) =>
                hand.map((tile) => tile.a + tile.b).toList(growable: false),
          )
          .toList(growable: false),
    );
    gameFinished = true;
    final scores = List.generate(
      result.points.length,
      (index) => 'اللاعب ${index + 1}: ${result.points[index]}',
    ).join('، ');
    message = result.winners.length == 1
        ? 'أُغلقت اللعبة — فاز اللاعب ${result.winners.first} بأقل مجموع (${result.bestScore}). $scores'
        : 'أُغلقت اللعبة — تعادل اللاعبون ${result.winners.join(' و ')} بأقل مجموع (${result.bestScore}). $scores';
  }

  void _play(_Tile tile) {
    if (gameFinished) return;
    if (!_legal(tile)) {
      GameFeedback.error(GameAudioTheme.domino);
      setState(() => message = 'هذه القطعة لا تناسب طرفي السلسلة');
      return;
    }
    setState(() {
      hands[turns.currentPlayer].remove(tile);
      if (board.isEmpty) {
        board.add(tile);
        left = tile.a;
        right = tile.b;
      } else if (tile.a == left) {
        board.insert(0, _Tile(tile.b, tile.a));
        left = tile.b;
      } else if (tile.b == left) {
        board.insert(0, tile);
        left = tile.a;
      } else if (tile.a == right) {
        board.add(tile);
        right = tile.b;
      } else {
        board.add(_Tile(tile.b, tile.a));
        right = tile.a;
      }
      consecutivePasses = 0;
      if (hands[turns.currentPlayer].isEmpty) {
        gameFinished = true;
        message = 'فاز اللاعب ${turns.currentPlayer + 1}!';
        GameFeedback.win(GameAudioTheme.domino);
        return;
      }
      turns.next();
      message = 'دور اللاعب ${turns.currentPlayer + 1}';
      GameFeedback.move(GameAudioTheme.domino);
    });
  }

  void _pass() {
    if (gameFinished) return;
    if (hands[turns.currentPlayer].any(_legal)) {
      GameFeedback.error(GameAudioTheme.domino);
      setState(() => message = 'لديك قطعة صالحة، لا يمكنك التمرير');
      return;
    }
    setState(() {
      consecutivePasses++;
      if (consecutivePasses >= 4) {
        _finishBlockedGame();
        return;
      }
      turns.next();
      message = 'تم التمرير — دور اللاعب ${turns.currentPlayer + 1}';
      GameFeedback.tap(GameAudioTheme.domino);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF11241F),
        appBar: AppBar(
          title: const Text('دومينو | ٤ لاعبين'),
          backgroundColor: const Color(0xFF17251F),
          foregroundColor: Colors.white,
          actions: [
            IconButton(
                onPressed: _newGame,
                tooltip: 'لعبة جديدة',
                icon: const Icon(Icons.refresh)),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(builder: (context, constraints) {
            final wide =
                constraints.maxWidth >= 540 && constraints.maxHeight < 500;
            final status = Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                for (var i = 0; i < 4; i++)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      decoration: BoxDecoration(
                        color: !gameFinished && i == turns.currentPlayer
                            ? const Color(0xFF21624C)
                            : const Color(0xFF203931),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text('${i + 1}  •  ${hands[i].length}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800)),
                    ),
                  ),
              ]),
              const SizedBox(height: 5),
              Semantics(
                  liveRegion: true,
                  child: Text(message,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Color(0xFFD9F3E5),
                          fontWeight: FontWeight.w800))),
            ]);
            final table = Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topRight,
                  end: Alignment.bottomLeft,
                  colors: [Color(0xFF286457), Color(0xFF113C33)],
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFF619486)),
              ),
              child: Column(children: [
                Row(
                    textDirection: TextDirection.ltr,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('يسار: ${left ?? '—'}',
                          style: const TextStyle(color: Colors.white70)),
                      Text('يمين: ${right ?? '—'}',
                          style: const TextStyle(color: Colors.white70)),
                    ]),
                Expanded(
                    child: Center(
                  child: board.isEmpty
                      ? const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('ابدأ بقطعة من يدك',
                              style: TextStyle(color: Colors.white70)))
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: SizedBox(
                              width: wide ? 250 : 330,
                              child: Wrap(
                                textDirection: TextDirection.ltr,
                                alignment: WrapAlignment.center,
                                spacing: 2,
                                runSpacing: 2,
                                children: [
                                  for (final tile in board)
                                    _tile(tile, false, compact: true)
                                ],
                              ))),
                )),
              ]),
            );
            final hand = SizedBox(
              height: wide ? 61 : 71,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (!gameFinished)
                      for (final tile in hands[turns.currentPlayer])
                        _tile(tile, true, compact: true),
                  ]),
                ),
              ),
            );
            final handLabel = Text(
              gameFinished
                  ? 'انتهت اللعبة'
                  : 'قطع اللاعب ${turns.currentPlayer + 1}',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w800),
            );
            final pass = OutlinedButton(
              style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB3F3D9)),
              onPressed: gameFinished || hands[turns.currentPlayer].any(_legal)
                  ? null
                  : _pass,
              child: const Text('تمرير الدور'),
            );
            final controls = Row(children: [
              Expanded(child: pass),
              const SizedBox(width: 6),
              Expanded(
                  child: FilledButton(
                onPressed: _newGame,
                child: const Text('لعبة جديدة'),
              )),
            ]);
            return Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              child: wide
                  ? Row(children: [
                      Expanded(child: table),
                      const SizedBox(width: 8),
                      SizedBox(
                          width: 258,
                          child: Column(children: [
                            Flexible(
                                child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child:
                                        SizedBox(width: 258, child: status))),
                            handLabel,
                            hand,
                            controls,
                          ])),
                    ])
                  : Column(children: [
                      status,
                      const SizedBox(height: 5),
                      Expanded(child: table),
                      const SizedBox(height: 5),
                      handLabel,
                      hand,
                      controls,
                    ]),
            );
          }),
        ),
      );

  Widget _tile(_Tile tile, bool inHand, {bool compact = false}) {
    final playable = inHand && _legal(tile);
    return Padding(
      padding: EdgeInsets.all(compact ? 2 : 4),
      child: InkWell(
        onTap: playable ? () => _play(tile) : null,
        borderRadius: BorderRadius.circular(9),
        child: DominoTileView(
          tile: DominoTile(tile.a, tile.b),
          compact: compact,
          playable: playable,
          horizontal: !inHand,
        ),
      ),
    );
  }
}

class _Tile {
  const _Tile(this.a, this.b);

  final int a;
  final int b;
}
