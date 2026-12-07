import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/chess/chess_game.dart';

Finder square(String name) => find.byKey(ValueKey('chess-square-$name'));

Future<void> showGame(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.3)),
      child: Directionality(textDirection: TextDirection.rtl, child: child!),
    ),
    home: const ChessGameScreen(),
  ));
}

void main() {
  testWidgets('RTL keeps chess files a-to-h and exposes legal moves by voice',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await showGame(tester, const Size(320, 640));
    expect(tester.getCenter(square('a1')).dx,
        lessThan(tester.getCenter(square('h1')).dx));
    expect(tester.getCenter(square('a1')).dy,
        greaterThan(tester.getCenter(square('a8')).dy));
    await tester.tap(square('e2'));
    await tester.pump();
    expect(find.bySemanticsLabel('e2، بيدق أبيض'), findsOneWidget);
    expect(find.bySemanticsLabel('e4، خانة فارغة، نقلة متاحة'), findsOneWidget);
    await tester.tap(square('e4'));
    await tester.pump();
    expect(find.bySemanticsLabel('e4، بيدق أبيض، آخر نقلة'), findsOneWidget);
    await tester.tap(find.byTooltip('تراجع'));
    await tester.pump();
    expect(find.bySemanticsLabel('e2، بيدق أبيض'), findsOneWidget);
    expect(find.bySemanticsLabel('e4، خانة فارغة'), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('landscape devotes height to the board and keeps actions usable',
      (tester) async {
    await showGame(tester, const Size(640, 320));
    final board = tester.getRect(find.byType(GridView));
    expect(board.height, greaterThan(220));
    expect(board.bottom, lessThanOrEqualTo(320));
    await tester.drag(find.text('دور الأبيض'), const Offset(0, -70));
    await tester.pump();
    expect(find.text('دور الأبيض').hitTestable(), findsOneWidget);
    expect(tester.getRect(find.byType(GridView)), board);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('التحويل إلى لاعبين محليًا'));
    await tester.pump();
    await tester.tap(square('d2'));
    await tester.pump();
    await tester.tap(square('d4'));
    await tester.pump();
    expect(find.text('دور الأسود'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('checkmate identifies the king and deactivates board taps',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await showGame(tester, const Size(390, 844));
    await tester.tap(find.byTooltip('التحويل إلى لاعبين محليًا'));
    await tester.pump();
    for (final move in [
      ('f2', 'f3'),
      ('e7', 'e5'),
      ('g2', 'g4'),
      ('d8', 'h4')
    ]) {
      await tester.tap(square(move.$1));
      await tester.pump();
      await tester.tap(square(move.$2));
      await tester.pump();
    }
    expect(find.text('كش مات — فاز الأسود'), findsOneWidget);
    expect(find.bySemanticsLabel('e1، ملك أبيض، الملك في كش'), findsOneWidget);
    await tester.tap(square('e1'));
    await tester.pump();
    expect(find.text('نقلة 4'), findsOneWidget);
    expect(find.text('اختر خانة مضيئة'), findsNothing);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}
