import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/chess/chess_game.dart';
import 'package:gameslocal/games/chess/chess_piece_view.dart';

class _Peer extends LocalNetworkCore {
  _Peer(this.kind, {this.mode = LocalNetworkMode.host})
      : super(gameId: 'chess');

  final NetworkConnectionKind kind;
  final LocalNetworkMode mode;
  final incoming = StreamController<NetworkMessage>.broadcast();
  final sent = <Map<String, dynamic>>[];
  final browser = <Map<String, dynamic>>[];

  @override
  bool isLocalBrowserPlayer(String id) => id == 'peer';

  @override
  void publishLocalBrowserState(Map<String, dynamic> payload) {
    browser.add(payload);
  }

  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: mode,
        status: LocalNetworkStatus.connected,
        players: const <LocalPlayer>[],
        connectionKind: kind,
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
      senderId: 'peer',
      payload: payload,
    ));
  }

  @override
  void dispose() {
    unawaited(incoming.close());
    super.dispose();
  }
}

const _delay = Duration(milliseconds: 520);

Finder _cell(int square) => find
    .descendant(of: find.byType(GridView), matching: find.byType(InkWell))
    .at(square);

String _symbol(WidgetTester tester, int square) {
  final piece =
      find.descendant(of: _cell(square), matching: find.byType(ChessPieceView));
  return piece.evaluate().isEmpty
      ? ''
      : tester.widget<ChessPieceView>(piece).symbol;
}

Future<void> _move(WidgetTester tester, int from, int to) async {
  await tester.tap(_cell(from));
  await tester.pump();
  await tester.tap(_cell(to));
  await tester.pump();
}

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: ChessGameScreen()));
}

