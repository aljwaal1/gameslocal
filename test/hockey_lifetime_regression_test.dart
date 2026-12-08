import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/air_hockey/air_hockey_game.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Guest extends LocalNetworkCore {
  _Guest() : super(gameId: 'air_hockey');

  final incoming = StreamController<NetworkMessage>.broadcast();

  @override
  LocalNetworkState get state => const LocalNetworkState(
        mode: LocalNetworkMode.client,
        status: LocalNetworkStatus.connected,
        players: [],
      );

  @override
  Stream<NetworkMessage> get messages => incoming.stream;

  void syncScore({required int host, required int guest}) {
    incoming.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: 'air_hockey',
      senderId: 'host',
      payload: {
        'action': 'hockey_state',
        'puckX': .5,
        'puckY': .5,
        'bottomX': .5,
        'bottomY': .84,
        'topX': .5,
        'topY': .16,
        'bottomScore': host,
        'topScore': guest,
        'playing': true,
      },
    ));
  }

  @override
  void dispose() {
    unawaited(incoming.close());
    super.dispose();
  }
}

void main() {
  testWidgets('LAN replay clears the goal flash without reporting a new goal',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'sound_enabled': false,
      'vibration_enabled': false,
    });
    await AppSettingsController.instance.load();
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final guest = _Guest();
    await tester
        .pumpWidget(MaterialApp(home: AirHockeyGameScreen(networkCore: guest)));
    expect(find.byTooltip('سرعة المباراة'), findsNothing);
    guest.syncScore(host: 1, guest: 0);
    await tester.pump();
    expect(find.text('هدف للخصم!'), findsOneWidget);

    guest.syncScore(host: 0, guest: 0);
    await tester.pump();
    final ownGoal = find.text('هدف لك!').evaluate().isNotEmpty;
    final opponentGoal = find.text('هدف للخصم!').evaluate().isNotEmpty;
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpWidget(const SizedBox());
    guest.dispose();

    expect(ownGoal, isFalse);
    expect(opponentGoal, isFalse);
  });

  testWidgets('a prior goal timer cannot hide feedback for the next goal',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'sound_enabled': false,
      'vibration_enabled': false,
    });
    await AppSettingsController.instance.load();
    final guest = _Guest();
    await tester
        .pumpWidget(MaterialApp(home: AirHockeyGameScreen(networkCore: guest)));

    guest.syncScore(host: 1, guest: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    guest.syncScore(host: 1, guest: 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final latestOpacity = tester
        .widget<AnimatedOpacity>(find.ancestor(
          of: find.text('هدف لك!'),
          matching: find.byType(AnimatedOpacity),
        ))
        .opacity;

    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpWidget(const SizedBox());
    guest.dispose();
    expect(latestOpacity, 1);
  });
}
