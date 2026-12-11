import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/iphone_game_bridge.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/checkers/checkers_game.dart';
import 'package:gameslocal/games/line_games/line_games.dart';
import 'package:gameslocal/games/xo/xo_game.dart';

class _Bridge extends IphoneGameBridge {
  _Bridge() : super(html: '');
  static const first = IphoneWebPlayer(id: 'first', name: 'الأول');
  static const second = IphoneWebPlayer(id: 'second', name: 'الثاني');
  final views = <String, Map<String, dynamic>>{};

  @override
  Future<String> start() async => 'http://localhost:40448/';

  void connect() => players.add([first, second]);

  @override
  void broadcastToPlayers(Map<String, dynamic> Function(String) project) {
    for (final p in [first, second]) {
      views[p.id] = project(p.id);
    }
  }

  void tap(String id, int row, int col) {
    events.add(IphoneWebEvent(
      playerId: id,
      type: 'tap',
      data: {'row': row, 'col': col},
    ));
  }

  void xo(String id, String action, [int? index]) => events.add(IphoneWebEvent(
        playerId: id,
        type: action,
        data: {if (index != null) 'index': index},
      ));
}

class _Host extends LocalNetworkCore {
  _Host(String gameId, {bool hasNative = false}) : super(gameId: gameId) {
    if (hasNative)
      roster.add(const LocalPlayer(id: 'native', name: 'ضيف', isHost: false));
  }

  final snapshots = <Map<String, dynamic>>[];
  final roster = <LocalPlayer>[
    const LocalPlayer(id: 'host', name: 'مضيف', isHost: true)
  ];
  final updates = StreamController<LocalNetworkState>.broadcast();
  final incoming = StreamController<NetworkMessage>.broadcast();
  @override
  String get localPlayerId => 'host';
  @override
  Stream<LocalNetworkState> get stateStream => updates.stream;
  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: LocalNetworkMode.host,
        status: LocalNetworkStatus.connected,
        players: List.of(roster),
      );
  @override
  Stream<NetworkMessage> get messages => incoming.stream;
  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) =>
      snapshots.add(payload);
  void leave() {
    roster.removeWhere((p) => p.id == 'native');
    updates.add(state);
  }

  @override
  void dispose() {
    unawaited(updates.close());
    unawaited(incoming.close());
    super.dispose();
  }
}

