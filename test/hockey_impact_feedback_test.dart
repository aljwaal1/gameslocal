import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/air_hockey/air_hockey_game.dart';

void main() {
  testWidgets('wall correction while puck is separating is silent',
      (tester) async {
    final settings = AppSettingsController.instance;
    final previousSound = settings.soundEnabled;
    final previousVibration = settings.vibrationEnabled;
    settings.soundEnabled = true;
    settings.vibrationEnabled = true;
    final haptics = <Object?>[];
    final audio = <String>[];
    final volumes = <double>[];
    final pendingVolumes = <String, double>{};
    final waves = <Uint8List>[];
    final playingChannels = <String>[];
    final eventChannels = <MethodChannel>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const audioGlobal = MethodChannel('xyz.luan/audioplayers.global');
    const audioGlobalEvents =
        MethodChannel('xyz.luan/audioplayers.global/events');
    const audioPlayer = MethodChannel('xyz.luan/audioplayers');
    messenger.setMockMethodCallHandler(audioGlobal, (_) async => null);
    messenger.setMockMethodCallHandler(audioGlobalEvents, (_) async => null);
    messenger.setMockMethodCallHandler(audioPlayer, (call) async {
      final id = (call.arguments as Map)['playerId'] as String;
      final eventName = 'xyz.luan/audioplayers/events/$id';
      if (call.method == 'create') {
        final channel = MethodChannel(eventName);
        eventChannels.add(channel);
        messenger.setMockMethodCallHandler(channel, (_) async => null);
      }
      audio.add(call.method);
      if (call.method == 'setVolume') {
        pendingVolumes[id] = (call.arguments as Map)['volume'] as double;
      }
      if (call.method == 'resume') {
        playingChannels.add(eventName);
        volumes.add(pendingVolumes[id]!);
      }
      if (call.method == 'setSourceBytes') {
        final bytes = (call.arguments as Map)['bytes'] as Uint8List;
        waves.add(bytes);
        messenger.handlePlatformMessage(
          eventName,
          const StandardMethodCodec().encodeSuccessEnvelope(
            {'event': 'audio.onPrepared', 'value': true},
          ),
          (_) {},
        );
      }
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(audioGlobal, null);
      messenger.setMockMethodCallHandler(audioGlobalEvents, null);
      messenger.setMockMethodCallHandler(audioPlayer, null);
      for (final channel in eventChannels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
      settings.soundEnabled = previousSound;
      settings.vibrationEnabled = previousVibration;
    });

    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: AirHockeyGameScreen()));
    final dynamic state = tester.state(find.byType(AirHockeyGameScreen));
    state.botMode = false;
    // Paddle/post separation can leave the puck across the sideline while
    // already travelling inward. Correct its position without another impact.
    state.puck = const Offset(.037, .50);
    state.velocity = const Offset(.10, 0);
    state.lastMicros = 1;
    await tester.pump(const Duration(milliseconds: 16));
    expect((state.puck as Offset).dx, greaterThanOrEqualTo(.042));
    expect((state.velocity as Offset).dx, greaterThan(0));
    expect(haptics, isEmpty);
    expect(audio, isNot(contains('resume')));

    // A real approach into the same wall in the next frame bounces and cues
    // exactly once; lingering wall contact after it adds no second cue.
    state.puck = const Offset(.043, .50);
    state.velocity = const Offset(-.40, 0);
    await tester.pump(const Duration(milliseconds: 16));
    expect((state.velocity as Offset).dx, greaterThan(0));
    expect(haptics, ['HapticFeedbackType.lightImpact']);
    await tester.pump(const Duration(milliseconds: 16));
    expect(haptics, hasLength(1));
    expect(audio.where((method) => method == 'resume'), hasLength(1));
    // The centered incoming disc strikes the stationary lower mallet once.
    state.bottom = const Offset(.5, .76);
    final height = (state.fieldSize as Size).height;
    final radius = (state.fieldSize as Size).width * .108;
    state.puck = Offset(.5, .76 - (radius + .6) / height);
    state.velocity = const Offset(0, .32);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect((state.velocity as Offset).dy, lessThan(0));
    expect(waves, hasLength(2));
    expect(waves.first, isNot(orderedEquals(waves.last)));
    expect(audio.where((method) => method == 'resume'), hasLength(2));

    final hardWallVolume = volumes.first;
    // At the same wall a slower approach still bounces, but should sound
    // substantially quieter. Strong tangential movement itself is not a hit.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 85)));
    state.puck = const Offset(.042, .50);
    state.velocity = const Offset(-.10, .45);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect((state.velocity as Offset).dx, greaterThan(0));
    expect(volumes, hasLength(3));
    expect(volumes.last, lessThan(hardWallVolume * .75));
    expect(haptics, hasLength(3));

    for (final eventName in playingChannels) {
      messenger.handlePlatformMessage(
        eventName,
        const StandardMethodCodec().encodeSuccessEnvelope(
          {'event': 'audio.onComplete'},
        ),
        (_) {},
      );
    }
    await tester.pumpWidget(const SizedBox());
  });
}
