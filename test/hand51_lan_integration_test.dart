import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/arcade_browser_games.dart';
import 'package:gameslocal/core/network/arcade_browser_room.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/hand51/hand51_duel.dart';
import 'package:gameslocal/games/hand51/hand51_lan_session.dart';

const timeout = Duration(seconds: 4);
Hand51Duel cards() => Hand51Duel(dealOrder: () => List.generate(54, (i) => i));

void main() {
  test('native LAN peers receive only their own hands and can play both turns',
      () async {
    final host = LocalNetworkCore(gameId: 'hand51', maxLocalPlayers: 2);
    final guest = LocalNetworkCore(gameId: 'hand51', maxLocalPlayers: 2);
    final observer = LocalNetworkCore(gameId: 'hand51', maxLocalPlayers: 2);
    addTearDown(host.dispose);
    addTearDown(guest.dispose);
    addTearDown(observer.dispose);

    await host.createRoom(playerName: 'المضيف');
    final gotJoin = host.stateStream
        .firstWhere((s) => s.players.length == 2)
        .timeout(timeout);
    await guest.joinRoom(
        hostAddress: '127.0.0.1',
        playerName: 'الضيف',
        port: host.state.port,
        roomCode: host.state.roomCode);
    await gotJoin;
    final observerBlocked = observer.stateStream
        .firstWhere((s) => s.status == LocalNetworkStatus.error)
        .timeout(timeout);
    await observer.joinRoom(
        hostAddress: '127.0.0.1',
        playerName: 'المتفرج',
        port: host.state.port,
        roomCode: host.state.roomCode);
    await observerBlocked;

    final watcher = <NetworkMessage>[];
    final sub = observer.messages.listen((m) {
      if (m.payload['action'] == 'hand51_state' ||
          m.type == NetworkMessageType.startGame) watcher.add(m);
    });
    addTearDown(sub.cancel);
    final guestStart = guest.messages
        .firstWhere((m) => m.type == NetworkMessageType.startGame)
        .timeout(timeout);
    host.startGame();
    await guestStart;
    final h = Hand51LanSession(host, testDuel: cards()),
        g = Hand51LanSession(guest);
    addTearDown(h.dispose);
    addTearDown(g.dispose);
    final first = await g.updates.first.timeout(timeout);
    expect(first['hand'], List.generate(13, (i) => i + 13));
    expect(h.view?['hand'], List.generate(13, (i) => i));
    expect(first['opponentCount'], 13);
    expect(h.play(const Hand51Command(Hand51Op.drawDeck, 0)), true);
    await g.updates.firstWhere((s) => s['revision'] == 1).timeout(timeout);
    final next =
        g.updates.firstWhere((s) => s['revision'] == 2).timeout(timeout);
    expect(h.play(const Hand51Command(Hand51Op.discard, 1, cards: [52])), true);
    expect((await next)['turnMine'], true);

    final draw =
        g.updates.firstWhere((s) => s['revision'] == 3).timeout(timeout);
    expect(g.play(const Hand51Command(Hand51Op.drawDiscard, 2)), true);
    expect((await draw)['hand'], contains(52));

    final barrier = observer.messages
        .firstWhere((m) => m.type == NetworkMessageType.playerReady)
        .timeout(timeout);
    host.markReady(guest.localPlayerId, true);
    await barrier;
    expect(watcher, isEmpty,
        reason: 'a third unseated device must receive no hand');
  });

  test('Safari room runs a duel over the real WebSocket bridge', () async {
    final host = LocalNetworkCore(gameId: 'hand51', maxLocalPlayers: 2);
    addTearDown(host.dispose);
    await host.createRoom(playerName: 'المضيف');
    final room =
        ArcadeBrowserRoom(host: host, game: arcadeBrowserGameFor('hand51')!);
    addTearDown(room.close);
    final url = await room.start(bindAddress: InternetAddress.loopbackIPv4);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final response = await (await client.getUrl(url)).close();
    final html = await utf8.decoder.bind(response).join();
    expect(response.statusCode, 200);
    expect(html, contains('أكّد الفتح'));
    final ws = await WebSocket.connect(
        url.replace(scheme: 'ws', path: '${url.path}/ws').toString(),
        headers: {'Origin': url.origin});
    addTearDown(ws.close);
    final events = ws
        .map((x) => (jsonDecode(x as String) as Map).cast<String, dynamic>())
        .asBroadcastStream();
    final joined =
        events.firstWhere((x) => x['type'] == 'joined').timeout(timeout);
    ws.add(jsonEncode({'type': 'join', 'name': 'الآيفون'}));
    await joined;

    final first =
        events.firstWhere((x) => x['type'] == 'state').timeout(timeout);
    host.startGame();
    final match = Hand51LanSession(host, testDuel: cards());
    addTearDown(match.dispose);
    final state = (await first)['data'] as Map;
    expect(state['hand'], List.generate(13, (i) => i + 13));
    expect(state.keys.toSet(), {
      'action',
      'revision',
      'round',
      'turnMine',
      'drew',
      'stockCount',
      'discard',
      'hand',
      'opponentCount',
      'melds',
      'opening',
      'openingPoints',
      'opened',
      'opponentOpened',
      'ownPenalty',
      'opponentPenalty',
      'roundFinished',
      'matchFinished',
    });
    final hostView = match.view!;
    expect(hostView['hand'], List.generate(13, (i) => i));
    expect(
        (hostView['hand'] as List)
            .toSet()
            .intersection((state['hand'] as List).toSet()),
        isEmpty);
    expect(state['opponentCount'], (hostView['hand'] as List).length);
    expect(state['discard'], hostView['discard']);
    expect(state['discard'], 53);
    expect(state['melds'], hostView['melds']);
    expect(match.play(const Hand51Command(Hand51Op.drawDeck, 0)), true);
    await events
        .firstWhere((x) => x['type'] == 'state' && x['data']['revision'] == 1)
        .timeout(timeout);
    final turn = events
        .firstWhere((x) => x['type'] == 'state' && x['data']['revision'] == 2)
        .timeout(timeout);
    expect(match.play(const Hand51Command(Hand51Op.discard, 1, cards: [52])),
        true);
    final publicAfterDiscard = (await turn)['data'] as Map;
    expect(publicAfterDiscard['turnMine'], true);
    expect(publicAfterDiscard['discard'], 52);
    expect(publicAfterDiscard.containsKey('discardHistory'), false);

    final draws = events
        .firstWhere((x) => x['type'] == 'state' && x['data']['revision'] == 3)
        .timeout(timeout);
    // A simultaneous read-only sync must not consume the move rate limit.
    ws.add(jsonEncode({
      'type': 'move',
      'data': {'action': 'hand51_sync'},
    }));
    ws.add(jsonEncode({
      'type': 'move',
      'data': const Hand51Command(Hand51Op.drawDiscard, 2).toJson()
    }));
    final drawn = (await draws)['data'] as Map;
    expect(drawn['hand'], contains(52));
    expect(drawn['opponentCount'], 13);

    // A stale packet must not replace cards or increment the revision.
    await Future<void>.delayed(const Duration(milliseconds: 35));
    final refused = events
        .firstWhere((x) => x['type'] == 'state' && x['data']['notice'] != null)
        .timeout(timeout);
    ws.add(jsonEncode({
      'type': 'move',
      'data': const Hand51Command(Hand51Op.discard, 2, cards: [52]).toJson()
    }));
    expect((await refused)['data']['revision'], 3);
    expect(match.view?['turnMine'], false);
  });
}
