import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/line_games/line_games.dart';

class _LineGuest extends LocalNetworkCore {
  _LineGuest(LineGameKind kind)
      : super(
            gameId: kind == LineGameKind.sheikhBeard
                ? 'sheikh_beard'
                : 'dots_boxes');

  final incoming = StreamController<NetworkMessage>.broadcast();
  final moves = <Map<String, dynamic>>[];

  @override
  String get localPlayerId => 'guest';

  @override
  LocalNetworkState get state => const LocalNetworkState(
        mode: LocalNetworkMode.client,
        status: LocalNetworkStatus.connected,
        players: [
          LocalPlayer(id: 'host', name: 'المضيف', isHost: true),
          LocalPlayer(id: 'guest', name: 'الضيف', isHost: false),
        ],
      );

  @override
  Stream<NetworkMessage> get messages => incoming.stream;

  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {
    moves.add(payload);
  }

  void finish({
    required int hostScore,
    required int guestScore,
    String? browserName,
    String message = 'الدور: الضيف',
  }) {
    incoming.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: gameId,
      senderId: 'host',
      payload: {
        'action': 'line_state',
        'turnIndex': 1,
        'finished': true,
        'message': message,
        'players': [
          {'id': 'host', 'score': hostScore},
          {'id': 'guest', 'score': guestScore},
          if (browserName != null)
            {'id': 'browser', 'name': browserName, 'score': 15},
        ],
        'points': List.generate(36, (_) => {'ownerId': 'guest'}),
        'edges': List.generate(60, (_) => {'ownerId': 'guest'}),
      },
    ));
  }

  @override
  void dispose() {
    unawaited(incoming.close());
    super.dispose();
  }
}

void main() {
  setUp(() {
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    final vibration = settings.vibrationEnabled;
    settings.soundEnabled = false;
    settings.vibrationEnabled = false;
    addTearDown(() {
      settings.soundEnabled = sound;
      settings.vibrationEnabled = vibration;
    });
  });

  Offset firstMove(WidgetTester tester, LineGameKind kind) {
    final board = tester.getRect(find
        .byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter != null,
        )
        .last);
    final logical = kind == LineGameKind.sheikhBeard
        ? const Offset(350, 65)
        : const Offset(130, 75);
    return board.topLeft + logical * (board.width / 700);
  }

  for (final kind in LineGameKind.values) {
    testWidgets('${kind.name} requires a completed tap to move',
        (tester) async {
      await tester.pumpWidget(MaterialApp(home: LineGameScreen(kind: kind)));
      final target = firstMove(tester, kind);
      final touch = await tester.startGesture(target);
      await tester.pump(const Duration(milliseconds: 150));
      await touch.cancel();
      await tester.pump();
      expect(find.textContaining('دورك', findRichText: true), findsOneWidget);

      await tester.tapAt(target);
      await tester.pump();
      expect(find.textContaining('دورك', findRichText: true), findsNothing);
      await tester.pump(const Duration(milliseconds: 530));
      expect(find.textContaining('دورك', findRichText: true), findsOneWidget);
    });

    testWidgets('${kind.name} cancels the robot turn on route removal',
        (tester) async {
      await tester.pumpWidget(MaterialApp(home: LineGameScreen(kind: kind)));
      await tester.tapAt(firstMove(tester, kind));
      await tester.pump();
      expect(find.textContaining('دورك', findRichText: true), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });

    testWidgets('${kind.name} names a QR winner on a native guest screen',
        (tester) async {
      final guest = _LineGuest(kind);
      addTearDown(guest.dispose);
      await tester.pumpWidget(
        MaterialApp(home: LineGameScreen(kind: kind, networkCore: guest)),
      );
      guest.finish(hostScore: 4, guestScore: 7, browserName: 'لاعب المتصفح');
      await tester.pump();
      expect(find.text('فاز لاعب المتصفح'), findsOneWidget);
      expect(find.textContaining('دورك', findRichText: true), findsNothing);
    });

    for (final (hostScore, result) in [(4, 'فاز الضيف'), (7, 'تعادل')]) {
      testWidgets('${kind.name} shows $result instead of another turn',
          (tester) async {
        final guest = _LineGuest(kind);
        addTearDown(guest.dispose);
        await tester.pumpWidget(
          MaterialApp(home: LineGameScreen(kind: kind, networkCore: guest)),
        );
        guest.finish(hostScore: hostScore, guestScore: 7);
        await tester.pump();
        expect(find.text(result), findsOneWidget);
        expect(find.textContaining('دورك', findRichText: true), findsNothing);
        expect(guest.moves, isEmpty);
      });
    }
  }
}
