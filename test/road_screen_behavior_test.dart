import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/retro_road/retro_road_game.dart';
import 'package:gameslocal/games/retro_road/road_scene_painter.dart';

class RoadTestCore extends LocalNetworkCore {
  RoadTestCore(
      {this.mode = LocalNetworkMode.client,
      this.kind = NetworkConnectionKind.local})
      : super(gameId: 'retro_road');
  LocalNetworkMode mode;
  final NetworkConnectionKind kind;
  final incoming = StreamController<NetworkMessage>.broadcast();
  final sent = <Map<String, dynamic>>[];
  @override
  LocalNetworkState get state => LocalNetworkState(
      mode: mode,
      status: LocalNetworkStatus.connected,
      players: const [],
      connectionKind: kind);
  @override
  Stream<NetworkMessage> get messages => incoming.stream;
  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) =>
      sent.add(payload);
  void receive(
          {int weather = 0,
          double x = .5,
          double hostX = .72,
          double trafficY = .82,
          double secondTrafficY = .46,
          bool crashed = false,
          int passed = 12}) =>
      incoming.add(NetworkMessage(
          type: NetworkMessageType.move,
          gameId: gameId,
          senderId: 'host',
          payload: {
            'action': 'road_state',
            'playerX': hostX,
            'remoteX': x,
            'score': 1250,
            'distance': 300,
            'day': 2,
            'passed': passed,
            'weather': weather,
            'running': !crashed,
            'gameOver': crashed,
            'localCrashed': false,
            'remoteCrashed': crashed,
            'resultText': crashed ? 'فزت بالسباق' : '',
            'cars': [
              {'x': .28, 'y': trafficY, 'lane': 1, 'factor': .8},
              {'x': .64, 'y': secondTrafficY, 'lane': 3, 'factor': 1.0}
            ]
          }));
  void receiveSteering(String sender, double x) => incoming.add(NetworkMessage(
        type: NetworkMessageType.move,
        gameId: gameId,
        senderId: sender,
        payload: {'action': 'road_control', 'x': x},
      ));
  @override
  void dispose() {
    incoming.close();
    super.dispose();
  }
}

Finder roadField() => find.byKey(const ValueKey('road-scene'));

