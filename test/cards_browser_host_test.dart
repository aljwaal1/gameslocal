import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/cards/cards_game.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BrowserHost extends LocalNetworkCore {
  _BrowserHost() : super(gameId: 'cards');

  final wire = StreamController<NetworkMessage>.broadcast();
  final native = <Map<String, dynamic>>[];
  final browser = <Map<String, dynamic>>[];

  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: LocalNetworkMode.host,
        status: LocalNetworkStatus.connected,
        players: const [
          LocalPlayer(id: 'host', name: 'المضيف', isHost: true),
          LocalPlayer(id: 'browser', name: 'الضيف', isHost: false),
        ],
      );

  @override
  Stream<NetworkMessage> get messages => wire.stream;

  @override
  bool get hasLocalBrowserGuest => true;

  @override
  bool isLocalBrowserPlayer(String id) => id == 'browser';

  @override
  void publishLocalBrowserState(Map<String, dynamic> payload) =>
      browser.add(payload);

  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) =>
      native.add(payload);

  void play(Object face, int revision, {String sender = 'browser'}) {
    final card = face as Map<String, String>;
    wire.add(
      NetworkMessage(
        type: NetworkMessageType.move,
        gameId: gameId,
        senderId: sender,
        payload: {
          'game': 'cards',
          'action': 'browser_cards_play',
          ...card,
          'revision': revision,
        },
      ),
    );
  }

  @override
  void dispose() {
    unawaited(wire.close());
    super.dispose();
  }
}

List<Map<String, String>> _faces(Iterable<PlayingCardModel> cards) =>
    cards.map((e) => {'rank': e.rank, 'suit': e.suit}).toList();

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'sound_enabled': false,
      'vibration_enabled': false,
    });
    await AppSettingsController.instance.load();
  });

  testWidgets('browser Sarraqa follows native deals, turns and scoring', (
    tester,
  ) async {
    final host = _BrowserHost();
    addTearDown(host.dispose);
    await tester.pumpWidget(
      MaterialApp(home: CardsGameScreen(networkCore: host)),
    );
    final dynamic game = tester.state(find.byType(CardsGameScreen));
    Map<String, dynamic> current() => host.browser.last;
    int rev() => current()['revision'] as int;
    void verifyView() {
      expect(current().keys.toSet(), {
        'action',
        'revision',
        'hand',
        'table',
        'lastCapture',
        'lastCaptureByGuest',
        'opponentCount',
        'opponentScore',
        'guestScore',
        'guestTurn',
        'roundFinished',
      });
      expect(current()['action'], 'browser_cards_state');
      final hostHand = _faces(game.playerHand);
      final guestHand = _faces(game.botHand);
      String identity(Map<String, String> face) =>
          "${face['rank']}${face['suit']}";
      expect(current()['hand'], guestHand);
      expect(
          hostHand
              .map(identity)
              .toSet()
              .intersection(guestHand.map(identity).toSet()),
          isEmpty);
      expect(host.native, isEmpty,
          reason: 'do not send the deterministic native seed to Safari');
      expect(current()['table'], _faces(game.table));
      expect(current()['opponentCount'], game.playerHand.length);
      expect(current()['opponentScore'], game.playerScore);
      expect(current()['guestScore'], game.botScore);
    }

    expect(host.browser, hasLength(1));
    expect(rev(), 1);
    expect(current()['guestTurn'], false);
    expect(current()['lastCapture'], isNull);
    verifyView();
    host.play((current()['hand'] as List).first, rev());
    await tester.pump();
    expect(rev(), 1);

    await tester.tap(find.byKey(const ValueKey('playing-hand-0')));
    await tester.pump();
    expect(current()['guestTurn'], true);
    final exact = (current()['hand'] as List).first;
    final browserRev = rev();
    host.play(exact, browserRev, sender: 'native-imposter');
    host.play({'rank': 'A'}, browserRev);
    host.play(exact, browserRev - 1);
    await tester.pump();
    expect(rev(), browserRev);
    host.play(exact, browserRev);
    host.play(exact, browserRev);
    await tester.pump();
    expect(rev(), browserRev + 1);
    expect(game.botHand, hasLength(3));

    // Finish the original, unmodified Dart rules and confirm fresh snapshots
    // across re-deals, every score change and final leftover scoring.
    bool dealtAgain = false;
    bool captured = false;
    for (var move = 0; move < 46 && !game.roundFinished; move++) {
      if (game.playerTurn as bool) {
        await tester.tap(find.byKey(const ValueKey('playing-hand-0')));
      } else {
        host.play((current()['hand'] as List).first, rev());
      }
      await tester.pump();
      verifyView();
      dealtAgain |= move > 3 && (current()['hand'] as List).length == 4;
      captured |= current()['lastCapture'] != null;
    }
    expect(dealtAgain, true);
    expect(captured, true);
    expect(current()['roundFinished'], true);
    expect(current()['guestTurn'], false);
    expect(host.native, isEmpty); // no native deterministic seed or guest hand
    final finalRev = rev();
    await tester.tap(find.byTooltip('تصفير المباراة'));
    await tester.pump();
    verifyView();
    expect(rev(), finalRev + 1);
    expect(current()['guestScore'], 0);
    expect(current()['opponentScore'], 0);
    expect(current()['roundFinished'], false);
  });
}
