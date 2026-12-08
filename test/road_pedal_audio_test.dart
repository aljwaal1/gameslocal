import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/retro_road/retro_road_game.dart';
import 'package:gameslocal/games/retro_road/road_speed_control.dart';

void main() {
  test('drive pace integrates over elapsed seconds, with a bounded catch-up',
      () {
    final slowerFrames = RoadSpeedControl(), fasterFrames = RoadSpeedControl();
    var slowerTravel = 0.0, fasterTravel = 0.0;
    for (var i = 0; i < 10; i++) {
      slowerFrames.step(
          seconds: .03, racePace: .008, throttle: true, brake: false);
      slowerTravel += .03 * slowerFrames.travelPace;
    }
    for (var i = 0; i < 20; i++) {
      fasterFrames.step(
          seconds: .015, racePace: .008, throttle: true, brake: false);
      fasterTravel += .015 * fasterFrames.travelPace;
    }
    expect(fasterFrames.pace, closeTo(slowerFrames.pace, .000001));
    expect(fasterTravel, closeTo(slowerTravel, 1e-10));
    final prior = fasterFrames.pace;
    fasterFrames.step(
        seconds: double.nan, racePace: .008, throttle: false, brake: true);
    expect(fasterFrames.pace, prior);
    fasterFrames.step(
        seconds: 10, racePace: .008, throttle: false, brake: true);
    expect(fasterFrames.pace, greaterThan(RoadSpeedControl.brakePace));
  });

  test('solo cruise profiles stay distinct, bounded, and retain pedal priority',
      () {
    double settled(RoadCruiseProfile profile,
        {bool throttle = false, bool brake = false}) {
      final control = RoadSpeedControl();
      for (var i = 0; i < 60; i++) {
        control.step(
            seconds: .03,
            racePace: .012,
            throttle: throttle,
            brake: brake,
            profile: profile);
      }
      return control.pace;
    }

    final slow = settled(RoadCruiseProfile.relaxed);
    final standard = settled(RoadCruiseProfile.standard);
    final fast = settled(RoadCruiseProfile.sport);
    expect(slow, lessThan(standard * .85));
    expect(fast, greaterThan(standard * 1.1));
    expect(settled(RoadCruiseProfile.sport, throttle: true),
        inInclusiveRange(fast, RoadSpeedControl.maxPace));
    expect(settled(RoadCruiseProfile.sport, throttle: true, brake: true),
        closeTo(RoadSpeedControl.brakePace, .00001));
    expect(RoadSpeedControl.engineRate(RoadSpeedControl.maxPace),
        greaterThan(RoadSpeedControl.engineRate(.019)));
  });

  testWidgets('solo controls accelerate, brake, steer and rev the engine',
      (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers.global/events'
    ]) {
      messenger.setMockMethodCallHandler(
          MethodChannel(name), (_) async => null);
    }
    final calls = <MethodCall>[];
    final loops = <String>{};
    messenger.setMockMethodCallHandler(
        const MethodChannel('xyz.luan/audioplayers'), (call) async {
      final args = call.arguments as Map;
      final id = args['playerId'] as String;
      if (call.method == 'create') {
        messenger.setMockMethodCallHandler(
            MethodChannel('xyz.luan/audioplayers/events/$id'),
            (_) async => null);
      }
      calls.add(call);
      if (call.method == 'setReleaseMode' &&
          args['releaseMode'] == 'ReleaseMode.loop') loops.add(id);
      if (call.method == 'setSourceBytes') {
        messenger.handlePlatformMessage(
            'xyz.luan/audioplayers/events/$id',
            const StandardMethodCodec().encodeSuccessEnvelope(
                {'event': 'audio.onPrepared', 'value': true}),
            (_) {});
      }
      return null;
    });
    final settings = AppSettingsController.instance;
    settings.soundEnabled = true;
    settings.vibrationEnabled = false;
    addTearDown(() {
      settings.setSoundEnabled(true);
      settings.vibrationEnabled = true;
    });
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: child!,
      ),
      home: const RetroRoadGameScreen(),
    ));
    await tester.tap(find.text('ابدأ'));
    await tester.pump();
    final dynamic state = tester.state(find.byType(RetroRoadGameScreen));
    state.timer.cancel();
    Future<void> advance() async {
      for (var i = 0; i < 80; i++) {
        // Isolate pedal response from the independent progression of cruise
        // pace as distance and traffic increase over a long test run.
        state.cars.clear();
        state.distance = 0;
        state.tick();
        await tester.pump(const Duration(milliseconds: 4));
      }
    }

    expect(find.text('تسارع'), findsOneWidget);
    expect(find.text('فرامل'), findsOneWidget);
    final engine = loops.single;
    List<MethodCall> engineCalls(String method) => calls
        .where((c) =>
            c.method == method && (c.arguments as Map)['playerId'] == engine)
        .toList();
    double latestRate() =>
        (engineCalls('setPlaybackRate').last.arguments as Map)['playbackRate']
            as double;
    expect(engineCalls('resume'), hasLength(1));
    expect((engineCalls('setVolume').last.arguments as Map)['volume'],
        greaterThanOrEqualTo(.55));
    final wav = (engineCalls('setSourceBytes').single.arguments as Map)['bytes']
        as Uint8List;
    final pcm = ByteData.sublistView(wav);
    final rate = pcm.getUint32(24, Endian.little);
    final sampleCount = (wav.length - 44) ~/ 2;
    (double, int) measure(double hz) {
      var real = 0.0, imag = 0.0, peak = 0;
      for (var i = 0; i < sampleCount; i++) {
        final sample = pcm.getInt16(44 + 2 * i, Endian.little);
        final phase = 2 * math.pi * hz * i / rate;
        real += sample * math.cos(phase);
        imag += sample * math.sin(phase);
        peak = math.max(peak, sample.abs());
      }
      return (math.sqrt(real * real + imag * imag) * 2 / sampleCount, peak);
    }

    final mainHarmonic = measure(232);
    expect(mainHarmonic.$1, greaterThan(4500));
    expect(mainHarmonic.$1, greaterThan(4 * measure(60).$1));
    expect(mainHarmonic.$2, lessThan(32767),
        reason: 'engine sample never clips');

    await advance();
    final cruise = state.speed as double;
    final cruisePitch = latestRate();
    expect(cruise, greaterThan(.008));
    final gas = await tester.startGesture(tester.getCenter(find.text('تسارع')));
    await advance();
    expect(state.speed, greaterThan(cruise * 1.15));
    expect(latestRate(), greaterThan(cruisePitch));
    expect(engineCalls('resume'), hasLength(1),
        reason: 'raising RPM does not restart the loop');

    final brake =
        await tester.startGesture(tester.getCenter(find.text('فرامل')));
    await advance();
    expect(state.speed, lessThan(cruise * .8));
    expect(latestRate(), lessThan(cruisePitch));
    await brake.up();
    await gas.cancel();
    await advance();
    expect(state.speed, closeTo(cruise, .001),
        reason: 'releasing controls restores cruise');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await advance();
    expect(state.speed, greaterThan(cruise * 1.15));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await advance();
    expect(state.speed, lessThan(cruise * .8));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await advance();
    expect(state.speed, closeTo(cruise, .001));
    await tester.tap(find.byKey(const ValueKey('road-cruise-profile')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await tester.tap(find.byWidgetPredicate(
      (widget) =>
          widget is CheckedPopupMenuItem<RoadCruiseProfile> &&
          widget.value == RoadCruiseProfile.sport,
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await advance();
    expect(state.speed, greaterThan(cruise * 1.1));
    await tester.tap(find.byKey(const ValueKey('road-cruise-profile')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await tester.tap(find.byWidgetPredicate(
      (widget) =>
          widget is CheckedPopupMenuItem<RoadCruiseProfile> &&
          widget.value == RoadCruiseProfile.relaxed,
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    await advance();
    expect(state.speed, lessThan(cruise));
    await tester.tap(find.text('يمين'));
    await advance();
    expect(state.playerX, greaterThan(.58));
    tester.view.physicalSize = const Size(640, 320);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('تسارع').hitTestable(), findsOneWidget);
    expect(find.text('فرامل').hitTestable(), findsOneWidget);

    settings.setSoundEnabled(false);
    await tester.pump();
    final mutedResumeCount = engineCalls('resume').length;
    final stopsAfterMute = engineCalls('stop').length;
    await advance();
    expect(stopsAfterMute, greaterThan(1));
    expect(engineCalls('resume'), hasLength(mutedResumeCount));
    settings.setSoundEnabled(true);
    await tester.pump();
    expect(engineCalls('resume'), hasLength(mutedResumeCount + 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(engineCalls('stop').length, greaterThan(stopsAfterMute));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(tester.takeException(), isNull);
  });
}
