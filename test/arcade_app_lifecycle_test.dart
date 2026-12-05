import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';
import 'package:gameslocal/games/retro_road/retro_road_game.dart';

void main() {
  setUp(() {
    AppSettingsController.instance.soundEnabled = false;
    AppSettingsController.instance.vibrationEnabled = false;
  });

  testWidgets('solo road freezes its simulation clock in the background',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RetroRoadGameScreen()));
    await tester.tap(find.text('ابدأ'));
    await tester.pump(const Duration(milliseconds: 31));
    final dynamic road = tester.state(find.byType(RetroRoadGameScreen));
    expect(road.distance, greaterThan(0));
    final int distance = road.distance;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    try {
      await tester.pump(const Duration(seconds: 1));
      expect(road.timer.isActive, isFalse);
      expect(road.simulationClock.isRunning, isFalse);
      expect(road.distance, distance);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pump(const Duration(milliseconds: 31));
    expect(road.timer.isActive, isTrue);
    expect(road.simulationClock.isRunning, isTrue);
    expect(road.running, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('flight clears held boost when the app loses focus',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: FuelPlaneGameScreen()));
    await tester.tap(find.text('ابدأ'));
    await tester.pump();
    final plane = find.byKey(const ValueKey('plane-scene'));
    final drag = await tester.startGesture(tester.getCenter(plane));
    await drag.moveBy(const Offset(0, -20));
    await drag.moveBy(const Offset(0, -55));
    await tester.pump(const Duration(milliseconds: 31));
    expect(find.text('تسريع'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 31));
    expect(find.text('تسريع'), findsNothing);

    await drag.up();
    await tester.pumpWidget(const SizedBox());
  });
}
