import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/air_hockey/air_hockey_game.dart';
import 'package:gameslocal/games/air_hockey/hockey_bot_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Core extends LocalNetworkCore {
  _Core(this.mode, {this.kind = NetworkConnectionKind.local})
      : super(gameId: 'air_hockey');
  final LocalNetworkMode mode;
  final NetworkConnectionKind kind;
  final incoming = StreamController<NetworkMessage>.broadcast();
  final sent = <Map<String, dynamic>>[];
  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: mode,
        status: LocalNetworkStatus.connected,
        players: const [],
        connectionKind: kind,
      );
  @override
  Stream<NetworkMessage> get messages => incoming.stream;
  @override
  String get localPlayerId => 'local';
  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {
    sent.add(payload);
  }

  void receive(Map<String, dynamic> payload, {String sender = 'peer'}) =>
      incoming.add(
        NetworkMessage(
          type: NetworkMessageType.move,
          gameId: 'air_hockey',
          senderId: sender,
          payload: payload,
        ),
      );
  @override
  void dispose() {
    incoming.close();
    super.dispose();
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'sound_enabled': false,
      'vibration_enabled': false,
    });
    await AppSettingsController.instance.load();
  });
  Future<dynamic> mount(
    WidgetTester tester, {
    _Core? core,
    Size size = const Size(320, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(1.3)),
          child: AirHockeyGameScreen(networkCore: core),
        ),
      ),
    );
    await tester.pump();
    return tester.state(find.byType(AirHockeyGameScreen));
  }

  testWidgets('touching the active mode does not discard a goal',
      (tester) async {
    final dynamic state = await mount(tester);
    state.puck = const Offset(.5, -.1);
    state.velocity = Offset.zero;
    state.lastMicros = 1;
    await tester.pump(const Duration(milliseconds: 20));
    expect(state.bottomScore, 1);

    await tester.tap(find.text('ضد الروبوت'));
    await tester.pump();
    expect(state.bottomScore, 1);
    expect(state.botMode, isTrue);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('single-device friend goal names the correct player',
      (tester) async {
    final dynamic state = await mount(tester, size: const Size(640, 320));
    await tester.tap(find.text('مع صديق'));
    await tester.pump();
    state.puck = const Offset(.5, 1.1);
    state.velocity = Offset.zero;
    state.lastMicros = 1;
    await tester.pump(const Duration(milliseconds: 20));
    expect(state.topScore, 1);
    expect(find.text('هدف للاعب ٢!'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'friend mode resets bot state and both paddles remain controllable',
    (tester) async {
      final dynamic state = await mount(tester);
      state.botState = HockeyBotState.initial(const Offset(180, 115))
          .copyWith(velocity: const Offset(40, 50), timeUntilDecision: .1);
      await tester.tap(find.text('مع صديق'));
      await tester.pump();
      expect(state.botMode, isFalse);
      expect(state.botState.velocity, Offset.zero);
      expect(state.botState.timeUntilDecision, 0);
      final field = find.byWidgetPredicate((widget) =>
          widget is CustomPaint &&
          widget.painter.runtimeType.toString() == '_HockeyPainter');
      final bounds = tester.getRect(field);
      final old = state.top as Offset;
      final gesture = await tester.startGesture(
        Offset(
          bounds.left + bounds.width * .3,
          bounds.top + bounds.height * .2,
        ),
      );
      await gesture.moveBy(const Offset(20, 0));
      await gesture.up();
      expect(state.top, isNot(old));
      final oldBottom = state.bottom as Offset;
      final lowerGesture = await tester.startGesture(Offset(
          bounds.left + bounds.width * .7, bounds.top + bounds.height * .8));
      await lowerGesture.up();
      expect(state.bottom, isNot(oldBottom));
      await tester.tap(find.text('ضد الروبوت'));
      // Inspect the reset before advancing the next live simulation frame.
      expect(state.botMode, isTrue);
      expect(state.botState.velocity, Offset.zero);
      expect(state.botState.timeUntilDecision, 0);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('fifth goal still ends the match and resets bot lifetime', (
    tester,
  ) async {
    final dynamic state = await mount(tester);
    state.bottomScore = 4;
    state.puck = const Offset(.5, -.1);
    state.velocity = Offset.zero;
    state.lastMicros = 1;
    state.botState = HockeyBotState.initial(const Offset(180, 115))
        .copyWith(velocity: const Offset(40, 50), timeUntilDecision: .1);
    await tester.pump(const Duration(milliseconds: 20));
    expect(state.bottomScore, 5);
    expect(state.playing, isFalse);
    expect(state.botState.velocity, Offset.zero);
    expect(state.botState.timeUntilDecision, 0);
    expect(find.text('مباراة جديدة'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('مباراة جديدة'));
    await tester.pump();
    expect(state.bottomScore, 0);
    expect(state.topScore, 0);
    expect(state.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'LAN host publishes the fifth goal with unchanged state payload keys',
      (tester) async {
    final core = _Core(LocalNetworkMode.host);
    final dynamic state = await mount(tester, core: core);
    core.receive({'action': 'hockey_control', 'x': .2, 'y': .8});
    await tester.pump();
    expect(state.top.dx, closeTo(.2, 1e-8));
    expect(state.top.dy, closeTo(.2, 1e-8));
    state.bottomScore = 4;
    state.puck = const Offset(.5, -.1);
    state.velocity = Offset.zero;
    state.lastMicros = 1;
    await tester.pump(const Duration(milliseconds: 20));
    expect(state.bottomScore, 5);
    final goals = core.sent.where((payload) =>
        payload['bottomScore'] == 5 && payload['playing'] == false);
    expect(goals, isNotEmpty);
    expect(goals.last.keys.toSet(), {
      'action',
      'puckX',
      'puckY',
      'bottomX',
      'bottomY',
      'topX',
      'topY',
      'bottomScore',
      'topScore',
      'playing'
    });
    expect(goals.last['action'], 'hockey_state');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
    core.dispose();
  });
  for (final sender in ['browser-guest', 'native-peer']) {
    testWidgets('host ignores $sender steering after the fifth goal',
        (tester) async {
      final core = _Core(LocalNetworkMode.host);
      addTearDown(core.dispose);
      final dynamic state = await mount(tester, core: core);
      core.receive({'action': 'hockey_control', 'x': .28, 'y': .8},
          sender: sender);
      await tester.pump();
      expect(state.top.dx, closeTo(.28, 1e-8));
      expect(state.top.dy, closeTo(.20, 1e-8));

      state.bottomScore = 4;
      state.puck = const Offset(.5, -.1);
      state.velocity = Offset.zero;
      state.lastMicros = 1;
      await tester.pump(const Duration(milliseconds: 20));
      expect(state.playing, isFalse);
      expect(state.bottomScore, 5);
      final stoppedPaddle = state.top;
      final stoppedPuck = state.puck;
      final stoppedVelocity = state.topVelocity;
      core.receive({'action': 'hockey_control', 'x': .82, 'y': .6},
          sender: sender);
      await tester.pump();
      expect(state.top, stoppedPaddle);
      expect(state.topVelocity, stoppedVelocity);
      expect(state.puck, stoppedPuck);
      expect(state.bottomScore, 5);

      await tester.tap(find.text('مباراة جديدة'));
      await tester.pump();
      expect(state.playing, isTrue);
      core.receive({'action': 'hockey_control', 'x': .81, 'y': .69},
          sender: sender);
      await tester.pump();
      expect(state.top.dx, closeTo(.81, 1e-8));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final kind in NetworkConnectionKind.values) {
    testWidgets(
      '$kind client preserves mirrored score and authoritative state',
      (tester) async {
        final core = _Core(LocalNetworkMode.client, kind: kind);
        final dynamic state = await mount(tester, core: core);
        expect(state.botMode, isFalse);
        core.receive({
          'action': 'hockey_state',
          'puckX': .4,
          'puckY': .2,
          'bottomX': .5,
          'bottomY': .84,
          'topX': .3,
          'topY': .16,
          'bottomScore': 5,
          'topScore': 2,
          'playing': false,
        });
        await tester.pump();
        expect(state.bottomScore, 2);
        expect(state.topScore, 5);
        expect(state.playing, isFalse);
        expect(core.sent, isEmpty);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpWidget(const SizedBox());
        core.dispose();
      },
    );
  }
  testWidgets(
      'host trajectory and packet cadence are independent of frame rate',
      (tester) async {
    Future<(Offset, Offset, int)> play(int frameMs) async {
      final core = _Core(LocalNetworkMode.host);
      final dynamic state = await mount(tester, core: core);
      // Advance to a known ticker timestamp before injecting the same shot.
      await tester.pump(const Duration(milliseconds: 10));
      core.sent.clear();
      state.puck = const Offset(.8, .42);
      state.velocity = const Offset(.85, .22);
      for (var ms = 0; ms < 1000; ms += frameMs) {
        await tester.pump(Duration(milliseconds: frameMs));
      }
      final result = (
        state.puck as Offset,
        state.velocity as Offset,
        core.sent.where((m) => m['action'] == 'hockey_state').length,
      );
      await tester.pumpWidget(const SizedBox());
      core.dispose();
      return result;
    }

    final fps50 = await play(20);
    final fps100 = await play(10);
    expect((fps50.$1 - fps100.$1).distance, lessThan(1e-8));
    expect((fps50.$2 - fps100.$2).distance, lessThan(1e-8));
    expect(fps50.$3, 30);
    expect(fps100.$3, 30);
  });

  testWidgets('a resumed host caps catch-up and sends no snapshot burst',
      (tester) async {
    final core = _Core(LocalNetworkMode.host);
    final dynamic state = await mount(tester, core: core);
    await tester.pump(const Duration(milliseconds: 10));
    core.sent.clear();
    final field = state.fieldSize as Size;
    state.puck = const Offset(.5, .42);
    state.velocity = Offset(900 / field.width, 0);
    await tester.pump(const Duration(seconds: 2));
    final travelled = ((state.puck as Offset).dx - .5) * field.width;
    expect(travelled, inInclusiveRange(44, 45));
    expect(core.sent.where((m) => m['action'] == 'hockey_state'), hasLength(1));
    expect(state.bottomScore, 0);
    expect(state.topScore, 0);
    await tester.pumpWidget(const SizedBox());
    core.dispose();
  });

  testWidgets('end rail uses the same pixel clearance as the side rail',
      (tester) async {
    final core = _Core(LocalNetworkMode.host);
    final dynamic state =
        await mount(tester, core: core, size: const Size(412, 920));
    await tester.pump(const Duration(milliseconds: 10));
    final field = state.fieldSize as Size;
    final verticalRadius = field.width * .042 / field.height;
    // The puck is still outside the rail, but the old normalized-height
    // radius would reflect it immediately in a tall field.
    state.puck = Offset(.18, verticalRadius + .006);
    state.velocity = const Offset(0, -.12);
    await tester.pump(const Duration(milliseconds: 20));
    expect((state.velocity as Offset).dy, lessThan(0));
    await tester.pump(const Duration(milliseconds: 50));
    expect((state.velocity as Offset).dy, greaterThan(0));
    expect(state.topScore, 0);
    expect(state.bottomScore, 0);
    await tester.pumpWidget(const SizedBox());
    core.dispose();
  });
}
