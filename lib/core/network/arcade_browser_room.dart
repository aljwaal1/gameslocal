import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'arcade_browser_games.dart';
import 'arcade_browser_page.dart';
import 'local_lan_address.dart';
import 'local_network_core.dart';
import 'network_message.dart';

/// Serves a single LAN guest. Android runs all game rules and physics.
class ArcadeBrowserRoom {
  ArcadeBrowserRoom({required this.host, required this.game});

  final LocalNetworkCore host;
  final ArcadeBrowserGame game;
  final String _invite = _secret();
  final String _resume = _secret();
  final Stopwatch _clock = Stopwatch()..start();
  final _pageRequests = StreamController<bool>.broadcast();
  bool _pageRequested = false;

  bool get pageRequested => _pageRequested;
  Stream<bool> get pageRequests => _pageRequests.stream;
  HttpServer? _server;
  WebSocket? _socket;
  String? _guestId;
  StreamSubscription<NetworkMessage>? _messages;
  Timer? _joinTimeout;
  Timer? _resumeTimeout;
  Uri? _url;
  Map<String, dynamic>? _snapshot;
  var _upgrading = false;
  var _closed = false;
  var _started = false;
  var _clientJoined = false;
  var _guestExpired = false;
  var _lastMoveMs = -1000;
  var _lastStartMs = -1000;
  var _lastHand51SyncMs = -1000;

  static String _secret() {
    final random = Random.secure();
    return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
  }

  Future<Uri> start({InternetAddress? bindAddress}) async {
    if (_closed ||
        _server != null ||
        host.state.mode != LocalNetworkMode.host ||
        host.state.connectionKind != NetworkConnectionKind.local) {
      throw StateError('Start a new local Android room first.');
    }
    // A room can outlive the Wi-Fi connection it was created on.
    final ip = bindAddress ?? await LocalLanAddress.lookup();
    if (ip == null ||
        ip.type != InternetAddressType.IPv4 ||
        ip.address == '0.0.0.0' ||
        (bindAddress == null && ip.isLoopback)) {
      throw StateError('No reachable local IPv4 address.');
    }
    final server = await HttpServer.bind(ip, 0);
    if (_closed || _server != null) {
      await server.close(force: true);
      throw StateError('Room closed or already listening.');
    }
    _server = server;
    final url = Uri(
        scheme: 'http',
        host: ip.address,
        port: server.port,
        path: '/play/$_invite');
    _url = url;
    _messages = host.messages.listen(_hostMessage);
    server.listen((request) => unawaited(_handleRequest(request)),
        onError: (Object error) => unawaited(close()));
    return url;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    final url = _url;
    if (_closed || url == null || request.method != 'GET') {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    if (request.uri.path == '${url.path}/ws') {
      if (request.headers.value('origin') != url.origin ||
          !WebSocketTransformer.isUpgradeRequest(request)) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }
      if (_socket != null || _upgrading) {
        response.statusCode = HttpStatus.conflict;
        await response.close();
        return;
      }
      _upgrading = true;
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        if (_closed) {
          unawaited(socket.close());
          return;
        }
        _socket = socket;
        socket.pingInterval = const Duration(seconds: 12);
        _joinTimeout = Timer(const Duration(seconds: 7), () {
          if (identical(_socket, socket) && !_clientJoined) {
            unawaited(socket.close(WebSocketStatus.policyViolation));
            _disconnect(socket);
          }
        });
        socket.listen((Object? data) => _read(socket, data),
            onDone: () => _disconnect(socket),
            onError: (Object _) => _disconnect(socket),
            cancelOnError: true);
      } on Object {
        // A client can close between the request and protocol upgrade.
      } finally {
        _upgrading = false;
      }
      return;
    }
    final servesInvitation = request.uri.path == url.path;
    if (!servesInvitation) {
      response.statusCode = HttpStatus.notFound;
    } else {
      response.headers
        ..contentType = ContentType('text', 'html', charset: 'utf-8')
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set(
            'Content-Security-Policy',
            "default-src 'none'; script-src 'unsafe-inline'; "
                "style-src 'unsafe-inline'; connect-src ws://${url.authority}; "
                "base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
      response.write(arcadeBrowserPage(game));
    }
    await response.close();
    if (servesInvitation && !_closed && !_pageRequested) {
      _pageRequested = true;
      _pageRequests.add(true);
    }
  }

