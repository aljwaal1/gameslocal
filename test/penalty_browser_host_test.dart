import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/football/penalty_scene_3d.dart';
import 'package:gameslocal/games/football/professional_penalty_game.dart';

class _BrowserCore extends LocalNetworkCore {
  _BrowserCore() : super(gameId: 'football_penalties');

  final incoming = StreamController<NetworkMessage>.broadcast();
  final snapshots = <Map<String, dynamic>>[];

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
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {}

  void shot(int turn, {int round = 0, String sender = 'safari', num? x}) {
    incoming.add(
      NetworkMessage(
        type: NetworkMessageType.move,
        gameId: gameId,
        senderId: sender,
        payload: {
          'action': 'browser_penalty_shot',
          'round': round,
          'turn': turn,
          'x': x ?? .84,
          'y': .42,
          'power': .8,
          'curve': .1,
          // Intentionally adversarial, ignored even bypassing the room schema.
          'outcome': 'invented',
          'leftGoals': 999,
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

void main() {
  testWidgets('browser can aim only its own turn; native resolves it once', (
    tester,
  ) async {
    final c = _BrowserCore();
    addTearDown(c.dispose);
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    settings.soundEnabled = false;
    addTearDown(() => settings.soundEnabled = sound);

    await tester.pumpWidget(
      MaterialApp(home: ProPenaltyShootoutGameScreen(networkCore: c)),
    );
    await tester.pump();
    expect(c.snapshots.last, containsPair('phase', 'ready'));
    c.shot(0);
    await tester.pump();
    expect(c.snapshots.last, containsPair('turn', 0));
    expect(c.snapshots.length, 1);

    final field = find.byWidgetPredicate(
      (w) =>
          w is CustomPaint &&
          w.painter.runtimeType.toString() == '_ElitePenaltyPainter',
    );
    final area = tester.getRect(field);
    final camera = PenaltyCamera3D(area.size);
    final gesture = await tester.startGesture(
      area.topLeft + camera.project(PenaltyCamera3D.ballSpot),
    );
    await gesture.moveBy(const Offset(0, -25));
    await gesture.moveTo(area.topLeft + camera.goal.center);
    await gesture.up();
    await tester.pump();
    expect(c.snapshots.last, containsPair('phase', 'flying'));
    expect(c.snapshots.last.containsKey('outcome'), isFalse);
    // The ticker's first frame defines elapsed time zero. Pump ordinary
    // frames and stop at the published phase, rather than skipping startup.
    for (var i = 0; i < 150 && c.snapshots.last['phase'] != 'ready'; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(c.snapshots.last, containsPair('phase', 'ready'));
    expect(c.snapshots.last, containsPair('turn', 1));

    final before = c.snapshots.length;
    c.shot(1, sender: 'stranger');
    c.shot(1, round: 3);
    c.shot(1, x: -3);
    await tester.pump();
    expect(c.snapshots.length, before);
    c.shot(1);
    c.shot(1);
    await tester.pump();
    expect(c.snapshots.length, before + 1);
    expect(c.snapshots.last, containsPair('phase', 'flying'));
    expect(c.snapshots.last.containsKey('outcome'), isFalse);
    for (var i = 0; i < 100 && c.snapshots.last['phase'] != 'result'; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    final result = c.snapshots.last;
    expect(result['phase'], 'result');
    expect(result['turn'], 2);
    expect(result['leftShots'], 1);
    expect(result['rightShots'], 1);
    expect(result['outcome'], isIn(['goal', 'save', 'post', 'miss']));
    expect(result['rightGoals'], result['outcome'] == 'goal' ? 1 : 0);
    for (var i = 0; i < 125 && c.snapshots.last['phase'] != 'ready'; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(c.snapshots.last, containsPair('phase', 'ready'));

    await tester.tap(find.byTooltip('مباراة جديدة'));
    await tester.pump();
    expect(c.snapshots.last, containsPair('round', 1));
    expect(c.snapshots.last, containsPair('turn', 0));
    expect(c.snapshots.last, containsPair('rightShots', 0));
    await tester.pumpWidget(const SizedBox());
  });
}
