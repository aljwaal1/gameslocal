import 'dart:async';

import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import 'hand51_duel.dart';

/// Adapts one duel to native LAN and Safari; browser and native commands use
/// the same parser, revision checks and hidden-information projection.
class Hand51LanSession {
  Hand51LanSession(this.network, {Hand51Duel? testDuel})
      : host = network.state.mode == LocalNetworkMode.host,
        _duel = network.state.mode == LocalNetworkMode.host
            ? testDuel ?? Hand51Duel()
            : null {
    if (host) {
      _guestId = network.state.players.where((p) => !p.isHost).firstOrNull?.id;
      _view = _duel!.view(0);
    }
    _messages = network.messages.listen(_onMessage);
    Future.microtask(() {
      if (_disposed) return;
      if (host) {
        _publishGuest();
      } else {
        sync();
        _syncTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
          if (_disposed || _view != null || timer.tick > 4) {
            timer.cancel();
          } else {
            sync();
          }
        });
      }
    });
  }

  final LocalNetworkCore network;
  final bool host;
  final Hand51Duel? _duel;
  final _updates = StreamController<Map<String, dynamic>>.broadcast();
  late final StreamSubscription<NetworkMessage> _messages;
  Timer? _syncTimer;
  String? _guestId;
  Map<String, dynamic>? _view;
  bool _disposed = false;
  Map<String, dynamic>? get view => _view;
  Stream<Map<String, dynamic>> get updates => _updates.stream;

  bool get connected => host
      ? network.state.players
          .any((p) => p.id == _guestId && !p.isHost && p.isReady)
      : network.state.status == LocalNetworkStatus.connected;

  void _setView(Map<String, dynamic> v) {
    if (_disposed) return;
    _view = v;
    _updates.add(v);
  }

  void sync() {
    if (!host && !_disposed && connected) {
      network
          .sendMove({'action': 'hand51_sync'}, senderId: network.localPlayerId);
    }
  }

  void _publishGuest([String? notice]) {
    final id = _guestId;
    if (_disposed || id == null || _duel == null) return;
    network.publishHand51GuestState(id, _duel.view(1, notice: notice));
  }

  void _onMessage(NetworkMessage m) {
    if (_disposed || m.type != NetworkMessageType.move) return;
    if (!host) {
      if (m.payload['action'] != 'hand51_state' ||
          !network.state.players.any((p) => p.isHost && p.id == m.senderId))
        return;
      final revision = m.payload['revision'];
      if (revision is! int ||
          revision < 0 ||
          revision < (_view?['revision'] as int? ?? -1)) return;
      _syncTimer?.cancel();
      _setView(m.payload);
      return;
    }
    if (m.senderId != _guestId || !connected) return;
    if (m.payload['action'] == 'hand51_sync') {
      _publishGuest();
      return;
    }
    final cmd = Hand51Command.parse(m.payload);
    if (cmd == null) return;
    final notice = _duel!.play(1, cmd.op,
        revision: cmd.revision, cards: cmd.cards, meld: cmd.meld);
    if (notice == null) _setView(_duel.view(0));
    _publishGuest(notice);
  }

  bool play(Hand51Command cmd) {
    if (_disposed || !connected) return false;
    if (!host) {
      if (Hand51Command.parse(cmd.toJson()) == null) return false;
      network.sendMove(cmd.toJson(), senderId: network.localPlayerId);
      return true;
    }
    final notice = _duel!.play(0, cmd.op,
        revision: cmd.revision, cards: cmd.cards, meld: cmd.meld);
    _setView(_duel.view(0, notice: notice));
    if (notice == null) _publishGuest();
    return true;
  }

  void dispose() {
    _disposed = true;
    _syncTimer?.cancel();
    unawaited(_messages.cancel());
    unawaited(_updates.close());
  }
}
