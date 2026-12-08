import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/audio_feedback.dart';
import 'package:gameslocal/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'mute invalidates a queued game cue, and only new foreground cues may play',
      (tester) async {
    final messages = <String>[];
    final haptics = <String>[];
    final resumeGate = Completer<void>();
    final sourceStarted = Completer<void>();
    final platform = tester.binding.defaultBinaryMessenger;
    final settings = AppSettingsController.instance;
    var blockSource = true;
    SharedPreferences.setMockInitialValues({'sound_enabled': false});
    await tester.runAsync(settings.load);
    platform.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global'),
      (_) async => null,
    );
    platform.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global/events'),
      (_) async => null,
    );
    platform.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      },
    );
    platform.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers'),
      (call) async {
        final id = (call.arguments as Map)['playerId'];
        final events = 'xyz.luan/audioplayers/events/$id';
        messages.add(call.method);
        if (call.method == 'create') {
          platform.setMockMethodCallHandler(
              MethodChannel(events), (_) async => null);
        }
        if (call.method == 'setSourceBytes') {
          if (blockSource) {
            sourceStarted.complete();
            await resumeGate.future;
          }
          unawaited(platform.handlePlatformMessage(
            events,
            const StandardMethodCodec().encodeSuccessEnvelope(
              {'event': 'audio.onPrepared', 'value': true},
            ),
            (_) {},
          ));
        }
        return null;
      },
    );

    await tester.pumpWidget(const GamesLocalApp());
    await tester.tap(find.byTooltip('الإعدادات'));
    await tester.pumpAndSettle();
    final sound = find.widgetWithText(SwitchListTile, 'الأصوات');
    await tester.ensureVisible(sound);
    await tester.pumpAndSettle();

    await tester.tap(sound);
    await tester.pumpAndSettle();
    expect(settings.soundEnabled, isTrue);
    haptics.clear();
    unawaited(GameFeedback.win(GameAudioTheme.chess));
    await tester.pump();
    expect(sourceStarted.isCompleted, isTrue,
        reason: 'hold backend preparation at the native audio boundary');
    await tester.tap(sound);
    expect(settings.soundEnabled, isFalse);
    blockSource = false;
    resumeGate.complete();
    await tester.pump();
    expect(messages, isNot(contains('resume')));
    expect(haptics, hasLength(1),
        reason: 'the original cue vibrated immediately');
    unawaited(GameFeedback.selection());
    await tester.pump();
    expect(haptics, hasLength(2),
        reason: 'mute must not disable new foreground haptics');

    await tester.pumpAndSettle();
    await tester.tap(sound);
    await tester.pumpAndSettle();
    expect(settings.soundEnabled, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    unawaited(GameFeedback.goal(GameAudioTheme.hockey));
    await tester.pump();
    expect(messages, isNot(contains('resume')));
    expect(haptics, hasLength(2),
        reason: 'game cues must stay quiet in background');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    unawaited(GameFeedback.goal(GameAudioTheme.hockey));
    await tester.pump();
    expect(messages, contains('resume'));
    expect(haptics, hasLength(3));
    final previouslyStopped = messages.where((call) => call == 'stop').length;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(messages.where((call) => call == 'stop').length,
        greaterThan(previouslyStopped));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