void main() {
  setUp(() {
    final settings = AppSettingsController.instance;
    final old = settings.soundEnabled;
    settings.soundEnabled = false;
    addTearDown(() => settings.soundEnabled = old);
  });

  testWidgets('one Safari Black seat; final Android move publishes the result',
      (tester) async {
    final core = _Host('checkers');
    final web = _Bridge();
    addTearDown(core.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CheckersGameScreen(
      networkCore: core,
      iphoneBridgeFactory: () => web,
    )));
    web.connect();
    await tester.pumpAndSettle();
    await tester.tap(find.text('بدء اللعبة'));
    await tester.pump();

    final dynamic game = tester.state(find.byType(CheckersGameScreen));
    game.tapCell(5, 0);
    game.tapCell(4, 1);
    await tester.pump();
    expect(web.views['first']!['canPlay'], true);
    expect(web.views['second']!['canPlay'], false);
    expect(web.views['second']!['sources'], isEmpty);

    web.tap('first', 2, 0);
    web.tap('first', 3, 1);
    await tester.pump();
    expect(web.views['first']!['redTurn'], true);

    final board = game.board as List<List<Piece>>;
    for (final row in board) {
      row.fillRange(0, 8, Piece.empty);
    }
    board[5][0] = Piece.red;
    board[4][1] = Piece.black;
    game.tapCell(5, 0);
    game.tapCell(3, 2);
    await tester.pumpAndSettle();
    expect(web.views['first']!['finished'], true);
    expect(web.views['first']!['blackCount'], 0);
    expect(web.views['first']!['message'], startsWith('فاز الأحمر'));
    expect(web.views['second']!['canPlay'], false);
  });

  testWidgets('Safari table tracks Android settings without changing the board',
      (tester) async {
    final settings = AppSettingsController.instance;
    final original = settings.tableColorIndex;
    addTearDown(() => settings.setTableColorIndex(original));
    settings.setTableColorIndex(0);
    final core = _Host('checkers');
    final web = _Bridge();
    addTearDown(core.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CheckersGameScreen(
      networkCore: core,
      iphoneBridgeFactory: () => web,
    )));
    web.connect();
    await tester.pumpAndSettle();
    final initialBoard = web.views['first']!['board'];
    const colors = ['#073b3a', '#6b4f2a', '#1e3a8a', '#111827'];
    for (var i = 0; i < colors.length; i++) {
      settings.setTableColorIndex(i);
      await tester.pump();
      expect(web.views['first']!['tableColor'], colors[i]);
      expect(web.views['second']!['tableColor'], colors[i]);
      expect(web.views['first']!['board'], initialBoard);
      expect(web.views['second']!['canPlay'], false);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('existing native Black is not replaced by Safari',
      (tester) async {
    final core = _Host('checkers', hasNative: true);
    final web = _Bridge();
    addTearDown(core.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CheckersGameScreen(
      networkCore: core,
      iphoneBridgeFactory: () => web,
    )));
    web.connect();
    await tester.pump();
    final dynamic game = tester.state(find.byType(CheckersGameScreen));
    game.tapCell(5, 0);
    game.tapCell(4, 1);
    await tester.pump();
    expect(web.views['first']!['seat'], false);
    expect(web.views['first']!['canPlay'], false);
    expect(core.snapshots.single['toRow'], 4);
  });

  testWidgets('legal light-square checkers move is accessible on Android',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CheckersGameScreen()));
    final rect = tester.getRect(find.byType(GridView));
    Offset cell(int row, int col) =>
        rect.topLeft +
        Offset((col + .5) * rect.width / 8, (row + .5) * rect.height / 8);
    await tester.tapAt(cell(5, 1));
    await tester.pump();
    await tester.tapAt(cell(4, 0));
    final dynamic game = tester.state(find.byType(CheckersGameScreen));
    expect(game.board[4][0], Piece.red);
    expect(game.board[5][1], Piece.empty);
  });

  testWidgets('XO exposes finished-round reset to the seated Safari player',
      (tester) async {
    final core = _Host('xo');
    final web = _Bridge();
    addTearDown(core.dispose);
    await tester.pumpWidget(MaterialApp(
        home: XoGameScreen(
      networkCore: core,
      iphoneBridgeFactory: () => web,
    )));
    web.connect();
    await tester.pumpAndSettle();
    await tester.tap(find.text('بدء اللعبة'));
    await tester.pump();
    final board = find.descendant(
        of: find.byType(GridView), matching: find.byType(InkWell));
    await tester.tap(board.at(0));
    await tester.pump();
    expect(web.views['first']!['canReset'], false);
    web.xo('first', 'move', 3);
    await tester.pump();
    await tester.tap(board.at(1));
    await tester.pump();
    web.xo('first', 'move', 4);
    await tester.pump();
    await tester.tap(board.at(2));
    await tester.pump();
    expect(web.views['first']!['canReset'], true);
    expect(web.views['second']!['canReset'], false);
    web.xo('first', 'reset');
    await tester.pump();
    expect(web.views['first']!['cells'], everyElement(''));
    expect(web.views['first']!['xWins'], 1);
  });

  for (final kind in LineGameKind.values) {
    testWidgets('${kind.name} preserves owners and stops on seated departure',
        (tester) async {
      final core = _Host(
          kind == LineGameKind.dotsBoxes ? 'dots_boxes' : 'sheikh_beard',
          hasNative: true);
      addTearDown(core.dispose);
      await tester.pumpWidget(
          MaterialApp(home: LineGameScreen(kind: kind, networkCore: core)));
      await tester.tap(find.text('بدء اللعبة'));
      await tester.pump();
      final board = tester.getRect(find
          .byWidgetPredicate(
            (widget) => widget is CustomPaint && widget.painter != null,
          )
          .last);
      final logical = kind == LineGameKind.sheikhBeard
          ? const Offset(350, 65)
          : const Offset(130, 75);
      await tester.tapAt(board.topLeft + logical * (board.width / 700));
      await tester.pump();
      expect(core.snapshots.last['turnId'], 'native');
      core.incoming.add(NetworkMessage(
        type: NetworkMessageType.move,
        gameId: core.gameId,
        senderId: 'native',
        payload: {
          'action': 'line_move',
          'index': kind == LineGameKind.sheikhBeard ? 1 : 59,
        },
      ));
      await tester.pump();
      final key = kind == LineGameKind.sheikhBeard ? 'points' : 'edges';
      expect(
          (core.snapshots.last[key] as List)
              .any((p) => p['ownerId'] == 'native'),
          true);
      final before = core.snapshots.last;
      core.leave();
      await tester.pump();
      expect(core.snapshots.last['interrupted'], true);
      expect(core.snapshots.last['finished'], false);
      expect(core.snapshots.last[key], before[key]);
      expect(core.snapshots.last['players'], before['players']);
      final pushes = core.snapshots.length;
      await tester.tapAt(board.topLeft + logical * (board.width / 700));
      await tester.pump();
      expect(core.snapshots.length, pushes);
    });
  }
}
