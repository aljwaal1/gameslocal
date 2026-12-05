import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/audio_feedback.dart';

void main() {
  testWidgets('engine pitch follows latest rate without restarting its loop',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    Completer<void>? rateGate;
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global'),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global/events'),
      (_) async => null,
    );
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
        if (call.method == 'setPlaybackRate') await rateGate?.future;
        return null;
      },
    );
    final settings = AppSettingsController.instance;
    final wasEnabled = settings.soundEnabled;
    settings.soundEnabled = true;
    addTearDown(() => settings.soundEnabled = wasEnabled);
    final engine = GameFlightEngine(road: true);
    List<double> rates() => calls
        .where((c) => c.method == 'setPlaybackRate')
        .map((c) => (c.arguments as Map)['playbackRate'] as double)
        .toList();

    engine.setFlying(true, playbackRate: .8);
    await tester.pump();
    expect(rates(), [.8]);
    final names = calls.map((c) => c.method).toList();
    expect(names.indexOf('resume'), lessThan(names.indexOf('setPlaybackRate')));

    rateGate = Completer<void>();
    engine.setFlying(true, playbackRate: 1.1);
    await tester.pump();
    engine.setFlying(true, playbackRate: 1.2);
    engine.setFlying(true, playbackRate: 99);
    await tester.pump();
    expect(rates(), [.8, 1.1]);
    rateGate.complete();
    await tester.pump();
    expect(rates(), [.8, 1.1, 1.4]);
    engine.setFlying(true, playbackRate: 99);
    await tester.pump();
    expect(calls.where((c) => c.method == 'resume'), hasLength(1));

    rateGate = Completer<void>();
    engine.setFlying(true, playbackRate: 1.2);
    await tester.pump();
    engine.setFlying(true, playbackRate: 1.3);
    engine.dispose();
    engine.setFlying(true, playbackRate: .9);
    rateGate.complete();
    await tester.pump();
    expect(rates(), [.8, 1.1, 1.4, 1.2]);
    expect(calls.map((c) => c.method), containsAllInOrder(['stop', 'release']));
  });
}
