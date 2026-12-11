import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';

import 'plane_screen_behavior_test.dart' show PlaneTestCore, painter, unmount;

void main() {
  setUp(() {
    AppSettingsController.instance.soundEnabled = false;
    AppSettingsController.instance.vibrationEnabled = false;
  });

  testWidgets('host schedules an early visible dodge wave in both LAN modes',
      (tester) async {
    for (final mode in [0, 1]) {
      final core = PlaneTestCore(mode: LocalNetworkMode.host);
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(mode),
        home: FuelPlaneGameScreen(networkCore: core),
      ));
      core.receive({'action': 'plane_mode', 'mode': mode});
      core.receive({'action': 'plane_start_request'});
      await tester.pump();
      final dynamic state = tester.state(find.byType(FuelPlaneGameScreen));
      state.distance = 125;
      state.tick();
      state.tick();
      await tester.pump();
      final List<dynamic> wire = core.sent.last['objects'] as List<dynamic>;
      final rocks = wire.where((x) => x['dodgeOnly'] == true);
      expect(rocks, hasLength(1));
      expect(rocks.single['type'], 1, reason: 'older guests still see a rock');
      expect(rocks.single['x'], .5);
      expect(state.fireCooldown, inInclusiveRange(17, 20));
      expect(state.remoteFireCooldown, inInclusiveRange(17, 20));
      await unmount(tester);
      core.dispose();
    }
  });

  testWidgets('two shots cannot clear a dodge-only rock but normal fire counts',
      (tester) async {
    final core = PlaneTestCore();
    addTearDown(core.dispose);
    await tester
        .pumpWidget(MaterialApp(home: FuelPlaneGameScreen(networkCore: core)));
    core.snapshot({
      'mode': 1,
      'distance': 1000,
      'objects': [
        {'x': .55, 'y': .50, 'type': 1, 'size': .066, 'dodgeOnly': true},
        {'x': .30, 'y': .50, 'type': 1, 'size': .066},
      ],
      'bullets': [
        {'x': .55, 'y': .55, 'remote': false},
        {'x': .55, 'y': .55, 'remote': true},
        {'x': .30, 'y': .55, 'remote': true},
      ],
    });
    await tester.pump();
    final dynamic flight = tester.state(find.byType(FuelPlaneGameScreen));
    core.mode = LocalNetworkMode.host;
    flight.fireCooldown = 50;
    flight.remoteFireCooldown = 50;
    flight.lastSimulationMicros = -100000;
    flight.tick();
    await tester.pump();
    expect(painter(tester).obstacles.where((o) => o.x == .55), hasLength(1));
    expect(painter(tester).obstacles.where((o) => o.x == .30), isEmpty);
    expect(flight.remoteScore, 81, reason: 'armor did not give score');
    expect(flight.score, 174, reason: 'normal hit still gave 75');
    expect(painter(tester).projectiles, isEmpty,
        reason: 'rock blocks both shots');
    await unmount(tester);
  });
}
