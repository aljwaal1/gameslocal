import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/line_games/line_games.dart';

class _GuestCore extends LocalNetworkCore {
  _GuestCore(this.connection) : super(gameId: 'dots_boxes');
  final NetworkConnectionKind connection;
  final received = StreamController<NetworkMessage>.broadcast();
  final sent = <Map<String, dynamic>>[];

  @override
  String get localPlayerId => 'guest';

  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: LocalNetworkMode.client,
        status: LocalNetworkStatus.connected,
        connectionKind: connection,
        players: const [
          LocalPlayer(id: 'host', name: 'المضيف', isHost: true),
          LocalPlayer(id: 'guest', name: 'الضيف', isHost: false),
        ],
      );

  @override
  Stream<NetworkMessage> get messages => received.stream;

  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {
    sent.add(payload);
  }

  void hostState(int turnIndex) {
    received.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: gameId,
      senderId: 'host',
      payload: {
        'action': 'line_state',
        'turnIndex': turnIndex,
        'players': [
          {'id': 'host', 'score': 0},
          {'id': 'guest', 'score': 0},
          {'id': 'browser-a', 'name': 'آيفون أول', 'score': 0},
          {'id': 'browser-b', 'name': 'آيفون ثانٍ', 'score': 1},
        ],
        'edges': List.generate(
            60,
            (index) => {
                  'ownerId': index == 5 ? 'browser-b' : null,
                }),
        'boxes': List.generate(
            25,
            (index) => {
                  'ownerId': index == 1 ? 'browser-b' : null,
                }),
      },
    ));
  }

  @override
  void dispose() {
    unawaited(received.close());
    super.dispose();
  }
}

void main() {
  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320)
  ]) {
    testWidgets('dots board keeps targets accessible and aligned at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final semantics = tester.ensureSemantics();
      final settings = AppSettingsController.instance;
      final sound = settings.soundEnabled;
      final vibration = settings.vibrationEnabled;
      settings.soundEnabled = false;
      settings.vibrationEnabled = false;
      addTearDown(() {
        settings.soundEnabled = sound;
        settings.vibrationEnabled = vibration;
      });
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child:
              Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
        home: const LineGameScreen(kind: LineGameKind.dotsBoxes),
      ));
      final paint = find
          .byWidgetPredicate((w) => w is CustomPaint && w.painter != null)
          .last;
      final board = tester.getRect(paint);
      expect(board.width, greaterThan(size.width > size.height ? 235 : 260));
      const edgeLabel = 'خط أفقي، صف 1، عمود 1';
      SemanticsNode? findTarget(String label) {
        SemanticsNode? result;
        void inspect(SemanticsNode node) {
          if (node.label == label) result = node;
          node.visitChildren((child) {
            inspect(child);
            return result == null;
          });
        }

        final root = tester.binding.renderViews.single.owner!.semanticsOwner!
            .rootSemanticsNode!;
        inspect(root);
        return result;
      }

      expect(
          findTarget(edgeLabel)
              ?.getSemanticsData()
              .hasAction(SemanticsAction.tap),
          isTrue);
      final firstEdge =
          board.topLeft + const Offset(130, 75) * (board.width / 700);
      await tester.tapAt(firstEdge);
      await tester.pump();
      expect(find.textContaining('دورك'), findsNothing);
      await tester.pump(const Duration(milliseconds: 530));
      expect(find.textContaining('دورك'), findsOneWidget);
      expect(findTarget(edgeLabel), isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      semantics.dispose();
    });
  }

  for (final connection in NetworkConnectionKind.values) {
    testWidgets('native ${connection.name} guest does not take a browser turn',
        (tester) async {
      final core = _GuestCore(connection);
      addTearDown(core.dispose);
      await tester.pumpWidget(MaterialApp(
          home:
              LineGameScreen(kind: LineGameKind.dotsBoxes, networkCore: core)));
      core.hostState(3);
      await tester.pump();
      expect(find.text('الدور: آيفون ثانٍ'), findsOneWidget);
      expect(find.text('المربعات المكتملة: 1 من 25'), findsOneWidget);
      final paint = find
          .byWidgetPredicate((w) => w is CustomPaint && w.painter != null)
          .last;
      Offset target() {
        final board = tester.getRect(paint);
        return board.topLeft + const Offset(130, 75) * (board.width / 700);
      }

      await tester.tapAt(target());
      expect(core.sent, isEmpty);
      core.hostState(1);
      await tester.pumpAndSettle();
      expect(find.text('دورك · اختر خطًا'), findsOneWidget,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data)
              .join('|'));
      await tester.tapAt(target());
      await tester.pump();
      expect(core.sent, [
        {'action': 'line_move', 'index': 0}
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