void main() {
  setUp(() {
    AppSettingsController.instance.soundEnabled = false;
    AppSettingsController.instance.vibrationEnabled = false;
  });
  for (final direction in TextDirection.values) {
    testWidgets(
        'road arrows stay physical and keyboard mirrors touch in $direction',
        (tester) async {
      final core = RoadTestCore();
      addTearDown(core.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: RetroRoadGameScreen(networkCore: core),
        ),
      ));
      core.receive();
      await tester.pump();
      final left = find.text('يسار');
      final right = find.text('يمين');
      expect(tester.getCenter(left).dx, lessThan(tester.getCenter(right).dx));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(core.sent.last['x'], lessThan(.5));
      await tester.tap(right);
      expect(core.sent.last['x'], closeTo(.5, .001));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(core.sent.last['x'], greaterThan(.5));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('malformed traffic frame leaves the last good race synchronized',
      (tester) async {
    final core = RoadTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
    core.receive(x: .4);
    await tester.pump();
    core.incoming.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: core.gameId,
      senderId: 'host',
      payload: {
        'action': 'road_state',
        'remoteX': .8,
        'cars': [
          {'x': 'oops'}
        ]
      },
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
        (tester.widget<CustomPaint>(roadField()).painter as RoadScenePainter)
            .playerX,
        .4);
    core.receive(x: .6);
    await tester.pump();
    expect(
        (tester.widget<CustomPaint>(roadField()).painter as RoadScenePainter)
            .playerX,
        .6);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320)
  ]) {
    testWidgets(
        'live field and HUD remain usable all weather at $size scale 1.3',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = RoadTestCore();
      addTearDown(core.dispose);
      await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(
                  size: size, textScaler: TextScaler.linear(1.3)),
              child: RetroRoadGameScreen(networkCore: core))));
      for (var weather = 0; weather < 6; weather++) {
        core.receive(weather: weather);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(roadField(), findsOneWidget);
        expect(tester.getSize(roadField()).height, greaterThan(140));
        expect(tester.takeException(), isNull);
        expect(find.textContaining('1250'), findsOneWidget);
        final area = tester.getRect(roadField());
        await tester
            .tapAt(area.topLeft + Offset(area.width * .3, area.height * .82));
        await tester.pump();
        expect(core.sent.last['action'], 'road_control');
        expect(core.sent.last['x'], closeTo(.3, .001));
      }
      final state = tester.state(find.byType(RetroRoadGameScreen));
      tester.view.physicalSize = const Size(640, 320);
      await tester.pump();
      expect(identical(tester.state(find.byType(RetroRoadGameScreen)), state),
          isTrue);
      expect(find.textContaining('1250'), findsOneWidget);
      final painter =
          tester.widget<CustomPaint>(roadField()).painter as RoadScenePainter;
      expect(painter.playerX, closeTo(.5, .001));
      expect(painter.aimX, closeTo(.3, .001));
      final rotatedArea = tester.getRect(roadField());
      await tester.tapAt(rotatedArea.topLeft +
          Offset(rotatedArea.width * .7, rotatedArea.height * .82));
      await tester.pump();
      expect(core.sent.last['x'], closeTo(.7, .001));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
  testWidgets('real collision thresholds and pass/day scoring remain unchanged',
      (tester) async {
    final core = RoadTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
    core.receive();
    await tester.pump();
    final dynamic state = tester.state(find.byType(RetroRoadGameScreen));
    expect(state.hasCrashAt(.28), isTrue);
    expect(state.hasCrashAt(.28 + .049), isTrue);
    expect(state.hasCrashAt(.28 + .051), isFalse);
    core.receive(trafficY: .82 + .065);
    await tester.pump();
    expect(state.hasCrashAt(.28), isTrue);
    core.receive(trafficY: .82 + .067);
    await tester.pump();
    expect(state.hasCrashAt(.28), isFalse);
    core.receive(trafficY: 1.15, passed: 39);
    await tester.pump();
    core.mode = LocalNetworkMode.host;
    state.simulationClock.start();
    state.tick();
    await tester.pump();
    expect(state.score, 2100);
    expect(state.day, 3);
    expect(state.passed, 0);
    expect(state.cars, isEmpty);
    expect(state.running, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets('solo touch steers the physical car progressively',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RetroRoadGameScreen()));
    await tester.tap(find.text('ابدأ'));
    await tester.pump();
    final dynamic road = tester.state(find.byType(RetroRoadGameScreen));
    final area = tester.getRect(roadField());
    await tester
        .tapAt(area.topLeft + Offset(area.width * .76, area.height * .82));
    // The target has changed, but neither painter nor collision may jump to it.
    expect(road.playerX, closeTo(.5, .001));
    await tester.pump(const Duration(milliseconds: 31));
    final double first = road.playerX;
    expect(first, greaterThan(.5));
    expect(first, lessThan(.7));
    final painter =
        tester.widget<CustomPaint>(roadField()).painter! as RoadScenePainter;
    expect(painter.playerX, first);
    for (var i = 0; i < 10; i++) {
      road.tick();
      await tester.pump(const Duration(milliseconds: 31));
    }
    expect(road.playerX, greaterThan(first));
    expect(road.playerX, lessThanOrEqualTo(.76));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('LAN host and guest cannot jump out of traffic contact',
      (tester) async {
    final core = RoadTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
    core.receive(x: .28, hostX: .28);
    await tester.pump();
    core.mode = LocalNetworkMode.host;
    final dynamic race = tester.state(find.byType(RetroRoadGameScreen));

    final area = tester.getRect(roadField());
    await tester
        .tapAt(area.topLeft + Offset(area.width * .84, area.height * .82));
    core.receiveSteering('browser-guest', .84);
    await tester.pump();

    expect(race.playerX, closeTo(.28, .001));
    expect(race.remoteX, closeTo(.28, .001));
    race.tick();
    await tester.pump();

    expect(race.localCrashed, isTrue);
    expect(race.remoteCrashed, isTrue);
    expect(race.playerX, closeTo(race.remoteX, .000001));
    expect(core.sent.last['gameOver'], isTrue);
    expect(core.sent.last['resultText'], contains('تعادل'));
    await tester.pumpWidget(const SizedBox());
  });

  for (final hostFirst in [true, false]) {
    testWidgets(
      'LAN race adjudicates the first impact inside the tick (host first: $hostFirst)',
      (tester) async {
        final core = RoadTestCore();
        addTearDown(core.dispose);
        await tester.pumpWidget(
          MaterialApp(home: RetroRoadGameScreen(networkCore: core)),
        );
        core.receive(
          x: .28,
          hostX: .64,
          trafficY: hostFirst ? .82 : .75,
          secondTrafficY: hostFirst ? .75 : .82,
        );
        await tester.pump();
        core.mode = LocalNetworkMode.host;
        final dynamic race = tester.state(find.byType(RetroRoadGameScreen));
        race.tick();
        await tester.pump();
        expect(race.localCrashed, hostFirst);
        expect(race.remoteCrashed, !hostFirst);
        expect(core.sent.last['running'], isFalse);
        expect(
          core.sent.last['resultText'],
          hostFirst ? 'فاز اللاعب الآخر' : 'فزت بالسباق',
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('live host collision stops race at the unchanged contact plane',
      (tester) async {
    final core = RoadTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
    core.receive(x: .28);
    await tester.pump();
    core.mode = LocalNetworkMode.host;
    final dynamic state = tester.state(find.byType(RetroRoadGameScreen));
    state.simulationClock.start();
    state.tick();
    await tester.pump();
    expect(state.localCrashed, isTrue);
    expect(state.remoteCrashed, isFalse);
    expect(state.running, isFalse);
    expect(state.gameOver, isTrue);
    expect(find.text('انتهى السباق'), findsOneWidget);
    expect(find.text('فاز اللاعب الآخر'), findsOneWidget);
    // Initial collision is on the first (odd) tick. The last state must
    // still reach the guest even though the simulation timer has stopped.
    expect(core.sent.last['action'], 'road_state');
    expect(core.sent.last['gameOver'], isTrue);
    expect(core.sent.last['running'], isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets('host gets one victory cue when only the other car crashes',
      (tester) async {
    final events = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        events.add(call.arguments as String);
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final core = RoadTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
    core.receive(hostX: .28);
    await tester.pump();
    expect(events, isEmpty);
    AppSettingsController.instance.vibrationEnabled = true;
    core.mode = LocalNetworkMode.host;
    final dynamic road = tester.state(find.byType(RetroRoadGameScreen));
    road.tick();
    await tester.pump();
    expect(road.remoteCrashed, isTrue);
    expect(find.text('🏁 فوز!'), findsOneWidget);
    road.tick();
    await tester.pump();
    expect(events, ['HapticFeedbackType.mediumImpact']);
    await tester.pumpWidget(const SizedBox());
  });

  for (final sender in ['browser-guest', 'native-peer']) {
    testWidgets('host accepts $sender steering only during a running race',
        (tester) async {
      final core = RoadTestCore(mode: LocalNetworkMode.host);
      addTearDown(core.dispose);
      await tester.pumpWidget(
          MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
      final dynamic road = tester.state(find.byType(RetroRoadGameScreen));

      expect(road.running, isFalse);
      core.receiveSteering(sender, .78);
      await tester.pump();
      expect(road.remoteX, .5);
      await tester.tap(find.text('ابدأ'));
      await tester.pump();
      expect(road.running, isTrue);
      core.receiveSteering(sender, .71);
      await tester.pump();
      expect(road.remoteX, .5);
      road.tick();
      await tester.pump();
      expect(road.remoteX, greaterThan(.5));
      expect(road.remoteX, lessThan(.71));

      // Use the real collision and final broadcast, rather than forcing
      // the running flag, then simulate a delayed network steering event.
      core.mode = LocalNetworkMode.client;
      core.receive(x: .28);
      await tester.pump();
      core.mode = LocalNetworkMode.host;
      road.tick();
      await tester.pump();
      expect(road.gameOver, isTrue);
      expect(road.running, isFalse);
      final stoppedX = road.remoteX;
      final finalScore = road.score;
      core.receiveSteering(sender, .88);
      await tester.pump();
      expect(road.remoteX, stoppedX);
      expect(road.score, finalScore);

      await tester.tap(find.text('إعادة اللعب'));
      await tester.pump();
      expect(road.running, isTrue);
      core.receiveSteering(sender, .62);
      await tester.pump();
      expect(road.remoteX, .5);
      road.tick();
      await tester.pump();
      expect(road.remoteX, inExclusiveRange(.5, .62));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('host broadcasts original complete start state', (tester) async {
    final core = RoadTestCore(mode: LocalNetworkMode.host);
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
    await tester.tap(find.text('ابدأ'));
    await tester.pump();
    expect(core.sent.first, {
      'action': 'road_start',
      'playerX': .5,
      'remoteX': .5,
      'score': 0,
      'distance': 0,
      'day': 1,
      'passed': 0,
      'weather': 0,
      'running': true,
      'gameOver': false,
      'localCrashed': false,
      'remoteCrashed': false,
      'resultText': '',
      'cars': []
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
  testWidgets('client start request and crash mapping retain wire semantics',
      (tester) async {
    final core = RoadTestCore(kind: NetworkConnectionKind.internet);
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: RetroRoadGameScreen(networkCore: core)));
    await tester.tap(find.text('ابدأ'));
    await tester.pump();
    expect(core.sent.single, {'action': 'road_start_request'});
    core.receive(crashed: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('انتهى السباق'), findsOneWidget);
    expect(find.text('فاز اللاعب الآخر'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
