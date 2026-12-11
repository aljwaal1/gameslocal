import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';

import 'plane_screen_behavior_test.dart' show PlaneTestCore, painter, unmount;

void main() {
  testWidgets('a long frame detects a bullet crossing a ship exactly once',
      (tester) async {
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    final vibration = settings.vibrationEnabled;
    settings.soundEnabled = false;
    settings.vibrationEnabled = false;
    addTearDown(() {
      settings.soundEnabled = sound;
      settings.vibrationEnabled = vibration;
    });

    final core = PlaneTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: FuelPlaneGameScreen(networkCore: core)));
    core.snapshot({
      'mode': 1,
      'distance': 15000,
      'objects': [
        {'x': .55, 'y': .50, 'type': 1, 'size': .066},
        {'x': .30, 'y': .50, 'type': 1, 'size': .066},
      ],
      'bullets': [
        {'x': .55, 'y': .57, 'remote': true},
      ],
    });
    await tester.pump();

    // Run the same authoritative tick used by host and solo play. At the
    // supported 90 ms step cap, this projectile passes fully through the
    // target even though neither its start nor its end is inside the hull.
    final dynamic state = tester.state(find.byType(FuelPlaneGameScreen));
    core.mode = LocalNetworkMode.host;
    state.fireCooldown = 50;
    state.remoteFireCooldown = 50;
    state.lastSimulationMicros = -100000;
    state.tick();
    await tester.pump();

    expect(state.score, 174);
    expect(painter(tester).obstacles.where((o) => o.x == .55), isEmpty);
    expect(painter(tester).obstacles.where((o) => o.x == .30), hasLength(1));
    expect(painter(tester).projectiles, isEmpty);
    final burst = painter(tester).motion!.bursts.single;
    expect(burst.x, .55);
    expect(burst.y, inInclusiveRange(.50, .55));
    expect(burst.crash, isFalse);

    state.tick();
    await tester.pump();
    expect(state.score, 174);
    expect(painter(tester).motion!.bursts, hasLength(1));
    await unmount(tester);
  });
  testWidgets('a long tick strikes armor first regardless of spawn order',
      (tester) async {
    final core = PlaneTestCore();
    addTearDown(core.dispose);
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    final vibration = settings.vibrationEnabled;
    settings.soundEnabled = false;
    settings.vibrationEnabled = false;
    addTearDown(() {
      settings.soundEnabled = sound;
      settings.vibrationEnabled = vibration;
    });
    await tester
        .pumpWidget(MaterialApp(home: FuelPlaneGameScreen(networkCore: core)));
    core.snapshot({
      'mode': 1,
      'distance': 15000,
      'objects': [
        {'x': .55, 'y': .50, 'type': 1, 'size': .033},
        {'x': .55, 'y': .58, 'type': 1, 'size': .033, 'dodgeOnly': true},
      ],
      'bullets': [
        {'x': .55, 'y': .68, 'remote': true},
      ],
    });
    await tester.pump();
    final dynamic state = tester.state(find.byType(FuelPlaneGameScreen));
    core.mode = LocalNetworkMode.host;
    state.fireCooldown = 50;
    state.remoteFireCooldown = 50;
    state.lastSimulationMicros = -100000;
    state.tick();
    await tester.pump();
    expect(state.score, 99, reason: 'farther target is shielded by the armor');
    expect(painter(tester).obstacles.where((o) => o.x == .55), hasLength(2));
    expect(painter(tester).projectiles, isEmpty);
    expect(painter(tester).motion!.bursts, isEmpty);
    await unmount(tester);
  });
}
