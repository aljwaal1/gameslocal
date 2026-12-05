import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';

import 'plane_screen_behavior_test.dart' show PlaneTestCore, painter;

void main() {
  testWidgets(
      'emergency siren starts at exactly 8%, repeats, and stops on refill',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    final sirenPlayers = <Object?>{};
    final sirenPcm = <Uint8List>[];
    for (final name in [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers.global/events',
    ]) {
      messenger.setMockMethodCallHandler(
          MethodChannel(name), (_) async => null);
    }
    const audio = MethodChannel('xyz.luan/audioplayers');
    messenger.setMockMethodCallHandler(audio, (call) async {
      calls.add(call);
      final id = (call.arguments as Map)['playerId'];
      if (call.method == 'setVolume' &&
          (call.arguments as Map)['volume'] == .92) {
        sirenPlayers.add(id);
      }
      final events = MethodChannel('xyz.luan/audioplayers/events/$id');
      if (call.method == 'create') {
        messenger.setMockMethodCallHandler(events, (_) async => null);
      }
      if (call.method == 'setSourceBytes') {
        if (sirenPlayers.remove(id)) {
          sirenPcm.add(Uint8List.fromList(
              ((call.arguments as Map)['bytes'] as List).cast<int>()));
        }
        await messenger.handlePlatformMessage(
          events.name,
          const StandardMethodCodec().encodeSuccessEnvelope(
            {'event': 'audio.onPrepared', 'value': true},
          ),
          (_) {},
        );
      }
      return null;
    });
    final settings = AppSettingsController.instance;
    final original = settings.soundEnabled;
    settings.soundEnabled = true;
    addTearDown(() => settings.soundEnabled = original);
    final core = PlaneTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: FuelPlaneGameScreen(networkCore: core)));
    int beeps() => calls
        .where((c) =>
            c.method == 'setVolume' &&
            (const [.54, .92]).contains((c.arguments as Map)['volume']))
        .length;

    Future<void> fuel(double value, {bool running = true}) async {
      core.snapshot({'remoteFuel': value, 'running': running});
      await tester.pump();
      await tester.pump();
    }

    Color? fuelColor() => tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .color;
    await fuel(51);
    expect(fuelColor(), const Color(0xff55e59a));
    await fuel(50);
    expect(fuelColor(), const Color(0xffffd260));
    await fuel(26);
    expect(fuelColor(), const Color(0xffffd260));
    expect(beeps(), 0);
    await fuel(25);
    expect(find.text('وقود منخفض'), findsOneWidget);
    expect(fuelColor(), const Color(0xffff6573));
    expect(beeps(), 0);
    await fuel(8.01);
    expect(find.text('9%'), findsOneWidget);
    expect(beeps(), 0);
    await fuel(8);
    expect(find.text('8%'), findsOneWidget);
    expect(beeps(), 1);

    // Check the WAV that reached the actual audio layer, not just its volume.
    final wave = ByteData.sublistView(sirenPcm.single);
    expect(wave.getUint32(24, Endian.little), 44100);
    final samples = wave.getUint32(40, Endian.little) ~/ 2;
    expect(samples, inInclusiveRange(37000, 46000));
    int frequencyAt(int from, int last) {
      var crossings = 0;
      for (var i = from + 1; i < last; i++) {
        if (wave.getInt16(44 + (i - 1) * 2, Endian.little) < 0 &&
            wave.getInt16(44 + i * 2, Endian.little) >= 0) crossings++;
      }
      return (crossings * 44100 / (last - from)).round();
    }

    expect(
        frequencyAt(12500, 16500), greaterThan(frequencyAt(2600, 6600) + 230));
    expect(frequencyAt(12500, 16500),
        greaterThan(frequencyAt(30000, 34000) + 230));
    var peak = 0;
    for (var i = 0; i < samples; i++) {
      final level = wave.getInt16(44 + i * 2, Endian.little).abs();
      if (level > peak) peak = level;
    }
    expect(peak, inInclusiveRange(19000, 32000));
    await tester.pump(const Duration(milliseconds: 2999));
    expect(beeps(), 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(beeps(), 2);

    await fuel(8.01);
    expect(find.text('وقود منخفض'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(beeps(), 2);

    await fuel(7);
    expect(beeps(), 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    try {
      await tester.pump(const Duration(seconds: 4));
      expect(beeps(), 3);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pump();
    expect(beeps(), 4);

    settings.setSoundEnabled(false);
    await tester.pump(const Duration(seconds: 4));
    expect(beeps(), 4);
    settings.setSoundEnabled(true);
    await tester.pump();
    expect(beeps(), 5);
    await fuel(0, running: false);
    await tester.pump(const Duration(seconds: 4));
    expect(beeps(), 5);

    await fuel(7);
    expect(beeps(), 6);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(beeps(), 6);
  });

  testWidgets('empty fuel explodes once, spends one life and permits retry',
      (tester) async {
    final settings = AppSettingsController.instance;
    final original = settings.soundEnabled;
    settings.soundEnabled = false;
    addTearDown(() => settings.soundEnabled = original);
    await tester.pumpWidget(const MaterialApp(home: FuelPlaneGameScreen()));
    await tester.tap(find.text('ابدأ'));
    await tester.pump();
    expect(find.text('الأرواح: 3'), findsOneWidget);
    final dynamic flight = tester.state(find.byType(FuelPlaneGameScreen));
    flight.timer.cancel();
    flight.fuel = .001;
    flight.tick();
    await tester.pump();
    expect(flight.alive, isFalse);
    expect(flight.running, isFalse);
    expect(painter(tester).motion!.bursts.where((burst) => burst.crash),
        hasLength(1));
    expect(find.text('نفد الوقود • انفجرت الطائرة'), findsOneWidget);
    flight.tick();
    await tester.pump();
    expect(find.text('الأرواح: 2'), findsOneWidget);
    await tester.tap(find.text('استكمال المرحلة'));
    await tester.pump();
    expect(flight.alive, isTrue);
    expect(flight.fuel, 45);
    expect(find.text('الأرواح: 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
