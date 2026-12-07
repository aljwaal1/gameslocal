import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';

import 'plane_screen_behavior_test.dart'
    show PlaneTestCore, painter, scene, unmount;

void main() {
  setUp(() {
    AppSettingsController.instance.soundEnabled = false;
    AppSettingsController.instance.vibrationEnabled = false;
  });

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320),
  ]) {
    testWidgets('Arabic steering follows the direction of touch at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = PlaneTestCore();
      addTearDown(core.dispose);
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
              size: size, textScaler: const TextScaler.linear(1.3)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: FuelPlaneGameScreen(networkCore: core),
          ),
        ),
      ));
      core.snapshot();
      await tester.pump();
      final bounds = tester.getRect(find.byType(Slider));
      final flightArea = tester.getRect(scene);
      await tester.tapAt(bounds.centerLeft + Offset(bounds.width * .24, 0));
      await tester.pump();
      expect(painter(tester).localX, lessThan(.5));
      expect(core.sent.last['x'], lessThan(.5));
      await tester.tapAt(bounds.centerLeft + Offset(bounds.width * .76, 0));
      await tester.pump();
      expect(painter(tester).localX, greaterThan(.5));
      expect(core.sent.last['x'], greaterThan(.5));
      expect(tester.getRect(scene), flightArea);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }

  testWidgets('fuel chip distinguishes urgent and caution without growing',
      (tester) async {
    final core = PlaneTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: FuelPlaneGameScreen(networkCore: core)));
    final chip = find.byKey(const ValueKey('plane-fuel-chip'));
    final initial = tester.getRect(chip);
    core.snapshot({'remoteFuel': 8.01});
    await tester.pump();
    expect(find.text('وقود منخفض'), findsOneWidget);
    expect(find.text('9%'), findsOneWidget);
    core.snapshot({'remoteFuel': 8.0});
    await tester.pump();
    expect(find.text('وقود حرج'), findsOneWidget);
    expect(find.text('8%'), findsOneWidget);
    expect(tester.widget<Semantics>(chip).properties.label, 'وقود حرج');
    expect(tester.getRect(chip), initial);
    core.snapshot({'remoteFuel': 40});
    await tester.pump();
    expect(find.text('وقود حرج'), findsNothing);
    expect(find.text('40%'), findsOneWidget);
    await unmount(tester);
  });
}
