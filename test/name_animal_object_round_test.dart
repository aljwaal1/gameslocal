import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/name_animal_object/name_animal_object_game.dart';

class _RoundHost extends LocalNetworkCore {
  _RoundHost() : super(gameId: 'name_animal_object');

  final incoming = StreamController<NetworkMessage>.broadcast();
  final moves = <Map<String, dynamic>>[];

  @override
  String get localPlayerId => 'host';

  @override
  LocalNetworkState get state => const LocalNetworkState(
        mode: LocalNetworkMode.host,
        status: LocalNetworkStatus.connected,
        players: [],
      );

  @override
  Stream<NetworkMessage> get messages => incoming.stream;

  @override
  void sendMove(Map<String, dynamic> payload, {required String senderId}) {
    moves.add(payload);
  }

  void receive(String senderId, Map<String, dynamic> payload) {
    incoming.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: gameId,
      senderId: senderId,
      payload: payload,
    ));
  }

  void startRound(int round) => receive('host', {
        'action': 'categories_round_start',
        'round': round,
        'letter': 'ب',
        'seconds': 60,
        'players': [
          {'id': 'host', 'name': 'المضيف'},
          {'id': 'guest', 'name': 'الضيف'},
        ],
      });

  void submit(String id, int round, String answer, {required bool endAll}) =>
      receive(id, {
        'action': 'categories_submit',
        'round': round,
        'playerName': id == localPlayerId ? 'المضيف' : 'الضيف',
        'answers': {'اسم': answer},
        'endAll': endAll,
      });

  List<Map<String, dynamic>> get results =>
      moves.where((move) => move['action'] == 'categories_results').toList();

  @override
  void dispose() {
    incoming.close();
    super.dispose();
  }
}

void main() {
  setUp(() {
    final settings = AppSettingsController.instance;
    final sound = settings.soundEnabled;
    final vibration = settings.vibrationEnabled;
    settings.soundEnabled = false;
    settings.vibrationEnabled = false;
    addTearDown(() {
      settings.soundEnabled = sound;
      settings.vibrationEnabled = vibration;
    });
  });

  Future<_RoundHost> open(WidgetTester tester) async {
    final host = _RoundHost();
    addTearDown(host.dispose);
    await tester.pumpWidget(
        MaterialApp(home: NameAnimalObjectGameScreen(networkCore: host)));
    return host;
  }

  testWidgets('a completed round cannot time out the next round',
      (tester) async {
    final host = await open(tester);
    host.startRound(1);
    await tester.pump();

    host.submit('guest', 1, 'باسم', endAll: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(host.results, isEmpty);
    host.submit('host', 1, 'باسم', endAll: false);
    await tester.pump();
    expect(host.results.single['points'], {'host': 5, 'guest': 5});

    host.startRound(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));

    expect(host.results.map((result) => result['round']), [1]);
    expect(find.text('إنهاء الجولة للجميع'), findsOneWidget);

    host.submit('host', 2, 'باسم', endAll: false);
    host.submit('guest', 2, 'بلال', endAll: false);
    await tester.pump();
    expect(host.results.last['points'], {'host': 10, 'guest': 10});
    expect(host.results.last['scores'], {'host': 15, 'guest': 15});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('grace period still scores once when another player is late',
      (tester) async {
    final host = await open(tester);
    host.startRound(1);
    await tester.pump();
    host.submit('guest', 1, 'باسم', endAll: true);
    await tester.pump();

    await tester.pump(const Duration(milliseconds: 899));
    expect(host.results, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(host.results.single['points'], {'host': 0, 'guest': 10});
    host.submit('host', 1, 'بلال', endAll: false);
    await tester.pump();
    expect(host.results, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the answer form fits a regular phone without scrolling',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final host = await open(tester);
    host.startRound(1);
    await tester.pump();

    final form = find.ancestor(
        of: find.byType(TextField).first, matching: find.byType(Scrollable));
    expect(form, findsOneWidget);
    expect(tester.state<ScrollableState>(form).position.maxScrollExtent, 0);
    expect(find.text('إنهاء الجولة للجميع').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the answer form scrolls above a keyboard on a small device',
      (tester) async {
    tester.view.physicalSize = const Size(320, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    final host = await open(tester);
    host.startRound(1);
    await tester.pump();
    await tester.tap(find.byType(TextField).first);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pump();

    expect(tester.takeException(), isNull);
    final finalField = find.widgetWithText(TextField, 'بلاد');
    await tester.ensureVisible(finalField);
    await tester.enterText(finalField, 'بلجيكا');
    final button = find.text('إنهاء الجولة للجميع');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();

    final submission = host.moves
        .firstWhere((message) => message['action'] == 'categories_submit');
    expect(submission['answers']['بلاد'], 'بلجيكا');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing the game cancels the grace period', (tester) async {
    final host = await open(tester);
    host.startRound(1);
    await tester.pump();
    host.submit('guest', 1, 'باسم', endAll: true);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 900));

    expect(tester.takeException(), isNull);
    expect(host.results, isEmpty);
  });
}