  void _read(WebSocket socket, Object? raw) {
    if (_closed ||
        !identical(_socket, socket) ||
        raw is! String ||
        raw.length > 1024) return;
    final Object? packet;
    try {
      packet = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (packet is! Map) return;
    if (packet['type'] == 'join' && !_clientJoined) {
      final name = packet['name'];
      if (name is! String || name.trim().isEmpty || name.trim().length > 32) {
        _send({'type': 'error', 'message': 'اكتب اسمًا من 1 إلى 32 حرفًا.'});
        return;
      }
      if (_guestExpired || (_started && packet['resume'] != _resume)) {
        _send({'type': 'error', 'message': 'بدأت المباراة. اطلب دعوة جديدة.'});
        return;
      }
      final existing = _guestId;
      final id = existing ?? host.attachLocalBrowserPlayer(name);
      if (id == null) {
        _send(
            {'type': 'error', 'message': 'مقعد الضيف غير متاح في هذه الغرفة.'});
        return;
      }
      _guestId = id;
      _clientJoined = true;
      _joinTimeout?.cancel();
      _resumeTimeout?.cancel();
      _resumeTimeout = null;
      if (existing != null) host.markReady(id, true);
      _lastMoveMs = _lastStartMs = _lastHand51SyncMs = -1000;
      _send({'type': 'joined', 'started': _started, 'resume': _resume});
      if (_snapshot case final state?) _send({'type': 'state', 'data': state});
      return;
    }

    final guest = _guestId;
    if (packet['type'] != 'move' ||
        !_started ||
        !_clientJoined ||
        guest == null) return;
    final move = game.control(packet['data']);
    if (move == null) return;
    final now = _clock.elapsedMilliseconds;
    if (move['action'] == 'hand51_sync') {
      // Read-only refreshes must not consume the timing slot for a card move.
      if (now - _lastHand51SyncMs < 250) return;
      _lastHand51SyncMs = now;
    } else if (move['action'] == game.startAction) {
      if (_snapshot?['running'] == true || now - _lastStartMs < 700) return;
      _lastStartMs = now;
    } else {
      if (now - _lastMoveMs < 28) return;
      _lastMoveMs = now;
    }
    host.submitLocalBrowserMove(guest, move);
  }

  void _hostMessage(NetworkMessage message) {
    if (message.senderId != host.localPlayerId) return;
    if (message.type == NetworkMessageType.startGame) {
      _started = true;
      _snapshot = null;
      if (_clientJoined) _send({'type': 'start'});
    } else if (message.type == NetworkMessageType.move &&
        game.snapshotActions.contains(message.payload['action'])) {
      _snapshot = message.payload;
      if (_clientJoined) _send({'type': 'state', 'data': _snapshot});
    } else if (message.type == NetworkMessageType.disconnect) {
      unawaited(close());
    }
  }

  void _send(Map<String, dynamic> packet) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    try {
      socket.add(jsonEncode(packet));
    } on Object {
      _disconnect(socket);
      unawaited(socket.close());
    }
  }

  void _disconnect(WebSocket socket) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    _joinTimeout?.cancel();
    _clientJoined = false;
    final player = _guestId;
    if (player == null) return;
    if (_started && !_closed) {
      host.markReady(player, false);
      _resumeTimeout ??= Timer(const Duration(seconds: 20), () {
        _resumeTimeout = null;
        _guestExpired = true;
        _releaseGuest();
      });
    } else {
      _releaseGuest();
    }
  }

  void _releaseGuest() {
    final player = _guestId;
    _guestId = null;
    if (player != null) host.detachLocalBrowserPlayer(player);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _joinTimeout?.cancel();
    _resumeTimeout?.cancel();
    _resumeTimeout = null;
    final socket = _socket;
    if (socket != null) {
      _disconnect(socket);
      unawaited(socket.close(WebSocketStatus.goingAway, 'room closed'));
    }
    _releaseGuest();
    await _messages?.cancel();
    await _server?.close(force: true);
    await _pageRequests.close();
  }
}
