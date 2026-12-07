import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/domino/domino_game.dart';

class _Connection extends LocalNetworkCore {
  _Connection(this.side) : super(gameId: 'domino');

  final LocalNetworkMode side;
  final incoming = StreamController<NetworkMessage>.broadcast();
  final sent = <Map<String, dynamic>>[];

  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: side,
        status: LocalNetworkStatus.connected,
        players: const <LocalPlayer>[
          LocalPlayer(id: 'host', name: 'المضيف', isHost: true),
          LocalPlayer(id: 'client', name: 'الضيف', isHost: false),
        ],
      );
  @override
  Stream<NetworkMessage> get messages => incoming.stream;

  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {
    sent.add(payload);
  }

  void receive(Map<String, dynamic> payload) {
    incoming.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: gameId,
      senderId: side == LocalNetworkMode.host ? 'client' : 'host',
      payload: payload,
    ));
  }

  @override
  void dispose() {
    unawaited(incoming.close());
    super.dispose();
  }
}

Future<dynamic> _mount(WidgetTester tester, {LocalNetworkCore? core}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.3)),
      child: child!,
    ),
    home: DominoGameScreen(networkCore: core),
  ));
  return tester.state(find.byType(DominoGameScreen));
}

Future<void> _sync(WidgetTester tester, _Connection core) async {
  core.receive(core.side == LocalNetworkMode.host
      ? {'game': 'domino', 'action': 'stateRequest'}
      : {'game': 'domino', 'action': 'start', 'round': 1, 'seed': 23});
  await tester.pump();
}

Finder _playableTile(DominoTile tile) => find.byWidgetPredicate((widget) =>
    widget is DominoTileView && widget.tile == tile && widget.playable);

String _displayedScore(WidgetTester tester, String name) {
  final panel = find.ancestor(
    of: find.text(name),
    matching: find.byType(AnimatedContainer),
  );
  return tester
      .widgetList<Text>(find.descendant(of: panel, matching: find.byType(Text)))
      .elementAt(1)
      .data!;
}

Future<void> _fixture(
  WidgetTester tester,
  dynamic state, {
  required List<DominoTile> host,
  required List<DominoTile> guest,
  required List<DominoTile> board,
  List<DominoTile>? stock,
  bool hostTurn = true,
}) async {
  state.setState(() {
    state.player = host;
    state.bot = guest;
    state.stock = stock ?? <DominoTile>[];
    state.board = board;
    state.playerTurn = hostTurn;
  });
  await tester.pump();
}

