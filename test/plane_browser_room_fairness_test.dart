import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/arcade_browser_games.dart';
import 'package:gameslocal/core/network/arcade_browser_room.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/games/fuel_plane/fuel_plane_game.dart';

class _LoopbackHttp extends HttpOverrides {}

void main() {
  testWidgets('one real host tick sends a draw to the browser room peer',
      (tester) async {
    AppSettingsController.instance.soundEnabled = false;
    AppSettingsController.instance.vibrationEnabled = false;
    const limit = Duration(seconds: 4);
    final host = LocalNetworkCore(gameId: 'fuel_plane', maxLocalPlayers: 2);
    final room = ArcadeBrowserRoom(
        host: host, game: arcadeBrowserGameFor('fuel_plane')!);
    WebSocket? ws;
    try {
      final packets = <Map<String, dynamic>>[];
      await tester.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
            await host.createRoom(playerName: 'المضيف');
            final url =
                await room.start(bindAddress: InternetAddress.loopbackIPv4);
            final client = HttpClient();
            try {
              final response = await (await client.getUrl(url)).close();
              expect(response.statusCode, HttpStatus.ok);
              expect(await utf8.decoder.bind(response).join(),
                  contains('plane_control'));
            } finally {
              client.close(force: true);
            }
            ws = await WebSocket.connect(
                url.replace(scheme: 'ws', path: '${url.path}/ws').toString(),
                headers: {'Origin': url.origin});
            final joined = Completer<void>();
            ws!.listen((raw) {
              final message =
                  (jsonDecode(raw as String) as Map).cast<String, dynamic>();
              packets.add(message);
              if (message['type'] == 'joined') joined.complete();
            });
            ws!.add(jsonEncode({'type': 'join', 'name': 'الآيفون'}));
            await joined.future.timeout(limit);
          }, _LoopbackHttp()));
      await tester.pumpWidget(
          MaterialApp(home: FuelPlaneGameScreen(networkCore: host)));
      final dynamic flight = tester.state(find.byType(FuelPlaneGameScreen));
      await tester.runAsync(() async {
        host.startGame();
        flight.start();
        (flight.timer as Timer).cancel();
        flight.planeX = .47;
        ws!.add(jsonEncode({
          'type': 'move',
          'data': {'action': 'plane_control', 'x': .53},
        }));
        final steeringTimer = Stopwatch()..start();
        while (flight.remoteX != .53) {
          if (steeringTimer.elapsed > limit) fail('host received no steering');
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        flight.distance = 125;
        flight.tick();
        final dynamic wave =
            (flight.objects as List).singleWhere((o) => o.dodgeOnly == true);
        wave.y = .82;
        flight.tick();
        final timer = Stopwatch()..start();
        while (!packets.any(
            (p) => p['type'] == 'state' && p['data']['gameOver'] == true)) {
          if (timer.elapsed > limit) fail('browser received no final snapshot');
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      });
      final data = packets.lastWhere(
          (p) => p['type'] == 'state' && p['data']['gameOver'] == true)['data'];
      expect(data['alive'], isFalse);
      expect(data['remoteAlive'], isFalse);
      expect(data['resultText'], 'تعادل');
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await ws?.close();
        await room.close();
        host.dispose();
      });
    }
  });
}
