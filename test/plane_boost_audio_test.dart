import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';

import 'plane_screen_behavior_test.dart' show painter, scene, unmount;

void main() {
  testWidgets('boost changes the live engine pitch without restarting its loop',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    for (final name in [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers.global/events',
    ]) {
      messenger.setMockMethodCallHandler(
          MethodChannel(name), (_) async => null);
    }
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers'),
      (call) async {
        calls.add(call);
        final id = (call.arguments as Map)['playerId'];
        final events = MethodChannel('xyz.luan/audioplayers/events/$id');
        if (call.method == 'create') {
          messenger.setMockMethodCallHandler(events, (_) async => null);
        }
        if (call.method == 'setSourceBytes') {
          await messenger.handlePlatformMessage(
            events.name,
            const StandardMethodCodec().encodeSuccessEnvelope(
              {'event': 'audio.onPrepared', 'value': true},
            ),
            (_) {},
          );
        }
        return null;
      },
    );
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    settings.soundEnabled = true;
    addTearDown(() => settings.soundEnabled = sound);
    await tester.pumpWidget(const MaterialApp(home: FuelPlaneGameScreen()));
    await tester.tap(find.text('ابدأ'));
    await tester.pump();
    final dynamic state = tester.state(find.byType(FuelPlaneGameScreen));
    state.timer.cancel();
    final engine = (calls.singleWhere((c) => c.method == 'resume').arguments
        as Map)['playerId'];
    final rect = tester.getRect(scene);
    List<double> rates() => calls
        .where((c) =>
            c.method == 'setPlaybackRate' &&
            (c.arguments as Map)['playerId'] == engine)
        .map((c) => (c.arguments as Map)['playbackRate'] as double)
        .toList();

    Future<TestGesture> startBoost() async {
      final gesture = await tester.startGesture(
        rect.topLeft + Offset(rect.width * .5, rect.height * .8),
      );
      await gesture.moveBy(const Offset(0, -20));
      await gesture.moveBy(const Offset(0, -32));
      await tester.pump();
      expect(find.text('تسريع'), findsOneWidget);
      expect(painter(tester).boosting, isTrue);
      return gesture;
    }

    final released = await startBoost();
    expect(rates(), [1.18]);
    await released.up();
    await tester.pump();
    expect(find.text('تسريع'), findsNothing);
    expect(painter(tester).boosting, isFalse);
    expect(rates(), [1.18, 1]);
    expect(calls.where((c) => c.method == 'resume'), hasLength(1));

    final interrupted = await startBoost();
    final callsBeforePause = calls.length;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.text('تسريع'), findsNothing);
    expect(painter(tester).boosting, isFalse);
    expect(
      calls.skip(callsBeforePause).any((call) =>
          call.method == 'stop' &&
          (call.arguments as Map)['playerId'] == engine),
      isTrue,
    );
    await interrupted.cancel();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    state.timer.cancel();
    expect(rates(), [1.18, 1, 1.18, 1]);
    expect(calls.where((c) => c.method == 'resume'), hasLength(2));
    await unmount(tester);
  });
}
