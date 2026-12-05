import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/cards/cards_game.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Peer extends LocalNetworkCore {
  _Peer(this.id) : super(gameId: 'cards');

  final String id;
  final wire = StreamController<NetworkMessage>.broadcast();
  final sent = <Map<String, dynamic>>[];
  late _Peer other;

  @override
  String get localPlayerId => id;

  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: id == 'host' ? LocalNetworkMode.host : LocalNetworkMode.client,
        status: LocalNetworkStatus.connected,
        players: const [
          LocalPlayer(id: 'host', name: 'المضيف', isHost: true),
          LocalPlayer(id: 'guest', name: 'الضيف', isHost: false),
        ],
      );

  @override
  Stream<NetworkMessage> get messages => wire.stream;

  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {
    sent.add(payload);
    other.wire.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: gameId,
      senderId: senderId,
      payload: payload,
    ));
  }

  @override
  void dispose() {
    unawaited(wire.close());
    super.dispose();
  }
}

List<String> _cards(dynamic value) =>
    (value as Iterable).map((card) => '${card.rank}${card.suit}').toList();

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(
        {'sound_enabled': false, 'vibration_enabled': false});
    await AppSettingsController.instance.load();
  });

  testWidgets('Sarraqa publishes the common deal before either peer plays',
      (tester) async {
    final host = _Peer('host');
    final guest = _Peer('guest');
    host.other = guest;
    guest.other = host;
    addTearDown(host.dispose);
    addTearDown(guest.dispose);

    const hostKey = ValueKey('cards-host');
    const guestKey = ValueKey('cards-guest');
    Widget screens({required bool withGuest}) => MaterialApp(
          home: Row(children: [
            Expanded(child: CardsGameScreen(key: hostKey, networkCore: host)),
            Expanded(
              child: withGuest
                  ? CardsGameScreen(key: guestKey, networkCore: guest)
                  : const SizedBox.shrink(),
            ),
          ]),
        );
    Finder handCard(Key key) => find.descendant(
          of: find.byKey(key),
          matching: find.byKey(const ValueKey('playing-hand-0')),
        );

    await tester.pumpWidget(screens(withGuest: false));
    final dynamic hostGame = tester.state(find.byKey(hostKey));
    await tester.pump(const Duration(milliseconds: 260));
    // The host's seed is announced once at startup, but this guest opens
    // afterwards. Before it can ask for the seed neither end should play.
    await tester.tap(handCard(hostKey));
    await tester.pump();
    await tester.pumpWidget(screens(withGuest: true));
    final dynamic guestGame = tester.state(find.byKey(guestKey));
    expect(handCard(guestKey), findsNothing);
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pump();

    expect(_cards(hostGame.playerHand), _cards(guestGame.playerHand));
    expect(_cards(hostGame.botHand), _cards(guestGame.botHand));
    expect(_cards(hostGame.table), _cards(guestGame.table));
    expect(host.sent.where((move) => move['action'] == 'play'), isEmpty);

    await tester.tap(handCard(hostKey));
    await tester.pump();
    expect(host.sent.map((move) => move['action']),
        ['start', 'start', 'start', 'play']);
    expect(_cards(hostGame.playerHand), _cards(guestGame.playerHand));
    expect(_cards(hostGame.playerHand), hasLength(3));
    expect(_cards(hostGame.table), _cards(guestGame.table));

    await tester.tap(handCard(guestKey));
    await tester.pump();
    expect(_cards(hostGame.botHand), _cards(guestGame.botHand));
    expect(_cards(hostGame.botHand), hasLength(3));
    expect(_cards(hostGame.table), _cards(guestGame.table));

    // An ordinary duplicate startup packet must not rewind the active deal.
    host.sendMove(host.sent.first, senderId: 'host');
    await tester.pump();
    expect(_cards(hostGame.playerHand), _cards(guestGame.playerHand));
    expect(_cards(hostGame.botHand), _cards(guestGame.botHand));
    expect(_cards(hostGame.table), _cards(guestGame.table));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('guest confirms the deal if its first request preceded the host',
      (tester) async {
    final host = _Peer('host');
    final guest = _Peer('guest');
    host.other = guest;
    guest.other = host;
    addTearDown(host.dispose);
    addTearDown(guest.dispose);
    const hostKey = ValueKey('guest-first-host');
    const guestKey = ValueKey('guest-first-guest');
    Widget screens({required bool withHost}) => MaterialApp(
          home: Row(children: [
            Expanded(
              child: withHost
                  ? CardsGameScreen(key: hostKey, networkCore: host)
                  : const SizedBox.shrink(),
            ),
            Expanded(child: CardsGameScreen(key: guestKey, networkCore: guest)),
          ]),
        );
    await tester.pumpWidget(screens(withHost: false));
    await tester.pump(const Duration(milliseconds: 310));
    expect(guest.sent.map((move) => move['action']), ['stateRequest']);

    await tester.pumpWidget(screens(withHost: true));
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pump();
    final hostHand = find.descendant(
      of: find.byKey(hostKey),
      matching: find.byType(PlayingCardHand),
    );
    expect(tester.widget<PlayingCardHand>(hostHand).enabled, isTrue);
    final target = find.descendant(
      of: hostHand,
      matching: find.byKey(const ValueKey('playing-hand-0')),
    );
    await tester.tap(target);
    await tester.pump();
    final dynamic hostGame = tester.state(find.byKey(hostKey));
    final dynamic guestGame = tester.state(find.byKey(guestKey));
    expect(_cards(hostGame.playerHand), _cards(guestGame.playerHand));
    expect(_cards(hostGame.playerHand), hasLength(3));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
