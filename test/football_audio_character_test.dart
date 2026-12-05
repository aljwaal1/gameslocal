import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/audio_feedback.dart';

class _Pcm {
  _Pcm(List<int> bytes)
      : wave = ByteData.sublistView(Uint8List.fromList(bytes));

  final ByteData wave;
  int get rate => wave.getUint32(24, Endian.little);
  int get length => wave.getUint32(40, Endian.little) ~/ 2;
  double get duration => length / rate;
  double at(int index) => wave.getInt16(44 + index * 2, Endian.little) / 32768;

  double rms(double start, double end) {
    final first = (start * rate).round();
    final last = math.min(length, (end * rate).round());
    var sum = 0.0;
    for (var i = first; i < last; i++) {
      final s = at(i);
      sum += s * s;
    }
    return math.sqrt(sum / math.max(1, last - first));
  }

  double get peak {
    var peak = 0.0;
    for (var i = 0; i < length; i++) {
      peak = math.max(peak, at(i).abs());
    }
    return peak;
  }

  double tone(double hz, double start, double end) {
    final first = (start * rate).round();
    final last = math.min(length, (end * rate).round());
    var real = 0.0;
    var imaginary = 0.0;
    for (var i = first; i < last; i++) {
      // Window the interval so transient edges do not masquerade as modes.
      final weight =
          .5 - .5 * math.cos(2 * math.pi * (i - first) / (last - first));
      final sample = at(i) * weight;
      final phase = 2 * math.pi * hz * i / rate;
      real += sample * math.cos(phase);
      imaginary += sample * math.sin(phase);
    }
    return math.sqrt(real * real + imaginary * imaginary) /
        math.max(1, last - first);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final wavs = <_Pcm>[];
  final resume = <Object?>[];
  setUpAll(() {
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
        final args = call.arguments as Map;
        final id = args['playerId'];
        final events = MethodChannel('xyz.luan/audioplayers/events/$id');
        if (call.method == 'create') {
          messenger.setMockMethodCallHandler(events, (_) async => null);
        }
        if (call.method == 'setSourceBytes') {
          wavs.add(_Pcm((args['bytes'] as List).cast<int>()));
          await messenger.handlePlatformMessage(
            events.name,
            const StandardMethodCodec().encodeSuccessEnvelope(
              {'event': 'audio.onPrepared', 'value': true},
            ),
            (_) {},
          );
        }
        if (call.method == 'resume') resume.add(id);
        return null;
      },
    );
  });

  test('each outcome sends one acoustically different stadium cue', () async {
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    final vibration = settings.vibrationEnabled;
    settings.soundEnabled = true;
    settings.vibrationEnabled = false;
    addTearDown(() {
      settings.soundEnabled = sound;
      settings.vibrationEnabled = vibration;
    });

    for (final cue in [
      GameFeedback.kick,
      GameFeedback.save,
      GameFeedback.post,
      GameFeedback.goal,
      GameFeedback.error,
      GameFeedback.win,
      GameFeedback.lose,
    ]) {
      final before = wavs.length;
      await cue(GameAudioTheme.football, GameFeedbackCancellation());
      expect(wavs.length, before + 1);
      expect(resume.length, wavs.length);
    }

    final [kick, save, post, goal, miss, win, lose] = wavs;
    for (final cue in wavs) {
      expect(cue.rate, 44100);
      expect(cue.peak, inInclusiveRange(.45, .87), reason: 'headroom');
      expect(cue.at(0), 0);
      expect(cue.at(cue.length - 1).abs(), lessThan(.003));
    }
    expect(kick.duration, inInclusiveRange(.135, .18));
    expect(kick.rms(.008, .035), greaterThan(kick.rms(.065, .095) * 2.8));
    expect(kick.tone(336, .012, .050),
        greaterThan(kick.tone(820, .012, .050) * 4));
    expect(save.duration, inInclusiveRange(.20, .28));
    expect(save.rms(.055, .105), greaterThan(kick.rms(.055, .105) * 1.35));
    expect(post.duration, inInclusiveRange(.39, .50));
    expect(
        post.tone(1227, .07, .19), greaterThan(post.tone(2350, .07, .19) * 7));
    expect(
        post.tone(2024, .07, .19), greaterThan(post.tone(3150, .07, .19) * 7));
    expect(goal.duration, inInclusiveRange(.78, .90));
    expect(goal.rms(.004, .032), greaterThan(.07)); // Net catches at arrival.
    expect(goal.rms(.19, .39), greaterThan(goal.rms(.58, .77) * 1.45));
    expect(miss.rms(.06, .117), greaterThan(miss.rms(0, .027) * 1.5));
    expect(miss.tone(185, .04, .20), lessThan(miss.rms(.04, .20) * .16));
    expect(win.rms(.21, .45), greaterThan(lose.rms(.21, .45) * 1.3));
  });
}
