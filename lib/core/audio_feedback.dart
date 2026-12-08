import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app_settings.dart';
import 'game_feedback_cancellation.dart';

export 'game_feedback_cancellation.dart' show GameFeedbackCancellation;

enum GameSound {
  uiTap,
  tap,
  move,
  capture,
  win,
  lose,
  error,
  kick,
  goal,
  save,
  post,
}

/// A separate acoustic identity for every production game.
enum GameAudioTheme {
  system,
  football,
  xo,
  checkers,
  domino,
  chess,
  cards,
  word,
  beard,
  dots,
  hockey,
  plane,
  road,
}

/// Connects arena feedback to the real app lifecycle and its sound preference.
/// Intentionally outside the navigator: background network events can still
/// arrive but must not vibrate or resume a queued game cue.
class GameFeedbackBoundary extends StatefulWidget {
  const GameFeedbackBoundary({super.key, required this.child});

  final Widget child;

  @override
  State<GameFeedbackBoundary> createState() => _GameFeedbackBoundaryState();
}

class _GameFeedbackBoundaryState extends State<GameFeedbackBoundary>
    with WidgetsBindingObserver {
  final _settings = AppSettingsController.instance;
  late bool _soundEnabled;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final lifecycle = binding.lifecycleState;
    GameFeedback._setForeground(
      lifecycle == null || lifecycle == AppLifecycleState.resumed,
    );
    _soundEnabled = _settings.soundEnabled;
    _settings.addListener(_settingsChanged);
  }

  void _settingsChanged() {
    if (_soundEnabled && !_settings.soundEnabled) GameFeedback._stopCues();
    _soundEnabled = _settings.soundEnabled;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    GameFeedback._setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    _settings.removeListener(_settingsChanged);
    WidgetsBinding.instance.removeObserver(this);
    GameFeedback._setForeground(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

enum HockeyImpactSurface { rail, mallet, post }

class GameFeedback {
  static final AppSettingsController _settings = AppSettingsController.instance;
  static GameFeedbackAudioChannel _createCueChannel() {
    final player = AudioPlayer();
    return GameFeedbackAudioChannel(
      stop: player.stop,
      setVolume: player.setVolume,
      setSourceBytes: player.setSourceBytes,
      resume: player.resume,
    );
  }

  static final List<GameFeedbackAudioChannel> _channels =
      List.generate(8, (_) => _createCueChannel(), growable: false);
  // A shot or explosion must not steal the alarm's player.
  static final GameFeedbackAudioChannel _fuelAlarmChannel = _createCueChannel();
  static final Map<String, Uint8List> _cache = <String, Uint8List>{};
  static final Map<String, DateTime> _lastPlayed = <String, DateTime>{};
  static final Set<GameFeedbackAudioChannel> _usedChannels = {};
  static int _playerIndex = 0;
  static bool _foreground = true;

  static void _setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    if (!value) {
      _stopCues();
      _lastPlayed.clear();
    }
  }

  static void _stopCues() {
    // close() immediately drops ownership, even if a platform command has not
    // finished yet; the stop itself is queued before the next owner can play.
    for (final channel in _usedChannels) {
      unawaited(channel.close().catchError((Object _) {}));
    }
    _usedChannels.clear();
  }

  /// Haptic-only selection for aiming gestures, respecting device preferences.
  static Future<void> selection() => _foreground && _settings.vibrationEnabled
      ? HapticFeedback.selectionClick()
      : Future<void>.value();

  static Future<void> uiTap() => _emit(
        GameSound.uiTap,
        vibration: false,
        volume: .28,
        minInterval: const Duration(milliseconds: 45),
      );

  static Future<void> tap([
    GameAudioTheme theme = GameAudioTheme.system,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.tap,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.selectionClick,
        volume: theme == GameAudioTheme.domino ? .56 : .46,
        minInterval: const Duration(milliseconds: 35),
      );

  static Future<void> move([GameAudioTheme theme = GameAudioTheme.system]) =>
      _emit(
        GameSound.move,
        theme: theme,
        haptic: HapticFeedback.lightImpact,
        volume: theme == GameAudioTheme.domino ? .66 : .56,
        minInterval: const Duration(milliseconds: 45),
      );

  static Future<void> capture([
    GameAudioTheme theme = GameAudioTheme.system,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.capture,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.mediumImpact,
        volume: .64,
      );

  /// Use the actual closing normal speed, not a constant volume or the
  /// outward speed after the energy cap. The three materials keep their cues.
  static Future<void> hockeyImpact(
    HockeyImpactSurface surface,
    double impactSpeed,
    GameFeedbackCancellation lifetime,
  ) {
    if (!impactSpeed.isFinite || impactSpeed <= 0) return Future<void>.value();
    final strength = math.sqrt((impactSpeed / 520).clamp(0.0, 1.0));
    final (sound, quiet, loud, haptic) = switch (surface) {
      HockeyImpactSurface.rail => (
          GameSound.move,
          .09,
          .66,
          HapticFeedback.lightImpact
        ),
      HockeyImpactSurface.mallet => (
          GameSound.capture,
          .13,
          .80,
          HapticFeedback.mediumImpact
        ),
      HockeyImpactSurface.post => (
          GameSound.post,
          .12,
          .74,
          HapticFeedback.heavyImpact
        ),
    };
    return _emit(
      sound,
      theme: GameAudioTheme.hockey,
      cancellation: lifetime,
      haptic: haptic,
      volume: quiet + (loud - quiet) * strength,
      // Deliberately retain per-material cadence with an owned lifetime.
      minInterval: const Duration(milliseconds: 45),
      throttleOwnedSound: true,
    );
  }

  /// Short plane cues follow simulation events, with an owned round lifetime.
  static Future<void> planeShot(GameFeedbackCancellation lifetime) => _emit(
        GameSound.move,
        theme: GameAudioTheme.plane,
        cancellation: lifetime,
        vibration: false,
        volume: .42,
      );

  static Future<void> planeExplosion(GameFeedbackCancellation lifetime) =>
      _emit(
        GameSound.capture,
        theme: GameAudioTheme.plane,
        cancellation: lifetime,
        haptic: HapticFeedback.mediumImpact,
        volume: .70,
      );

  static Future<void> planeLowFuelAlarm(GameFeedbackCancellation lifetime) =>
      _emit(
        GameSound.error,
        theme: GameAudioTheme.plane,
        cancellation: lifetime,
        vibration: false,
        volume: 1.0,
        priorityChannel: _fuelAlarmChannel,
      );

  static Future<void> planeRefuel(GameFeedbackCancellation lifetime) => _emit(
        GameSound.tap,
        theme: GameAudioTheme.plane,
        cancellation: lifetime,
        haptic: HapticFeedback.selectionClick,
        volume: .64,
      );

  static Future<void> win([
    GameAudioTheme theme = GameAudioTheme.system,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.win,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.mediumImpact,
        volume: theme == GameAudioTheme.domino ? .82 : .76,
      );

  static Future<void> lose([
    GameAudioTheme theme = GameAudioTheme.system,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.lose,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.heavyImpact,
        volume: theme == GameAudioTheme.domino ? .76 : .70,
      );

  static Future<void> error([
    GameAudioTheme theme = GameAudioTheme.system,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.error,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.heavyImpact,
        volume: .58,
      );

  static Future<void> kick([
    GameAudioTheme theme = GameAudioTheme.football,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.kick,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.lightImpact,
        volume: .70,
      );

  static Future<void> goal([
    GameAudioTheme theme = GameAudioTheme.football,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.goal,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.heavyImpact,
        volume: .84,
      );

  static Future<void> save([
    GameAudioTheme theme = GameAudioTheme.football,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.save,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.mediumImpact,
        volume: .70,
      );

  static Future<void> post([
    GameAudioTheme theme = GameAudioTheme.football,
    GameFeedbackCancellation? cancellation,
  ]) =>
      _emit(
        GameSound.post,
        theme: theme,
        cancellation: cancellation,
        haptic: HapticFeedback.heavyImpact,
        volume: .78,
      );

  static Future<void> _emit(
    GameSound sound, {
    GameAudioTheme theme = GameAudioTheme.system,
    GameFeedbackCancellation? cancellation,
    Future<void> Function()? haptic,
    bool vibration = true,
    double volume = .35,
    Duration minInterval = const Duration(milliseconds: 70),
    bool throttleOwnedSound = false,
    GameFeedbackAudioChannel? priorityChannel,
  }) async {
    if (!_foreground || (cancellation?.isCancelled ?? false)) return;
    final now = DateTime.now();
    final cacheKey = '${theme.name}:${sound.name}';
    final previous = _lastPlayed[cacheKey];
    if ((cancellation == null || throttleOwnedSound) &&
        previous != null &&
        now.difference(previous) < minInterval) {
      return;
    }
    _lastPlayed[cacheKey] = now;

    // Event-timed vibration starts immediately, independently of device audio
    // preparation. It must never be delayed by stop/source/resume futures.
    final vibrationFuture =
        vibration && _settings.vibrationEnabled && haptic != null
            ? haptic()
            : Future<void>.value();
    if (_settings.soundEnabled) {
      try {
        final channel =
            priorityChannel ?? _channels[_playerIndex++ % _channels.length];
        _usedChannels.add(channel);
        await channel.play(
          bytes: _cache.putIfAbsent(cacheKey, () => _buildWav(sound, theme)),
          volume: volume,
          cancellation: cancellation,
        );
      } catch (_) {
        // Keep gameplay responsive when a device audio backend rejects a cue.
      }
    }
    await vibrationFuture;
  }

  static Uint8List _buildWav(GameSound sound, GameAudioTheme theme) {
    if (sound == GameSound.error && theme == GameAudioTheme.plane) {
      return _fuelSirenWav();
    }
    if (theme == GameAudioTheme.football) {
      final foley = _footballWav(sound);
      if (foley != null) return foley;
    }
    const sampleRate = 44100;
    final baseDuration = switch (sound) {
      GameSound.uiTap => .060,
      GameSound.tap => .085,
      GameSound.move => .120,
      GameSound.capture => .190,
      GameSound.win => .520,
      GameSound.lose => .460,
      GameSound.error => .240,
      GameSound.kick => .170,
      GameSound.goal => .620,
      GameSound.save => .310,
      GameSound.post => .220,
    };
    final durationScale = switch (theme) {
      GameAudioTheme.system => 1.0,
      GameAudioTheme.football => 1.12,
      GameAudioTheme.xo => .82,
      GameAudioTheme.checkers => 1.08,
      GameAudioTheme.domino => sound == GameSound.move ? 1.75 : 1.12,
      GameAudioTheme.chess => 1.18,
      GameAudioTheme.cards => .88,
      GameAudioTheme.word => .78,
      GameAudioTheme.beard => 1.10,
      GameAudioTheme.dots => .90,
      GameAudioTheme.hockey => .72,
      GameAudioTheme.plane => 1.02,
      GameAudioTheme.road => 1.06,
    };
    final signatureFrequency = switch (theme) {
      GameAudioTheme.system => 760.0,
      GameAudioTheme.football => 118.0,
      GameAudioTheme.xo => 1320.0,
      GameAudioTheme.checkers => 410.0,
      GameAudioTheme.domino => 178.0,
      GameAudioTheme.chess => 246.94,
      GameAudioTheme.cards => 980.0,
      GameAudioTheme.word => 1560.0,
      GameAudioTheme.beard => 330.0,
      GameAudioTheme.dots => 720.0,
      GameAudioTheme.hockey => 1850.0,
      GameAudioTheme.plane => 420.0,
      GameAudioTheme.road => 160.0,
    };
    final duration = theme == GameAudioTheme.plane
        ? switch (sound) {
            GameSound.tap => .38,
            GameSound.capture => .34,
            _ => baseDuration * durationScale,
          }
        : baseDuration * durationScale;
    final sampleCount = (sampleRate * duration).round();
    final pcm = Int16List(sampleCount);
    final random = math.Random(sound.index * 7919 + theme.index * 104729 + 17);

    double note(double t, double frequency, double length) {
      if (t < 0 || t > length) return 0;
      final envelope = math.pow(1 - t / length, 1.8).toDouble();
      return math.sin(2 * math.pi * frequency * t) * envelope;
    }

    double transient(double t, double at, double length, double strength) {
      final dt = t - at;
      if (dt < 0 || dt > length) return 0;
      final env = math.pow(1 - dt / length, 3.2).toDouble();
      final noise = random.nextDouble() * 2 - 1;
      final ivory = math.sin(2 * math.pi * 1180 * dt) * .52 +
          math.sin(2 * math.pi * 2360 * dt) * .22;
      final wood = math.sin(2 * math.pi * 172 * dt) * .44;
      return (noise * .52 + ivory + wood) * env * strength;
    }

    for (var i = 0; i < sampleCount; i++) {
      final t = i / sampleRate;
      final progress = i / sampleCount;
      final envelope = math.pow(1 - progress, 1.6).toDouble();
      double value;

      if (theme == GameAudioTheme.domino) {
        switch (sound) {
          case GameSound.move:
            value = transient(t, 0, .055, .92) +
                transient(t, .042, .065, .56) +
                note(t, 138, duration) * .14;
            break;
          case GameSound.tap:
            value = transient(t, 0, .040, .62) + note(t, 520, duration) * .10;
            break;
          case GameSound.win:
            final segment = duration / 4;
            final frequencies = <double>[523.25, 659.25, 783.99, 1046.50];
            final index = math.min(3, (t / segment).floor());
            value =
                note(t - index * segment, frequencies[index], segment) * .72 +
                    transient(t, 0, .055, .35) +
                    transient(t, duration * .70, .050, .28);
            break;
          case GameSound.lose:
            final segment = duration / 3;
            final frequencies = <double>[349.23, 277.18, 196.00];
            final index = math.min(2, (t / segment).floor());
            value =
                note(t - index * segment, frequencies[index], segment) * .66 +
                    transient(t, 0, .060, .30);
            break;
          case GameSound.error:
            value = transient(t, 0, .055, .44) + note(t, 118, duration) * .48;
            break;
          case GameSound.capture:
            value = transient(t, 0, .055, .82) + transient(t, .050, .050, .42);
            break;
          default:
            value = transient(t, 0, .045, .35);
            break;
        }
      } else if (theme == GameAudioTheme.hockey) {
        switch (sound) {
          // The hollow mallet strike should not sound like the thinner rail.
          case GameSound.capture:
            value = transient(t, 0, .027, 1.06) +
                note(t, 570, .078) * .62 +
                note(t, 1120, .052) * .43;
            break;
          case GameSound.move:
            value = transient(t, 0, .025, .62) +
                note(t, 1490, .062) * .33 +
                note(t, 2010, .043) * .22;
            break;
          case GameSound.post:
            value = transient(t, 0, .050, .96) + note(t, 2480, duration) * .62;
            break;
          case GameSound.goal:
          case GameSound.win:
            final rise = 620 + progress * 820;
            value = math.sin(2 * math.pi * rise * t) * envelope * .72 +
                note(t, 1240, duration) * .28;
            break;
          case GameSound.lose:
            value = note(t, 310, duration) * .58 + note(t, 180, duration) * .42;
            break;
          default:
            value = transient(t, 0, .035, .38) + note(t, 1200, duration) * .18;
            break;
        }
      } else if (theme == GameAudioTheme.plane) {
        switch (sound) {
          case GameSound.move:
            final noise = random.nextDouble() * 2 - 1;
            value = (noise * .58 +
                    math.sin(2 * math.pi * (420 + progress * 250) * t) * .42) *
                envelope *
                .72;
            break;
          case GameSound.tap:
            final segment = duration / 3;
            final index = math.min(2, (t / segment).floor());
            value = note(
                  t - index * segment,
                  [660.0, 880.0, 1320.0][index],
                  segment,
                ) *
                .78;
            break;
          case GameSound.capture:
            final noise = random.nextDouble() * 2 - 1;
            value = transient(t, 0, .045, .65) +
                (noise * .48 + note(t, 105, duration) * .7) * envelope;
            break;
          case GameSound.win:
            value = note(t, 880, duration) * .52 +
                note(t, 1320, duration) * .38 +
                transient(t, 0, .035, .28);
            break;
          case GameSound.lose:
            final noise = random.nextDouble() * 2 - 1;
            value = (noise * .72 + note(t, 94, duration) * .55) * envelope;
            break;
          default:
            value = note(t, 520, duration) * .35;
            break;
        }
      } else if (theme == GameAudioTheme.road) {
        switch (sound) {
          case GameSound.capture:
            value = transient(t, 0, .035, .48) + note(t, 520, duration) * .34;
            break;
          case GameSound.tap:
            value = note(t, 740, duration) * .36 + note(t, 980, duration) * .22;
            break;
          case GameSound.win:
            final segment = duration / 3;
            final frequencies = <double>[392, 523.25, 659.25];
            final index = math.min(2, (t / segment).floor());
            value =
                note(t - index * segment, frequencies[index], segment) * .74;
            break;
          case GameSound.lose:
            final noise = random.nextDouble() * 2 - 1;
            value = (noise * .64 +
                    note(t, 82, duration) * .72 +
                    note(t, 128, duration) * .25) *
                envelope;
            break;
          default:
            value = note(t, 180, duration) * .28 + transient(t, 0, .030, .24);
            break;
        }
      } else {
        switch (sound) {
          case GameSound.uiTap:
            value = note(t, 1450, duration) * .40;
            break;
          case GameSound.tap:
            value =
                (note(t, 1050, duration) + note(t, 1480, duration) * .42) * .52;
            break;
          case GameSound.move:
            value =
                (note(t, 620, duration) + note(t, 880, duration) * .48) * .62;
            break;
          case GameSound.capture:
            final frequency = 460 + progress * 1150;
            value = math.sin(2 * math.pi * frequency * t) * envelope * .72;
            break;
          case GameSound.win:
            final segment = duration / 3;
            final frequencies = <double>[523.25, 659.25, 783.99];
            final index = math.min(2, (t / segment).floor());
            value =
                note(t - index * segment, frequencies[index], segment) * .86;
            break;
          case GameSound.lose:
            final segment = duration / 3;
            final frequencies = <double>[392.00, 311.13, 220.00];
            final index = math.min(2, (t / segment).floor());
            value =
                note(t - index * segment, frequencies[index], segment) * .82;
            break;
          case GameSound.error:
            value =
                (note(t, 185, duration) + note(t, 128, duration) * .52) * .72;
            break;
          case GameSound.kick:
            final noise = random.nextDouble() * 2 - 1;
            value = (noise * .72 + math.sin(2 * math.pi * 115 * t) * .28) *
                envelope *
                .82;
            break;
          case GameSound.goal:
            final shimmer = math.sin(2 * math.pi * (620 + progress * 330) * t);
            final upper = math.sin(2 * math.pi * 930 * t) * .38;
            value = (shimmer + upper) * envelope * .70;
            break;
          case GameSound.save:
            final noise = random.nextDouble() * 2 - 1;
            value = (noise * .50 + math.sin(2 * math.pi * 255 * t) * .50) *
                envelope *
                .75;
            break;
          case GameSound.post:
            value =
                (note(t, 2350, duration) + note(t, 3150, duration) * .55) * .62;
            break;
        }
      }

      final phase = 2 * math.pi * signatureFrequency * t;
      final signature = switch (theme) {
        GameAudioTheme.system => math.sin(phase),
        GameAudioTheme.football => math.sin(phase) + math.sin(phase * .5) * .55,
        GameAudioTheme.xo => math.sin(phase) + math.sin(phase * 2) * .30,
        GameAudioTheme.checkers =>
          math.sin(phase) * .72 + math.sin(phase * 1.5) * .38,
        GameAudioTheme.domino =>
          math.sin(phase) * .48 + math.sin(phase * .31) * .58,
        GameAudioTheme.chess => math.sin(phase) + math.sin(phase * 2.01) * .18,
        GameAudioTheme.cards => math.sin(phase + progress * math.pi * 7),
        GameAudioTheme.word =>
          math.sin(phase) * .65 + math.sin(phase * 1.25) * .35,
        GameAudioTheme.beard => math.sin(phase) + math.sin(phase * .75) * .42,
        GameAudioTheme.dots =>
          math.sin(phase) * .70 + math.sin(phase * 2.5) * .24,
        GameAudioTheme.hockey =>
          math.sin(phase) * .55 + math.sin(phase * 2.15) * .28,
        GameAudioTheme.plane =>
          math.sin(phase) * .62 + math.sin(phase * .5) * .34,
        GameAudioTheme.road =>
          math.sin(phase) * .58 + math.sin(phase * .33) * .46,
      };
      value = value * .88 + signature * envelope * .12;

      // A tiny attack prevents the hard digital click that can happen when a
      // generated cue starts away from zero. Soft limiting also keeps layered
      // tones clear instead of clipping harshly.
      final attack = (t / .004).clamp(0.0, 1.0);
      final release = ((duration - t) / .010).clamp(0.0, 1.0);
      final driven = value * 1.18;
      final shaped = (driven / (1 + driven.abs())) * 1.72 * attack * release;
      pcm[i] = (shaped.clamp(-1.0, 1.0) * 32767).round();
    }

    // Normalize every generated cue to a consistent peak. Previously some
    // themes were much quieter than others, especially XO/cards/word.
    var peak = 1;
    for (final sample in pcm) {
      final magnitude = sample.abs();
      if (magnitude > peak) peak = magnitude;
    }
    final gain = math.min(3.2, (32767 * .90) / peak);
    if ((gain - 1).abs() > .001) {
      for (var i = 0; i < pcm.length; i++) {
        pcm[i] = (pcm[i] * gain).round().clamp(-32767, 32767).toInt();
      }
    }

    return _encodeWav(pcm, sampleRate);
  }

  // Original Foley synthesis: no recorded clips or third-party assets. Modal
  // resonators model the shell and the frame; filtered noise supplies the
  // contact texture, moving air, and the distant stand response.
  static Uint8List? _footballWav(GameSound sound) {
    final duration = switch (sound) {
      GameSound.kick => .156,
      GameSound.save => .24,
      GameSound.post => .46,
      GameSound.goal => .84,
      GameSound.error => .34,
      GameSound.win => .76,
      GameSound.lose => .52,
      _ => null,
    };
    if (duration == null) return null;
    const rate = 44100;
    const tau = 2 * math.pi;
    final random = math.Random(94947 + sound.index * 4591);
    final pcm = Int16List((rate * duration).round());
    double onePole(double hz) => 1 - math.exp(-tau * hz / rate);
    final lowCoefficient = onePole(310);
    final midCoefficient = onePole(980);
    final highCoefficient = onePole(3850);
    final crowdLowCoefficient = onePole(420);
    final crowdHighCoefficient = onePole(1880);
    var low = 0.0, mid = 0.0, high = 0.0;
    var crowdLow = 0.0, crowdHigh = 0.0;

    double ring(double t, double hz, double decay, [double phase = 0]) =>
        math.sin(tau * hz * t + phase) * math.exp(-t / decay);
    double decay(double t, double attack, double tail) {
      if (t <= 0) return 0;
      return (1 - math.exp(-t / attack)) * math.exp(-t / tail);
    }

    double bump(double t, double center, double width) {
      final x = (t - center) / width;
      return math.exp(-x * x);
    }

    for (var i = 0; i < pcm.length; i++) {
      final t = i / rate;
      final white = random.nextDouble() * 2 - 1;
      low += lowCoefficient * (white - low);
      mid += midCoefficient * (white - mid);
      high += highCoefficient * (white - high);
      final grit = high - mid;
      final soft = mid - low;
      var crowd = 0.0;
      if (sound == GameSound.goal ||
          sound == GameSound.win ||
          sound == GameSound.lose) {
        final background = random.nextDouble() * 2 - 1;
        crowdLow += crowdLowCoefficient * (background - crowdLow);
        crowdHigh += crowdHighCoefficient * (background - crowdHigh);
        // Uneven independent swells, not a pitched victory jingle.
        final modulation = 1 +
            .13 * math.sin(tau * 6.7 * t) +
            .09 * math.cos(tau * 13.9 * t + .8);
        crowd = ((crowdHigh - crowdLow) * 1.65 + crowdLow * .59) * modulation;
      }
      final value = switch (sound) {
        // The ball compresses on contact. Its upper resonant mode translates
        // on a phone speaker where the very lowest mode is hard to hear.
        GameSound.kick => .67 * ring(t, 138, .023) +
            .40 * ring(t, 336, .034, .9) +
            .12 * ring(t, 559, .018, 2.4) +
            (grit * 1.38 + soft * .82) * decay(t, .0005, .007),
        GameSound.save => .40 * ring(t, 179, .037) +
            .24 * ring(t, 465, .028, 1.1) +
            (soft * 1.21 + grit * .50) * decay(t, .0013, .021) +
            (soft * 1.24 + grit * .23) * bump(t, .075, .029),
        // The frame rings on non-harmonic structural modes with unequal
        // damping; the transient still sounds like the ball hit a tube.
        GameSound.post => .54 * ring(t, 1227, .116, .1) +
            .23 * ring(t, 2024, .078, 1.3) +
            .15 * ring(t, 2917, .034, 2.0) +
            .16 * ring(t, 485, .078) +
            grit * 1.32 * decay(t, .0012, .009),
        GameSound.goal => .35 * ring(t, 214, .021) +
            (grit * 1.09 + soft * 1.31) * decay(t, .0007, .044) +
            (soft * .44 + grit * .27) * bump(t, .067, .038) +
            crowd *
                (decay(t - .037, .145, .335) * .78 + bump(t, .297, .131) * .26),
        // A wide ball whooshes past, then brushes the turf, not an error beep.
        GameSound.error => (soft * .86 + grit * .65) * bump(t, .085, .057) +
            (soft * .61 + low * .30) * decay(t - .115, .009, .050),
        GameSound.win => crowd * decay(t, .097, .365) * 1.45 +
            grit * bump(t, .225, .090) * .44,
        GameSound.lose =>
          crowd * decay(t, .092, .170) * 1.15 + low * bump(t, .147, .091) * .36,
        _ => 0.0,
      };
      final fade = math.min(t / .0014, (duration - t) / .025).clamp(0, 1);
      // Softly round only transient peaks, rather than maximising every cue.
      final rounded = value / (1 + value.abs() * .30);
      final gain = switch (sound) {
        GameSound.kick => .87,
        GameSound.post => 1.0,
        GameSound.goal => 1.15,
        GameSound.save => 1.16,
        GameSound.error => 1.54,
        GameSound.win => 1.52,
        GameSound.lose => 1.49,
        _ => 1.0,
      };
      final driven = rounded * gain;
      final magnitude = driven.abs();
      final bounded = magnitude <= .70
          ? magnitude
          : .70 + .15 * (1 - math.exp(-(magnitude - .70) / .15));
      pcm[i] = (bounded * driven.sign * fade * 32767).round();
    }
    return _encodeWav(pcm, rate);
  }

  static Uint8List _fuelSirenWav() {
    const rate = 44100;
    const halfWail = .32;
    const wail = halfWail * 2;
    const duration = wail * 2;
    const low = 850.0, high = 1900.0;
    const sweep = (high - low) / halfWail;
    final pcm = Int16List((rate * duration).round());
    for (var i = 0; i < pcm.length; i++) {
      final time = i / rate;
      final t = time % wail;
      final down = t - halfWail;
      // Integrating frequency keeps phase continuous even at the turns.
      // Each wail has exactly 880 cycles, so the two wails join cleanly.
      final cycles = t <= halfWail
          ? low * t + .5 * sweep * t * t
          : (low + high) * halfWail / 2 +
              high * down -
              .5 * sweep * down * down;
      final tone = math.sin(2 * math.pi * cycles);
      final envelope =
          math.min(time / .022, (duration - time) / .062).clamp(0, 1);
      // A soft-rounded crest gives clear sustained energy on small speakers
      // without clipping samples or changing the phone's media volume.
      final rounded = tone * (1.4 - .4 * tone * tone);
      pcm[i] = (rounded * envelope * .94 * 32767).round();
    }
    return _encodeWav(pcm, rate);
  }

  static Uint8List _engineWav({bool road = false}) {
    const rate = 22050;
    final pcm = Int16List(rate);
    // Whole-cycle harmonics make the one-second motor/wind loop seamless.
    for (var i = 0; i < rate; i++) {
      final t = i / rate;
      if (road) {
        // Put the mechanical growl above sub-bass, where small phone
        // speakers can reproduce it. All components still loop seamlessly.
        final phase = 2 * math.pi * t;
        final wobble = .22 * math.sin(phase * 11);
        final exhaust = math.sin(phase * 116 + wobble) * .32 +
            math.sin(phase * 232 + wobble) * .30 +
            math.sin(phase * 348 + wobble) * .20 +
            math.sin(phase * 580 + wobble) * .10 +
            math.sin(phase * 810) * math.cos(phase * 49) * .05;
        final pulse = .83 + .17 * math.cos(phase * 29);
        pcm[i] = (exhaust * pulse * 26500).round();
        continue;
      }
      final pulse = .78 + .22 * math.cos(2 * math.pi * 18 * t);
      final motor = math.sin(2 * math.pi * 90 * t) * .42 +
          math.sin(2 * math.pi * 180 * t) * .23 +
          math.sin(2 * math.pi * 360 * t) * .10;
      final wind = math.sin(
            2 * math.pi * 733 * t + .8 * math.sin(2 * math.pi * 13 * t),
          ) *
          .07;
      pcm[i] = ((motor * pulse + wind) * 24000).round();
    }
    return _encodeWav(pcm, rate);
  }

  static Uint8List _encodeWav(Int16List pcm, int sampleRate) {
    final dataLength = pcm.lengthInBytes;
    final bytes = ByteData(44 + dataLength);
    void ascii(int offset, String text) {
      for (var i = 0; i < text.length; i++) {
        bytes.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    bytes.setUint32(4, 36 + dataLength, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little);
    bytes.setUint16(22, 1, Endian.little);
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    bytes.setUint32(40, dataLength, Endian.little);
    for (var i = 0; i < pcm.length; i++) {
      bytes.setInt16(44 + i * 2, pcm[i], Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}

/// A screen-owned engine loop separate from short cues, so firing never cuts
/// the motor off. Sound preferences cancel pending startup and playing audio.
class GameFlightEngine {
  GameFlightEngine({this.road = false}) {
    _settings.addListener(_sync);
  }
  final _settings = AppSettingsController.instance;
  AudioPlayer? _player;
  GameFeedbackAudioChannel? _channel;
  GameFeedbackCancellation? _lifetime;
  GameFeedbackCancellation? _playingLifetime;
  Future<void>? _controlsInFlight;
  double _requestedRate = 1, _commandedRate = 1;
  double _commandedVolume = 0;
  bool _ducked = false;

  double get _requestedVolume => road ? .60 : (_ducked ? .055 : .19);

  bool _flying = false, _disposed = false;
  final bool road;
  static final Uint8List _roadBytes = GameFeedback._engineWav(road: true);
  static final Uint8List _bytes = GameFeedback._engineWav();

  /// Updates the already playing loop without restarting on pitch or gain changes.
  void setFlying(bool value, {double playbackRate = 1.0, bool ducked = false}) {
    if (_disposed) return;
    _requestedRate = playbackRate.isFinite
        ? (playbackRate.clamp(.7, 1.4) * 50).round() / 50
        : 1;
    _flying = value;
    _ducked = ducked;
    _sync();
  }

  void _sync() {
    final enabled = !_disposed && _flying && _settings.soundEnabled;
    if (!enabled) {
      _lifetime?.cancel();
      _lifetime = null;
      return;
    }
    if (_lifetime != null) {
      _updateControls();
      return;
    }
    final player = _player ??= AudioPlayer();
    _channel ??= GameFeedbackAudioChannel(
      stop: () async {
        // Serialize an already issued control update before resetting this player
        // for its next loop, or tearing down the native player.
        await _controlsInFlight;
        await player.stop();
      },
      setVolume: (volume) async {
        await player.setVolume(volume);
        _commandedVolume = volume;
      },
      setSourceBytes: player.setSourceBytes,
      resume: () async {
        final owner = _lifetime;
        await player.resume();
        if (owner == null ||
            owner.isCancelled ||
            !identical(owner, _lifetime)) {
          return;
        }
        // Android MediaPlayer applies playback parameters only once prepared
        // and playing. Later rate changes reuse this same loop.
        _playingLifetime = owner;
        _updateControls();
      },
    );
    final token = _lifetime = GameFeedbackCancellation();
    unawaited(
      _channel!
          .play(
            bytes: road ? _roadBytes : _bytes,
            volume: _requestedVolume,
            cancellation: token,
            prepare: () => player.setReleaseMode(ReleaseMode.loop),
          )
          .catchError((Object _) {}),
    );
  }

  void _updateControls() {
    final owner = _playingLifetime;
    final player = _player;
    if (owner == null ||
        player == null ||
        !identical(owner, _lifetime) ||
        owner.isCancelled ||
        _controlsInFlight != null) {
      return;
    }
    // Ducking is applied first when both controls change in the same frame.
    final Future<void> command;
    if (_commandedVolume != _requestedVolume) {
      _commandedVolume = _requestedVolume;
      command = player.setVolume(_commandedVolume);
    } else if (_commandedRate != _requestedRate) {
      _commandedRate = _requestedRate;
      command = player.setPlaybackRate(_commandedRate);
    } else {
      return;
    }
    _controlsInFlight = command.catchError((Object _) {});
    unawaited(_controlsInFlight!.whenComplete(() {
      _controlsInFlight = null;
      // Coalesce updates while awaiting the native command into the latest
      // request, and never issue a queued update for a canceled loop.
      _updateControls();
    }));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _settings.removeListener(_sync);
    _lifetime?.cancel();
    final channel = _channel, player = _player;
    if (channel != null && player != null) {
      unawaited(
        channel.close().whenComplete(player.dispose).catchError((Object _) {}),
      );
    }
  }
}
