import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/arcade_browser_games.dart';
import 'package:gameslocal/core/network/arcade_browser_room.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';

// Simulates a room already created on Wi-Fi A when the phone moves to Wi-Fi B.
class _StaleNetworkHost extends LocalNetworkCore {
  _StaleNetworkHost() : super(gameId: 'air_hockey', maxLocalPlayers: 2);

  static const previousAddress = '192.0.2.209';

  @override
  LocalNetworkState get state =>
      super.state.copyWith(hostAddress: previousAddress);
}

void main() {
  test('Air Hockey creates a reachable invite after the host changes Wi-Fi',
      () async {
    final host = _StaleNetworkHost();
    addTearDown(host.dispose);
    await host.createRoom(playerName: 'المضيف');
    expect(host.state.hostAddress, _StaleNetworkHost.previousAddress);
    final room = ArcadeBrowserRoom(
        host: host, game: arcadeBrowserGameFor('air_hockey')!);
    addTearDown(room.close);

    final url = await room.start();
    expect(url.host, isNot(_StaleNetworkHost.previousAddress));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    expect(room.pageRequested, isFalse);
    final notInvite = await (await client.getUrl(url.resolve('/'))).close();
    expect(notInvite.statusCode, HttpStatus.notFound);
    await notInvite.drain<void>();
    expect(room.pageRequested, isFalse);
    final reached = room.pageRequests.first.timeout(const Duration(seconds: 4));
    final response = await (await client.getUrl(url)).close();
    expect(response.statusCode, HttpStatus.ok);
    expect(await utf8.decoder.bind(response).join(), contains('mountArcade'));
    expect(await reached, isTrue);
    expect(room.pageRequested, isTrue);
    expect(host.state.players, hasLength(1),
        reason: 'loading the page is not joining the game');
  });

  test('Safari room joins the real host roster and exchanges real messages',
      () async {
    final host = LocalNetworkCore(gameId: 'retro_road', maxLocalPlayers: 2);
    addTearDown(host.dispose);
    await host.createRoom(playerName: 'المضيف');
    final spec = arcadeBrowserGameFor('retro_road')!;
    final room = ArcadeBrowserRoom(host: host, game: spec);
    addTearDown(room.close);
    final url = await room.start(bindAddress: InternetAddress.loopbackIPv4);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await (await client.getUrl(url)).close();
    expect(response.statusCode, 200);
    expect(await utf8.decoder.bind(response).join(), contains('mountArcade'));
    final hidden = await (await client.getUrl(url.resolve('/'))).close();
    expect(hidden.statusCode, 404);
    await hidden.drain<void>();

    final wsUrl = url.replace(scheme: 'ws', path: '${url.path}/ws');
    await expectLater(
        WebSocket.connect(wsUrl.toString(),
            headers: {'Origin': 'http://example.invalid'}),
        throwsA(isA<WebSocketException>()));

    final ws = await WebSocket.connect(wsUrl.toString(),
        headers: {'Origin': url.origin});
    addTearDown(ws.close);
    final messages = ws
        .map(
            (raw) => (jsonDecode(raw as String) as Map).cast<String, dynamic>())
        .asBroadcastStream();
    final joined = messages.firstWhere((m) => m['type'] == 'joined');
    ws.add(jsonEncode({'type': 'join', 'name': 'لاعب الآيفون'}));
    final connected = await joined.timeout(const Duration(seconds: 3));
    expect(host.state.players.map((p) => p.name), ['المضيف', 'لاعب الآيفون']);

    // An active connected guest keeps the one available seat.
    await expectLater(
        WebSocket.connect(wsUrl.toString(), headers: {'Origin': url.origin}),
        throwsA(isA<WebSocketException>()));

    final started = messages.firstWhere((m) => m['type'] == 'start');
    host.startGame();
    await started.timeout(const Duration(seconds: 3));

    final realMove = host.messages.firstWhere((m) =>
        m.type == NetworkMessageType.move && m.senderId != host.localPlayerId);
    ws.add(jsonEncode({
      'type': 'move',
      'data': {'action': 'road_state', 'x': 0.2}
    }));
    ws.add(jsonEncode({
      'type': 'move',
      'data': {'action': 'road_control', 'x': '0.8'}
    }));
    ws.add(jsonEncode({
      'type': 'move',
      'data': {'action': 'road_control', 'x': 0.71}
    }));
    expect((await realMove.timeout(const Duration(seconds: 3))).payload,
        {'action': 'road_control', 'x': 0.71});

    final snapshot = messages.firstWhere((m) => m['type'] == 'state');
    host.sendMove({'action': 'road_state', 'remoteX': 0.71, 'running': true},
        senderId: host.localPlayerId);
    expect((await snapshot.timeout(const Duration(seconds: 3)))['data'],
        containsPair('remoteX', 0.71));

    final dropped = host.stateStream
        .firstWhere((s) => s.players.any((p) => !p.isHost && !p.isReady));
    await ws.close();
    await dropped.timeout(const Duration(seconds: 3));

    final reconnect = await WebSocket.connect(wsUrl.toString(),
        headers: {'Origin': url.origin});
    addTearDown(reconnect.close);
    final rejoined = reconnect
        .map((raw) => jsonDecode(raw as String) as Map)
        .firstWhere((m) => m['type'] == 'joined');
    reconnect.add(jsonEncode({
      'type': 'join',
      'name': 'لاعب الآيفون',
      'resume': connected['resume']
    }));
    final replay = await rejoined.timeout(const Duration(seconds: 3));
    expect(replay['started'], isTrue);
    expect(host.state.players.last.isReady, isTrue);
  });

  test('game contracts reject state spoofing and normalize only legal controls',
      () {
    final hockey = arcadeBrowserGameFor('air_hockey')!;
    expect(hockey.control({'action': 'hockey_control', 'x': 1, 'y': 0}),
        {'action': 'hockey_control', 'x': 0.9, 'y': 0.51});
    expect(
        hockey.control({'action': 'hockey_control', 'x': double.nan, 'y': 0.7}),
        isNull);
    expect(hockey.control({'action': 'hockey_reset'}), isNull);
    final plane = arcadeBrowserGameFor('fuel_plane')!;
    expect(plane.control({'action': 'plane_control', 'x': -2}),
        {'action': 'plane_control', 'x': 0.08});
    expect(
        plane.control(
            {'action': 'plane_start_request', 'name': 'another player'}),
        {'action': 'plane_start_request'});
    expect(plane.control({'action': 'road_start_request'}), isNull);
    expect(arcadeBrowserGameFor('hand51')!.snapshotActions, {'hand51_state'});
  });
}
