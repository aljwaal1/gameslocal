import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'network/legacy_lan_invite.dart';
import 'network/local_lan_address.dart';

class IphoneWebPlayer {
  const IphoneWebPlayer({required this.id, required this.name});

  final String id;
  final String name;
}

class IphoneWebEvent {
  const IphoneWebEvent({
    required this.playerId,
    required this.type,
    required this.data,
  });

  final String playerId;
  final String type;
  final Map<String, dynamic> data;
}

class IphoneGameBridge {
  IphoneGameBridge({
    required this.html,
    this.port = 40448,
  });

  static const int _maxPlayers = 12;
  static const int _maxMessageCharacters = 32768;

  final String html;
  final int port;
  HttpServer? _server;
  bool _disposed = false;
  final Map<String, IphoneWebPlayer> _players = <String, IphoneWebPlayer>{};
  final Map<String, WebSocket> _sockets = <String, WebSocket>{};

  final StreamController<List<IphoneWebPlayer>> players =
      StreamController<List<IphoneWebPlayer>>.broadcast();
  final StreamController<IphoneWebEvent> events =
      StreamController<IphoneWebEvent>.broadcast();

  Future<String> start() async {
    if (_disposed) {
      throw StateError('IphoneGameBridge has already been disposed.');
    }

    await _server?.close(force: true);
    _server = null;

    final address = await LocalLanAddress.require();
    try {
      _server = await HttpServer.bind(address, port);
    } on SocketException {
      _server = await HttpServer.bind(address, 0);
    }

    final invite = LegacyLanInvite(address, _server!.port);
    _server!.listen(
      (request) => invite.handle(
        request,
        html: () => html,
        onSocket: _attachSocket,
      ),
      onError: (_) {},
      cancelOnError: false,
    );
    return invite.url.toString();
  }

  void _attachSocket(WebSocket socket) {
    String? playerId;
    socket.listen(
      (dynamic raw) {
        if (_disposed) return;
        final String rawText = raw.toString();
        if (rawText.length > _maxMessageCharacters) return;

        try {
          final Object? decoded = jsonDecode(rawText);
          if (decoded is! Map) return;
          final Map<String, dynamic> message = decoded.map<String, dynamic>(
            (dynamic key, dynamic value) =>
                MapEntry<String, dynamic>(key.toString(), value),
          );
          final String type = (message['type'] ?? '').toString();

          if (type == 'join') {
            if (playerId != null) {
              final IphoneWebPlayer? existing = _players[playerId];
              if (existing != null) {
                socket.add(jsonEncode(<String, dynamic>{
                  'type': 'joined',
                  'id': existing.id,
                  'name': existing.name,
                }));
              }
              return;
            }
            if (_players.length >= _maxPlayers) {
              socket.add(jsonEncode(<String, dynamic>{
                'type': 'error',
                'message': 'الغرفة ممتلئة',
              }));
              unawaited(socket.close(WebSocketStatus.policyViolation));
              return;
            }

            final String rawName = (message['name'] ?? '').toString().trim();
            final String name = rawName.isEmpty
                ? 'لاعب آيفون'
                : (rawName.length > 32 ? rawName.substring(0, 32) : rawName);
            playerId = 'web-${DateTime.now().microsecondsSinceEpoch}';
            final IphoneWebPlayer player = IphoneWebPlayer(
              id: playerId!,
              name: name,
            );
            _players[player.id] = player;
            _sockets[player.id] = socket;
            socket.add(jsonEncode(<String, dynamic>{
              'type': 'joined',
              'id': player.id,
              'name': player.name,
            }));
            _emitPlayers();
            return;
          }

          if (playerId != null && !_disposed && !events.isClosed) {
            events.add(IphoneWebEvent(
              playerId: playerId!,
              type: type,
              data: message,
            ));
          }
        } catch (_) {}
      },
      onDone: () => _remove(playerId),
      onError: (_) => _remove(playerId),
      cancelOnError: true,
    );
  }

  void _emitPlayers() {
    if (_disposed || players.isClosed) return;
    players.add(List<IphoneWebPlayer>.unmodifiable(_players.values));
  }

  void _remove(String? id) {
    if (id == null) return;
    _players.remove(id);
    _sockets.remove(id);
    _emitPlayers();
  }

  void broadcast(Map<String, dynamic> message) {
    broadcastToPlayers((_) => message);
  }

  void broadcastToPlayers(
      Map<String, dynamic> Function(String playerId) project) {
    if (_disposed) return;
    for (final MapEntry<String, WebSocket> entry
        in List<MapEntry<String, WebSocket>>.from(_sockets.entries)) {
      try {
        entry.value.add(jsonEncode(project(entry.key)));
      } catch (_) {
        _remove(entry.key);
      }
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    final HttpServer? server = _server;
    _server = null;
    await server?.close(force: true);

    final List<WebSocket> sockets = List<WebSocket>.from(_sockets.values);
    _sockets.clear();
    _players.clear();
    for (final WebSocket socket in sockets) {
      try {
        await socket.close(WebSocketStatus.goingAway);
      } catch (_) {}
    }

    if (!players.isClosed) await players.close();
    if (!events.isClosed) await events.close();
  }
}
