import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../lib/core/network/arcade_browser_games.dart';
import '../lib/core/network/arcade_browser_room.dart';
import '../lib/core/network/local_network_core.dart';
import '../lib/core/network/network_message.dart';

Future<void> main() async {
  final host = LocalNetworkCore(gameId: 'fuel_plane', maxLocalPlayers: 2);
  await host.createRoom(playerName: 'المضيف');
  final room =
      ArcadeBrowserRoom(host: host, game: arcadeBrowserGameFor('fuel_plane')!);
  final address = await room.start(bindAddress: InternetAddress.loopbackIPv4);
  var announced = false;
  final roster = host.stateStream.listen((s) {
    if (announced || !s.players.any((p) => !p.isHost && p.isReady)) return;
    announced = true;
    Future<void>.delayed(const Duration(milliseconds: 80), () {
      host.startGame();
      host.sendMove({
        'action': 'plane_start',
        'running': true,
        'level': 2,
        'distance': 1520,
        'alive': true,
        'remoteAlive': true,
        'fuel': 75,
        'remoteFuel': 48,
        'score': 913,
        'remoteScore': 613,
        'planeX': .36,
        'remoteX': .54,
        'objects': [
          {'type': 0, 'x': .60, 'y': .4, 'size': .066}
        ],
        'bullets': []
      }, senderId: host.localPlayerId);
    });
  });
  final moves = host.messages.listen((m) {
    if (m.type == NetworkMessageType.move && m.senderId != host.localPlayerId)
      stdout.writeln('CONTROL ' + jsonEncode(m.payload));
  });
  stdout.writeln('URL ' + address.toString());
  await stdin.transform(utf8.decoder).transform(const LineSplitter()).first;
  await roster.cancel();
  await moves.cancel();
  await room.close();
  host.dispose();
}