void main() {
  testWidgets('browser gets authoritative legal moves, checkmate and reset',
      (tester) async {
    final core = _Peer(NetworkConnectionKind.local);
    addTearDown(core.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ChessGameScreen(networkCore: core),
    ));
    expect(core.browser.single['moveCount'], 0);
    expect((core.browser.last['board'] as String).length, 64);
    expect(core.browser.last['turn'], 'white');

    // Guest cannot move a host piece, even with otherwise legal coordinates.
    core.receive({'action': 'chess_move', 'from': 53, 'to': 45});
    await tester.pump();
    expect(core.browser, hasLength(1));

    await _move(tester, 53, 45);
    expect(core.browser.last['turn'], 'black');
    expect((core.browser.last['legal'] as List)[12], [20, 28]);
    expect((core.browser.last['legal'] as List)[53], isEmpty);
    expect(core.sent, hasLength(1));
    core.receive({'action': 'chess_move', 'from': 12, 'to': 28});
    await tester.pump();
    await tester.pump();
    expect(core.browser.last['moveCount'], 2);

    await _move(tester, 54, 38);
    expect((core.browser.last['legal'] as List)[3], contains(39));
    core.receive({'action': 'chess_move', 'from': 3, 'to': 39});
    await tester.pump();
    await tester.pump();
    expect(core.browser.last['checked'], true);
    expect(core.browser.last['finished'], true);
    expect(core.browser.last['last'], [3, 39]);
    expect(core.browser.last['message'], startsWith('كش مات'));
    expect(core.sent.every((m) => m['action'] == 'chess_move'), true);

    core.receive({'action': 'browser_chess_state_request'});
    await tester.pump();
    expect(core.browser.last['moveCount'], 4);
    await tester.tap(find.byTooltip('لعبة جديدة'));
    await tester.pump();
    expect(core.browser.last['moveCount'], 0);
    expect(core.browser.last['finished'], false);
    expect(core.browser.last['last'], isNull);
    expect(core.sent.last, {'action': 'chess_reset'});
  });

  testWidgets('browser promotion uses the host queen without a new protocol',
      (tester) async {
    final core = _Peer(NetworkConnectionKind.local);
    addTearDown(core.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ChessGameScreen(networkCore: core),
    ));
    for (final (whiteFrom, whiteTo, blackFrom, blackTo) in [
      (55, 47, 8, 24), // h3, a5
      (47, 39, 24, 32), // h4, a4
      (39, 31, 32, 40), // h5, a3
      (31, 23, 40, 49), // h6, axb2
      (51, 43, 49, 56), // d3, bxa1=Q
    ]) {
      await _move(tester, whiteFrom, whiteTo);
      expect(
          (core.browser.last['legal'] as List)[blackFrom], contains(blackTo));
      core.receive({'action': 'chess_move', 'from': blackFrom, 'to': blackTo});
      await tester.pump();
      await tester.pump();
    }
    expect((core.browser.last['board'] as String)[56], 'q');
    expect(_symbol(tester, 56), '♛');
    expect(core.browser.last['moveCount'], 10);
  });

  for (final kind in NetworkConnectionKind.values) {
    testWidgets('${kind.name} chess keeps turn, reset and payload unchanged',
        (tester) async {
      final core = _Peer(kind);
      addTearDown(core.dispose);
      await tester.pumpWidget(MaterialApp(
        home: ChessGameScreen(networkCore: core),
      ));

      await _move(tester, 52, 36);
      expect(core.sent, [
        {'action': 'chess_move', 'from': 52, 'to': 36},
      ]);
      expect(find.text('دور الأسود'), findsOneWidget);
      await tester.tap(find.byTooltip('تراجع'));
      await tester.pump();
      expect(find.text('نقلة 1'), findsOneWidget);
      await _move(tester, 12, 28);
      expect(_symbol(tester, 12), '♟');
      core.receive({'action': 'chess_move', 'from': 12, 'to': 28});
      await tester.pump();
      await tester.pump();
      expect(_symbol(tester, 28), '♟');
      expect(find.text('دور الأبيض'), findsOneWidget);
      expect(core.sent, hasLength(1));

      await tester.tap(find.byTooltip('لعبة جديدة'));
      await tester.pump();
      expect(core.sent.last, {'action': 'chess_reset'});
      expect(find.text('نقلة 0'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final kind in NetworkConnectionKind.values) {
    testWidgets(
        '${kind.name} guest rotates the board but sends canonical moves',
        (tester) async {
      final core = _Peer(kind, mode: LocalNetworkMode.client);
      addTearDown(core.dispose);
      await tester.pumpWidget(MaterialApp(
        home: ChessGameScreen(networkCore: core),
      ));
      final e7 = find.byKey(const ValueKey('chess-square-e7'));
      final e5 = find.byKey(const ValueKey('chess-square-e5'));
      expect(tester.getCenter(e7).dy, greaterThan(tester.getCenter(e5).dy));
      expect(find.text('أنت تلعب بالأسود'), findsOneWidget);
      await tester.tap(e7);
      await tester.pump();
      expect(core.sent, isEmpty);
      expect(find.text('اختر خانة مضيئة'), findsNothing);
      core.receive({'action': 'chess_move', 'from': 52, 'to': 36});
      await tester.pump();
      await tester.pump();
      await tester.tap(e7);
      await tester.pump();
      await tester.tap(e5);
      await tester.pump();
      expect(core.sent.single, {'action': 'chess_move', 'from': 12, 'to': 28});
      expect(find.text('نقلة 2'), findsOneWidget);
    });
  }

  testWidgets('garbled remote coordinates do not corrupt the round',
      (tester) async {
    final core =
        _Peer(NetworkConnectionKind.local, mode: LocalNetworkMode.client);
    addTearDown(core.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ChessGameScreen(networkCore: core),
    ));
    for (final from in [64, -1, '52', 52.8, double.nan]) {
      core.receive({'action': 'chess_move', 'from': from, 'to': 36});
      await tester.pump();
      await tester.pump();
      expect(find.text('نقلة 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    core.receive({'action': 'chess_move', 'from': 52, 'to': 36});
    await tester.pump();
    await tester.pump();
    expect(find.text('نقلة 1'), findsOneWidget);
  });

  testWidgets('robot status and board fit a narrow screen with larger text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.3)),
        child: child!,
      ),
      home: const ChessGameScreen(),
    ));
    await _move(tester, 52, 36);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(GridView)).width, lessThanOrEqualTo(320));
    await tester.pump(_delay);
    expect(find.text('نقلة 2'), findsOneWidget);
  });

  testWidgets('robot undo during delay restores white and cancels stale move',
      (tester) async {
    await _open(tester);
    await _move(tester, 52, 36); // e2–e4
    expect(_symbol(tester, 36), '♙');
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(find.text('نقلة 0'), findsOneWidget);
    expect(_symbol(tester, 52), '♙');
    expect(_symbol(tester, 36), isEmpty);

    await _move(tester, 51, 35); // d2–d4 before old timer expires
    await tester.pump(const Duration(milliseconds: 121));
    expect(find.text('نقلة 1'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 399));
    expect(find.text('نقلة 2'), findsOneWidget);
    expect(find.text('دور الأبيض'), findsOneWidget);
  });

  testWidgets('robot undo after response restores both moves', (tester) async {
    await _open(tester);
    final original = List.generate(64, (i) => _symbol(tester, i));
    await _move(tester, 52, 36);
    await tester.pump(_delay);
    expect(find.text('نقلة 2'), findsOneWidget);
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(find.text('نقلة 0'), findsOneWidget);
    expect(find.text('دور الأبيض'), findsOneWidget);
    expect(List.generate(64, (i) => _symbol(tester, i)), original);
  });

  testWidgets('new game replaces pending robot delay', (tester) async {
    await _open(tester);
    await _move(tester, 52, 36);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('لعبة جديدة'));
    await tester.pump();
    await _move(tester, 51, 35);
    await tester.pump(const Duration(milliseconds: 121));
    expect(find.text('نقلة 1'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 399));
    expect(find.text('نقلة 2'), findsOneWidget);
  });

  testWidgets('changing mode invalidates pending robot even on black turn',
      (tester) async {
    await _open(tester);
    await _move(tester, 52, 36);
    await tester.tap(find.byTooltip('التحويل إلى لاعبين محليًا'));
    await tester.pump();
    await _move(tester, 51, 35);
    await tester.pump(_delay);
    expect(find.text('نقلة 1'), findsOneWidget);
    expect(find.text('دور الأسود'), findsOneWidget);

    await _move(tester, 12, 28);
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(find.text('نقلة 1'), findsOneWidget);
    expect(_symbol(tester, 12), '♟');
    expect(_symbol(tester, 28), isEmpty);
  });

  testWidgets('pending robot is canceled when leaving chess', (tester) async {
    await _open(tester);
    await _move(tester, 52, 36);
    await tester.pumpWidget(const SizedBox.shrink());
    // Flutter requires no pending timer to remain at test end.
  });
}
