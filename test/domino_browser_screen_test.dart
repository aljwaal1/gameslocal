import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/domino/domino_game.dart';

class _BrowserConnection extends LocalNetworkCore {
  _BrowserConnection() : super(gameId: 'domino');
  final incoming = StreamController<NetworkMessage>.broadcast();
  final snapshots = <Map<String, dynamic>>[];
  final nativeMessages = <Map<String, dynamic>>[];

  @override
  bool get hasLocalBrowserGuest => true;
  @override
  bool isLocalBrowserPlayer(String id) => id == 'safari';
  @override
  LocalNetworkState get state => const LocalNetworkState(
        mode: LocalNetworkMode.host,
        status: LocalNetworkStatus.connected,
        players: [
          LocalPlayer(id: 'host', name: 'Host', isHost: true),
          LocalPlayer(id: 'safari', name: 'Guest', isHost: false),
        ],
      );
  @override
  Stream<NetworkMessage> get messages => incoming.stream;
  @override
  void publishLocalBrowserState(Map<String, dynamic> payload) {
    snapshots.add(payload);
  }

  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {
    nativeMessages.add(payload);
  }

  void command(
    String operation, {
    int? revision,
    int? left,
    int? right,
    String sender = 'safari',
  }) {
    incoming.add(
      NetworkMessage(
        type: NetworkMessageType.move,
        gameId: 'domino',
        senderId: sender,
        payload: {
          'game': 'domino',
          'action': 'browser_domino_$operation',
          if (revision != null) 'revision': revision,
          if (left != null) 'left': left,
          if (right != null) 'right': right,
        },
      ),
    );
  }

  @override
  void dispose() {
    unawaited(incoming.close());
    super.dispose();
  }
}

Future<dynamic> _mount(
  WidgetTester tester,
  _BrowserConnection connection,
) async {
  addTearDown(connection.dispose);
  await tester.pumpWidget(
    MaterialApp(home: DominoGameScreen(networkCore: connection)),
  );
  return tester.state(find.byType(DominoGameScreen));
}

void main() {
  testWidgets('Safari follows all four native felt palettes without a redeal',
      (tester) async {
    final settings = AppSettingsController.instance;
    final original = settings.tableColorIndex;
    addTearDown(() => settings.setTableColorIndex(original));
    settings.setTableColorIndex(0);
    final connection = _BrowserConnection();
    await _mount(tester, connection);
    final initialRack = connection.snapshots.last['rack'];
    const colors = [
      ['#004d3a', '#08745a'],
      ['#4f2f17', '#79502a'],
      ['#083a66', '#0d6fa6'],
      ['#202733', '#3a4655'],
    ];
    for (var i = 0; i < colors.length; i++) {
      settings.setTableColorIndex(i);
      await tester.pump();
      final view = connection.snapshots.last;
      expect(view['felt'], colors[i]);
      expect(view['rack'], initialRack);
      expect(view.keys, isNot(contains('hostHand')));
      expect(view.keys, isNot(contains('roundSeed')));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Safari receives a private deal and keeps authoritative play and reset',
    (tester) async {
      final connection = _BrowserConnection();
      final dynamic screen = await _mount(tester, connection);
      final initial = connection.snapshots.last;
      expect(
        initial.keys,
        unorderedEquals([
          'action',
          'felt',
          'revision',
          'round',
          'board',
          'rack',
          'hostCount',
          'stockCount',
          'hostScore',
          'guestScore',
          'guestTurn',
          'canDraw',
          'canPass',
          'finished',
          'outcome',
          'points',
          'blocked',
        ]),
      );
      expect(initial['rack'], hasLength(7));
      expect(initial['hostCount'], 7);
      expect(initial['stockCount'], 14);
      screen.setState(() {
        screen.player = <DominoTile>[const DominoTile(2, 5)];
        screen.bot = <DominoTile>[
          const DominoTile(0, 1),
          const DominoTile(2, 6),
        ];
        screen.stock = <DominoTile>[const DominoTile(3, 6)];
        screen.board = <DominoTile>[const DominoTile(2, 2)];
        screen.playerTurn = false;
      });
      connection.command('ready');
      await tester.pump();
      final revision = connection.snapshots.last['revision'] as int;
      connection.command('play', revision: revision, left: 0, right: 1);
      connection.command('play', revision: revision - 1, left: 2, right: 6);
      connection.command(
        'play',
        revision: revision,
        left: 2,
        right: 6,
        sender: 'native',
      );
      connection.command('pass', revision: revision);
      await tester.pump();
      expect(screen.board, hasLength(1));
      expect(connection.snapshots.last['revision'], revision);

      connection.command('draw', revision: revision);
      await tester.pump();
      expect(connection.snapshots.last['stockCount'], 0);
      expect(connection.snapshots.last['rack'], hasLength(3));
      expect(connection.snapshots.last['guestTurn'], true);
      expect(connection.snapshots.last['canPass'], false);
      final next = connection.snapshots.last['revision'] as int;
      connection.command('play', revision: next, left: 2, right: 6);
      await tester.pump();
      expect(connection.snapshots.last['board'], [
        [6, 2],
        [2, 2],
      ]);
      expect(connection.snapshots.last['guestTurn'], false);

      screen.playPlayerTile(const DominoTile(2, 5));
      await tester.pump();
      expect(connection.snapshots.last['outcome'], 'loss');
      expect(connection.snapshots.last['hostScore'], 10);
      expect(connection.snapshots.last['finished'], true);
      screen.nextRound();
      await tester.pump();
      expect(connection.snapshots.last['round'], 2);
      expect(connection.snapshots.last['rack'], hasLength(7));
      expect(connection.snapshots.last['finished'], false);
      expect(connection.nativeMessages, isEmpty);
    },
  );

  testWidgets(
    'Safari can legally pass, and last draw applies blocked-round scoring',
    (tester) async {
      final connection = _BrowserConnection();
      final dynamic screen = await _mount(tester, connection);
      screen.setState(() {
        screen.player = <DominoTile>[const DominoTile(2, 5)];
        screen.bot = <DominoTile>[const DominoTile(0, 1)];
        screen.stock = <DominoTile>[];
        screen.board = <DominoTile>[const DominoTile(2, 2)];
        screen.playerTurn = false;
      });
      connection.command('ready');
      await tester.pump();
      expect(connection.snapshots.last['canPass'], true);
      connection.command(
        'pass',
        revision: connection.snapshots.last['revision'] as int,
      );
      await tester.pump();
      expect(screen.playerTurn, true);
      expect(screen.roundFinished, false);

      screen.setState(() {
        screen.player = <DominoTile>[const DominoTile(5, 5)];
        screen.stock = <DominoTile>[const DominoTile(0, 3)];
        screen.playerTurn = false;
      });
      connection.command(
        'draw',
        revision: connection.snapshots.last['revision'] as int,
      );
      await tester.pump();
      expect(connection.snapshots.last['blocked'], true);
      expect(connection.snapshots.last['outcome'], 'win');
      expect(connection.snapshots.last['guestScore'], 6);
      expect(connection.nativeMessages, isEmpty);
    },
  );
}
