import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/cards/card_suit_glyph.dart';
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

String? _renderedFace(WidgetTester tester, Finder badge) {
  final ranks = find.descendant(of: badge, matching: find.byType(Text));
  final suits =
      find.descendant(of: badge, matching: find.byType(CardSuitGlyph));
  final rank = tester.widgetList<Text>(ranks).singleOrNull;
  final suit = tester.widgetList<CardSuitGlyph>(suits).singleOrNull;
  return rank == null || suit == null ? null : '${rank.data}${suit.suit}';
}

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
  testWidgets('Sarraqa shows the same last capture to both peers at 320px', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final host = _Peer('host');
    final guest = _Peer('guest');
    host.other = guest;
    guest.other = host;
    addTearDown(host.dispose);
    addTearDown(guest.dispose);
    const hostKey = ValueKey('capture-host');
    const guestKey = ValueKey('capture-guest');
    Finder on(Key screen, Key element) =>
        find.descendant(of: find.byKey(screen), matching: find.byKey(element));
    Finder badge(Key screen) =>
        on(screen, const ValueKey('cards-last-capture-face'));
    String? face(Key screen) => _renderedFace(tester, badge(screen));

    Widget compactScreens() => MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: Row(
                  children: [
                    Expanded(
                      child: CardsGameScreen(key: hostKey, networkCore: host),
                    ),
                    Expanded(
                      child: CardsGameScreen(key: guestKey, networkCore: guest),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    await tester.pumpWidget(compactScreens());
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump();
    expect(badge(hostKey), findsNothing);
    expect(badge(guestKey), findsNothing);

    const hostSeven = PlayingCardModel(rank: '7', suit: '♥');
    const floorSeven = PlayingCardModel(rank: '7', suit: '♦');
    const hostEight = PlayingCardModel(rank: '8', suit: '♥');
    const guestTwo = PlayingCardModel(rank: '2', suit: '♠');
    const guestJack = PlayingCardModel(rank: 'J', suit: '♣');
    for (final screen in [hostKey, guestKey]) {
      final dynamic state = tester.state(find.byKey(screen));
      state.playerHand = <PlayingCardModel>[hostSeven, hostEight];
      state.botHand = <PlayingCardModel>[guestTwo, guestJack];
      state.table = <PlayingCardModel>[floorSeven];
      state.playerScore = 31;
      state.botScore = 24;
    }
    await tester.pumpWidget(compactScreens());
    Finder ownScore(Key screen) => find
        .ancestor(
          of: find.descendant(
              of: find.byKey(screen), matching: find.text('نقاطك')),
          matching: find.byType(Column),
        )
        .first;
    expect(find.descendant(of: ownScore(hostKey), matching: find.text('31')),
        findsOneWidget);
    expect(find.descendant(of: ownScore(guestKey), matching: find.text('24')),
        findsOneWidget);
    expect(find.text('المستوى'), findsNothing);

    Future<void> tapCard(Key screen) async {
      await tester.tap(on(screen, const ValueKey('playing-hand-0')));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    await tapCard(hostKey);
    expect(face(hostKey), '7♥');
    expect(face(guestKey), '7♥');

    await tapCard(guestKey); // Discarding must not change the last capture.
    expect(face(hostKey), '7♥');
    expect(face(guestKey), '7♥');
    await tapCard(hostKey); // Another discard.
    await tapCard(guestKey); // Jack picks up the exposed floor.
    expect(face(hostKey), 'J♣');
    expect(face(guestKey), 'J♣');

    final reset = find.descendant(
      of: find.byKey(hostKey),
      matching: find.byTooltip('تصفير المباراة'),
    );
    await tester.tap(reset);
    await tester.pump();
    await tester.pump();
    expect(badge(hostKey), findsNothing);
    expect(badge(guestKey), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('solo shows your capture and then the bot’s stolen card',
      (tester) async {
    // At normal difficulty bot selection sometimes skips a steal. Set
    // difficulty explicitly for the scenario, without bypassing the timer.
    final settings = AppSettingsController.instance;
    settings.setBotDifficultyFor('cards', BotDifficulty.hard);
    await tester.pumpWidget(const MaterialApp(home: CardsGameScreen()));
    final dynamic state = tester.state(find.byType(CardsGameScreen));
    const capture = PlayingCardModel(rank: '7', suit: '♥');
    const floor = PlayingCardModel(rank: '7', suit: '♦');
    const steal = PlayingCardModel(rank: '7', suit: '♣');
    state.playerHand = <PlayingCardModel>[
      capture,
      const PlayingCardModel(rank: 'K', suit: '♦'),
    ];
    state.botHand = <PlayingCardModel>[steal];
    state.table = <PlayingCardModel>[floor];
    state.checkRoundEnd();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playing-hand-0')));
    await tester.pump();
    final face = find.byKey(const ValueKey('cards-last-capture-face'));
    expect(_renderedFace(tester, face), '7♥');
    await tester.pump(const Duration(milliseconds: 550));
    expect(_renderedFace(tester, face), '7♣');
    expect(state.botPile, [steal, capture, floor]);
    expect(state.playerPile, isEmpty);
  });
}