void main() {
  testWidgets('actions communicate when pass and stock cannot be used',
      (tester) async {
    final core = _Connection(LocalNetworkMode.host);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    await _sync(tester, core);
    await _fixture(tester, state,
        host: [const DominoTile(2, 5)],
        guest: [const DominoTile(2, 6)],
        board: [const DominoTile(2, 3)]);
    final pass = find.ancestor(
        of: find.text('تمرير'), matching: find.byType(OutlinedButton));
    final draw = find.ancestor(
        of: find.text('سحب (0)'), matching: find.byType(FilledButton));
    expect(tester.widget<OutlinedButton>(pass).onPressed, isNull);
    expect(tester.widget<FilledButton>(draw).onPressed, isNull);
    await _fixture(tester, state,
        host: [const DominoTile(1, 5)],
        guest: [const DominoTile(2, 6)],
        board: [const DominoTile(2, 3)]);
    expect(tester.widget<OutlinedButton>(pass).onPressed, isNotNull);
  });

  testWidgets('received last draw ends a blocked round even without a pass',
      (tester) async {
    final core = _Connection(LocalNetworkMode.host);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    await _sync(tester, core);
    await _fixture(tester, state,
        host: [const DominoTile(5, 5)],
        guest: [const DominoTile(0, 1)],
        board: [const DominoTile(2, 2)],
        stock: [const DominoTile(0, 3)],
        hostTurn: false);
    core.receive({'game': 'domino', 'action': 'draw'});
    await tester.pump();
    expect(state.roundFinished, isTrue);
    expect(_displayedScore(tester, 'الضيف'), '6');
  });

  testWidgets('taking the last stock tile ends a blocked round locally',
      (tester) async {
    final core = _Connection(LocalNetworkMode.host);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    await _sync(tester, core);
    core.sent.clear();
    await _fixture(tester, state,
        host: [const DominoTile(0, 1)],
        guest: [const DominoTile(5, 5)],
        board: [const DominoTile(2, 2)],
        stock: [const DominoTile(0, 3)]);
    await tester.tap(find.text('سحب (1)'));
    await tester.pump();
    expect(core.sent, [
      {'game': 'domino', 'action': 'draw'},
    ]);
    expect(state.roundFinished, isTrue);
    expect(_displayedScore(tester, 'أنت'), '6');
  });

  testWidgets('guest has no independent deal while waiting for host start',
      (tester) async {
    final core = _Connection(LocalNetworkMode.client);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    expect(state.localHand, isEmpty);
    expect(state.isLocalTurn, isFalse);
    await tester.tap(find.text('تمرير'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(core.sent, [
      {'game': 'domino', 'action': 'stateRequest'},
    ]);

    core.receive({'game': 'domino', 'action': 'start', 'round': 1, 'seed': 23});
    await tester.pump();
    expect(state.localHand, hasLength(7));
    expect(state.stock, hasLength(14));
    final startingTile =
        (state.playerTurn == true ? state.player : state.sortedPlayerHand).first
            as DominoTile;
    expect(core.sent.last, {'game': 'domino', 'action': 'stateRequest'});
    if (state.playerTurn == true) {
      core.receive({
        'game': 'domino',
        'action': 'play',
        'left': startingTile.left,
        'right': startingTile.right,
      });
      await tester.pump();
    } else {
      await tester.pump();
      expect(_playableTile(startingTile), findsOneWidget,
          reason: tester
              .widgetList<DominoTileView>(find.byType(DominoTileView))
              .map((tile) => (tile.tile, tile.playable))
              .toList()
              .toString());
      await tester.tap(_playableTile(startingTile));
      await tester.pump();
    }
    expect(state.board, hasLength(1));
  });

  testWidgets('host sends the canonical seed before the first played tile',
      (tester) async {
    final core = _Connection(LocalNetworkMode.host);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    var seed = 0;
    do {
      state.startRound(seed: seed++);
    } while (state.playerTurn != true);
    await tester.pump();
    final tile = state.sortedPlayerHand.first as DominoTile;

    expect(state.isLocalTurn, isFalse);
    expect(_playableTile(tile), findsNothing);
    expect(core.sent, isEmpty);

    await tester.pump(const Duration(milliseconds: 250));
    expect(state.isLocalTurn, isFalse);
    expect(core.sent.single['action'], 'start');
    core.sent.clear();

    await _sync(tester, core);
    expect(state.isLocalTurn, isTrue);
    await tester.pump();
    expect(_playableTile(tile), findsOneWidget,
        reason: tester
            .widgetList<DominoTileView>(find.byType(DominoTileView))
            .map((tile) => (tile.tile, tile.playable))
            .toList()
            .toString());
    await tester.tap(_playableTile(tile));
    await tester.pump();
    expect(core.sent, [
      {
        'game': 'domino',
        'action': 'start',
        'round': 1,
        'seed': state.roundSeed
      },
      {
        'game': 'domino',
        'action': 'play',
        'left': tile.left,
        'right': tile.right
      },
    ]);
  });

  testWidgets('bot opening remains scheduled for the selected starting seat',
      (tester) async {
    final state = await _mount(tester);
    var seed = 0;
    do {
      state.startRound(seed: seed++);
    } while (state.playerTurn == true);
    await tester.pump(const Duration(milliseconds: 499));
    expect(state.board, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(state.board, hasLength(1));
    expect(state.playerTurn, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest receives a terminal pass and records the same points',
      (tester) async {
    final core = _Connection(LocalNetworkMode.client);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    await _sync(tester, core);
    await _fixture(tester, state,
        host: [const DominoTile(5, 5)],
        guest: [const DominoTile(0, 1)],
        board: [const DominoTile(2, 2)]);
    core.receive({'game': 'domino', 'action': 'pass'});
    await tester.pump();
    expect(state.roundFinished, isTrue);
    expect(_displayedScore(tester, 'أنت'), '9');
    expect(_displayedScore(tester, 'المضيف'), '0');
    expect(find.textContaining('فزت بـ 9'), findsOneWidget);
  });

  testWidgets('host reset publishes the authoritative seed and round',
      (tester) async {
    final core = _Connection(LocalNetworkMode.host);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    await _sync(tester, core);
    core.sent.clear();
    await tester.tap(find.byTooltip('إعادة المباراة'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(core.sent, [
      {
        'game': 'domino',
        'action': 'start',
        'round': 1,
        'seed': state.roundSeed
      },
    ]);
  });

  testWidgets('duplicate start does not erase the guest’s current round',
      (tester) async {
    final core = _Connection(LocalNetworkMode.client);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    final start = {'game': 'domino', 'action': 'start', 'round': 1, 'seed': 23};
    core.receive(start);
    await tester.pump();
    final tile = const DominoTile(0, 1);
    await _fixture(tester, state,
        host: [const DominoTile(6, 6)],
        guest: [const DominoTile(1, 2)],
        board: [tile]);
    core.receive(start);
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.board, [tile]);
    expect(core.sent, [
      {'game': 'domino', 'action': 'stateRequest'},
    ]);
  });

  testWidgets('a pending robot cannot move in a fresh human round',
      (tester) async {
    final state = await _mount(tester);
    final tile = const DominoTile(6, 6);
    await _fixture(tester, state,
        host: [tile, const DominoTile(0, 0)],
        guest: [const DominoTile(4, 6)],
        board: []);
    await tester.tap(_playableTile(tile));
    await tester.pump();
    expect(state.board, hasLength(1));

    int seed = 0;
    do {
      state.startRound(seed: seed++);
    } while (state.playerTurn != true);
    await tester.pump(const Duration(milliseconds: 551));
    expect(state.board, isEmpty);
    expect(state.playerTurn, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving domino cancels the human-move robot reply',
      (tester) async {
    final state = await _mount(tester);
    final tile = const DominoTile(6, 6);
    await _fixture(tester, state,
        host: [tile, const DominoTile(0, 0)],
        guest: [const DominoTile(4, 6)],
        board: []);
    await tester.tap(_playableTile(tile));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 550));
    expect(tester.takeException(), isNull);
  });

  testWidgets('LAN guest closes a blocked round on the host’s played tile',
      (tester) async {
    final core = _Connection(LocalNetworkMode.client);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    await _sync(tester, core);
    final move = const DominoTile(2, 6);
    await _fixture(tester, state,
        host: [move, const DominoTile(5, 5)],
        guest: [const DominoTile(0, 1)],
        board: [const DominoTile(2, 2)]);
    // Playing 2|6 leaves 6/2; neither side has one and the stock is empty.
    core.receive({'game': 'domino', 'action': 'play', 'left': 2, 'right': 6});
    await tester.pump();
    expect(state.roundFinished, isTrue);
    expect(_displayedScore(tester, 'أنت'), '9');
    expect(_displayedScore(tester, 'المضيف'), '0');
    expect(find.textContaining('فزت بـ 9'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a terminal pass is transmitted and credited to the guest',
      (tester) async {
    final core = _Connection(LocalNetworkMode.host);
    addTearDown(core.dispose);
    final state = await _mount(tester, core: core);
    await _sync(tester, core);
    core.sent.clear();
    await _fixture(tester, state,
        host: [const DominoTile(5, 5)],
        guest: [const DominoTile(0, 1)],
        board: [const DominoTile(2, 2)]);
    await tester.tap(find.text('تمرير'));
    await tester.pump();
    expect(core.sent, [
      {'game': 'domino', 'action': 'pass'},
    ]);
    expect(state.roundFinished, isTrue);
    expect(_displayedScore(tester, 'الضيف'), '9');
  });

  testWidgets('startup requests are not sent after leaving the screen',
      (tester) async {
    final core = _Connection(LocalNetworkMode.client);
    addTearDown(core.dispose);
    await _mount(tester, core: core);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 301));
    expect(core.sent, isEmpty);
  });
}
