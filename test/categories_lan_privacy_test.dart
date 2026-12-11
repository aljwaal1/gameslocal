import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';

const _timeout = Duration(seconds: 4);

void main() {
  test('native LAN sends word submissions only to host until results',
      () async {
    LocalNetworkCore core() {
      final c = LocalNetworkCore(gameId: 'name_animal_object');
      addTearDown(c.dispose);
      return c;
    }

    final host = core(), writer = core(), peer = core();
    await host.createRoom(playerName: 'المضيف');
    expect(host.state.mode, LocalNetworkMode.host);

    Future<void> join(LocalNetworkCore c, String name, int count) async {
      final hostRoster = host.stateStream
          .firstWhere((state) => state.players.length == count)
          .timeout(_timeout);
      final clientRoster = c.stateStream
          .firstWhere((state) => state.players.length == count)
          .timeout(_timeout);
      await c.joinRoom(
        hostAddress: '127.0.0.1',
        playerName: name,
        port: host.state.port,
        roomCode: host.state.roomCode,
      );
      await hostRoster;
      await clientRoster;
    }

    await join(writer, 'اللاعب الأول', 2);
    await join(peer, 'اللاعب الثاني', 3);

    final received = <NetworkMessage>[];
    final subscription = peer.messages.listen(received.add);
    addTearDown(subscription.cancel);
    final hostSubmission = host.messages
        .firstWhere((m) => m.payload['action'] == 'categories_submit')
        .timeout(_timeout);
    const answers = {'اسم': 'باسم'};
    writer.sendMove({
      'action': 'categories_submit',
      'round': 1,
      'answers': answers,
      'endAll': false,
    }, senderId: writer.localPlayerId);
    final submitted = await hostSubmission;
    expect(submitted.senderId, writer.localPlayerId);
    expect(submitted.payload['answers'], answers);

    final peerStop = peer.messages
        .firstWhere((m) => m.payload['action'] == 'categories_stop')
        .timeout(_timeout);
    host.sendMove(
      {'action': 'categories_stop', 'round': 1},
      senderId: host.localPlayerId,
    );
    expect((await peerStop).payload.containsKey('answers'), isFalse);
    expect(
      received.where((m) => m.payload.containsKey('answers')),
      isEmpty,
      reason: 'other seats must not receive private submissions before results',
    );

    final reveal = peer.messages
        .firstWhere((m) => m.payload['action'] == 'categories_results')
        .timeout(_timeout);
    host.sendMove({
      'action': 'categories_results',
      'round': 1,
      'answers': {writer.localPlayerId: answers},
    }, senderId: host.localPlayerId);
    final result = await reveal;
    expect(result.senderId, host.localPlayerId);
    expect(result.payload['answers'], {writer.localPlayerId: answers});
  });
}
