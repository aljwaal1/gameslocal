import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';

import 'plane_screen_behavior_test.dart' show PlaneTestCore, painter;

void main() {
  testWidgets('fuel alarm beeps at 25%, repeats until refill, and then rearms',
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
    const audio = MethodChannel('xyz.luan/audioplayers');
    messenger.setMockMethodCallHandler(audio, (call) async {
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
            c.method == 'setVolume' && (c.arguments as Map)['volume'] == .54)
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
    expect(beeps(), 1);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(beeps(), 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(beeps(), 2);

    await fuel(47);
    expect(find.text('وقود منخفض'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(beeps(), 2);

    await fuel(19);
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

    await fuel(19);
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
