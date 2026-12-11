import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/name_animal_object/name_animal_object_game.dart';

class _RoundHost extends LocalNetworkCore {
  _RoundHost({this.isClient = false}) : super(gameId: 'name_animal_object');

  final bool isClient;

  final incoming = StreamController<NetworkMessage>.broadcast();
  final moves = <Map<String, dynamic>>[];

  @override
  String get localPlayerId => isClient ? 'guest' : 'host';

  @override
  LocalNetworkState get state => LocalNetworkState(
        mode: isClient ? LocalNetworkMode.client : LocalNetworkMode.host,
        status: LocalNetworkStatus.connected,
        players: const [
          LocalPlayer(id: 'host', name: 'المضيف', isHost: true),
          LocalPlayer(id: 'guest', name: 'الضيف', isHost: false),
        ],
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

    expect(host.moves.where((m) => m.containsKey('answers')), isEmpty,
        reason: 'the host must not publish its own submission before results');
    host.submit('guest', 1, 'بلال', endAll: false);
    await tester.pump();
    final revealed = host.results.single['answers'];
    expect(revealed['host']['بلاد'], 'بلجيكا');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('duplicate starts and stale stops preserve a live draft',
      (tester) async {
    final host = await open(tester);
    host.startRound(2);
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'اسم'), 'باسم');
    host.startRound(2);
    host.receive('host', {'action': 'categories_stop', 'round': 1});
    await tester.pump();
    expect(find.text('باسم'), findsOneWidget);
    expect(host.moves, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the first answer from each registered player is final',
      (tester) async {
    final host = await open(tester);
    host.startRound(1);
    await tester.pump();
    host.submit('outsider', 1, 'باسم', endAll: true);
    host.submit('guest', 1, 'باسم', endAll: false);
    host.submit('guest', 1, 'بلال', endAll: false);
    host.submit('host', 1, 'باسم', endAll: false);
    await tester.pump();
    expect(host.moves.where((m) => m['action'] == 'categories_stop'), isEmpty);
    expect(host.results.single['points'], {'host': 5, 'guest': 5});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('score voting sends JSON and applies only two distinct votes',
      (tester) async {
    final host = await open(tester);
    host.startRound(1);
    await tester.pump();
    host.submit('host', 1, 'باسم', endAll: false);
    host.submit('guest', 1, 'بلال', endAll: false);
    await tester.pump();
    await tester.tap(find.byTooltip('طلب تعديل النقاط').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '5');
    await tester.tap(find.text('إرسال للتصويت'));
    await tester.pumpAndSettle();
    final proposal = host.moves
        .singleWhere((move) => move['action'] == 'categories_score_proposal');
    expect(() => jsonEncode(proposal), returnsNormally);
    final vote = {
      'action': 'categories_score_vote',
      'proposalId': proposal['proposalId'],
      'approve': true,
    };
    host.receive('host', vote);
    host.receive('host', vote);
    host.receive('outsider', vote);
    await tester.pump();
    expect(host.moves.where((m) => m['action'] == 'categories_score_applied'),
        isEmpty);
    host.receive('guest', vote);
    await tester.pump();
    final applied = host.moves
        .singleWhere((m) => m['action'] == 'categories_score_applied');
    expect((applied['scores'] as Map).values, unorderedEquals([5, 10]));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('guest accepts only current round results from its host',
      (tester) async {
    final guest = _RoundHost(isClient: true);
    addTearDown(guest.dispose);
    await tester.pumpWidget(
        MaterialApp(home: NameAnimalObjectGameScreen(networkCore: guest)));
    guest.startRound(2);
    await tester.pump();
    final results = {
      'action': 'categories_results',
      'round': 2,
      'letter': 'ب',
      'points': {'guest': 10},
      'scores': {'guest': 10},
      'answers': {
        'guest': {'اسم': 'بلال'}
      },
    };
    guest.receive('outsider', results);
    guest.receive('host', {...results, 'round': 1});
    await tester.pump();
    expect(find.byType(TextField), findsNWidgets(5));
    guest.receive('host', results);
    await tester.pumpAndSettle();
    expect(find.text('اسم: بلال'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 640), const Size(640, 320)]) {
    testWidgets('readable results and next round fit RTL at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final host = _RoundHost();
      addTearDown(host.dispose);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child:
              Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
        home: NameAnimalObjectGameScreen(networkCore: host),
      ));
      host.startRound(1);
      await tester.pump();
      host.submit('host', 1, 'باسم', endAll: false);
      host.submit('guest', 1, 'بلال', endAll: false);
      await tester.pump();
      await tester.scrollUntilVisible(find.text('اسم: بلال'), 80);
      await tester.ensureVisible(find.text('اسم: بلال'));
      await tester.pumpAndSettle();
      expect(
          tester
              .getRect(find.byType(ListView))
              .contains(tester.getCenter(find.text('اسم: بلال'))),
          isTrue);
      final next = find.text('حرف جديد');
      expect(next.hitTestable(), findsOneWidget);
      await tester.tap(next);
      await tester.pump();
      expect(find.byType(TextField), findsNWidgets(5));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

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
