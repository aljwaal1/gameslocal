import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/network/local_network_core.dart';
import 'package:gameslocal/core/network/network_message.dart';
import 'package:gameslocal/games/xo/xo_game.dart';

class _Guest extends LocalNetworkCore {
  _Guest() : super(gameId: 'xo');
  final incoming = StreamController<NetworkMessage>.broadcast();
  @override
  Stream<NetworkMessage> get messages => incoming.stream;
  @override
  LocalNetworkState get state => const LocalNetworkState(
        mode: LocalNetworkMode.client,
        status: LocalNetworkStatus.connected,
        players: [],
      );
  void update(List<String> cells,
      {required bool xTurn, List<int> win = const []}) {
    incoming.add(NetworkMessage(
      type: NetworkMessageType.move,
      gameId: gameId,
      senderId: 'host',
      payload: {
        'action': 'xo_state',
        'cells': cells,
        'xTurn': xTurn,
        'message': 'أنت X - دورك',
        'winLine': win,
        'finished': win.isNotEmpty
      },
    ));
  }

  @override
  void dispose() {
    unawaited(incoming.close());
    super.dispose();
  }
}

Finder cell(int index) => find
    .descendant(of: find.byType(GridView), matching: find.byType(InkWell))
    .at(index);

void main() {
  testWidgets('pressing the mode already selected keeps the current round',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: XoGameScreen()));
    await tester.tap(find.text('ضد صديق'));
    await tester.pump();
    await tester.tap(cell(0));
    await tester.pump();
    await tester.tap(find.text('ضد صديق'));
    await tester.pump();
    expect(find.descendant(of: find.byType(GridView), matching: find.text('X')),
        findsOneWidget);
    expect(find.text('دور O'), findsOneWidget);
  });

  testWidgets('the network guest reads the turn from their own perspective',
      (tester) async {
    final guest = _Guest();
    addTearDown(guest.dispose);
    await tester
        .pumpWidget(MaterialApp(home: XoGameScreen(networkCore: guest)));
    guest.update([
      'empty',
      'empty',
      'empty',
      'empty',
      'x',
      'empty',
      'empty',
      'empty',
      'empty'
    ], xTurn: false);
    await tester.pump();
    expect(find.text('أنت O - دورك'), findsOneWidget);
    expect(find.text('أنت X - دورك'), findsNothing);
    guest.update(List.filled(9, 'empty'), xTurn: true);
    await tester.pump();
    expect(find.text('أنت O - بانتظار دور X'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('RTL win stroke is over the real winning column', (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Directionality(
      textDirection: TextDirection.rtl,
      child: XoGameScreen(),
    )));
    await tester.tap(find.text('ضد صديق'));
    await tester.pump();
    for (final index in [0, 1, 3, 4, 6]) {
      await tester.tap(cell(index));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 450));
    final paint = find.byWidgetPredicate((widget) =>
        widget is CustomPaint &&
        widget.painter.runtimeType.toString() == '_XoWinLinePainter');
    final widget = tester.widget<CustomPaint>(paint);
    final area = tester.getTopLeft(paint);
    final center = tester.getCenter(cell(3)) - area;
    final opposite = tester.getCenter(cell(5)) - area;
    final size = tester.getSize(paint);
    final pixels = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      widget.painter!.paint(Canvas(recorder), size);
      final picture = recorder.endRecording();
      final img = await picture.toImage(size.width.ceil(), size.height.ceil());
      final bytes = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      int alpha(Offset p) =>
          bytes.getUint8((p.dy.round() * img.width + p.dx.round()) * 4 + 3);
      final result = (alpha(center), alpha(opposite));
      img.dispose();
      picture.dispose();
      return result;
    });
    expect(pixels, isNotNull);
    expect(pixels!.$1, greaterThan(140));
    expect(pixels.$2, 0);
  });
}
