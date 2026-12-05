import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/xo/xo_game.dart';

const _delay = Duration(milliseconds: 450);

Finder _cell(int square) => find
    .descendant(of: find.byType(GridView), matching: find.byType(InkWell))
    .at(square);

Finder _marks(String mark) =>
    find.descendant(of: find.byType(GridView), matching: find.text(mark));

Future<void> _play(WidgetTester tester, int index) async {
  await tester.tap(_cell(index));
  await tester.pump();
}

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: XoGameScreen()));
}

void main() {
  testWidgets('a new XO round earns a fresh robot delay', (tester) async {
    await _open(tester);
    await _play(tester, 0);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('جولة جديدة'));
    await tester.pump();
    expect(_marks('X'), findsNothing);
    await _play(tester, 1);
    await tester.pump(const Duration(milliseconds: 151));
    expect(_marks('O'), findsNothing);
    await tester.pump(const Duration(milliseconds: 299));
    expect(_marks('O'), findsOneWidget);
    expect(_marks('X'), findsOneWidget);
  });

  testWidgets('switching to a friend cancels the last robot reply',
      (tester) async {
    await _open(tester);
    await _play(tester, 0);
    await tester.tap(find.text('ضد صديق'));
    await tester.pump();
    await _play(tester, 1);
    await tester.pump(_delay);
    expect(_marks('O'), findsNothing);
    await _play(tester, 4);
    expect(_marks('O'), findsOneWidget);
  });

  testWidgets('leaving XO cancels the pending robot timer', (tester) async {
    await _open(tester);
    await _play(tester, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 640), const Size(640, 320)]) {
    testWidgets(
        'local XO wins once and resets at ${size.width} × ${size.height}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.3)),
          child: child!,
        ),
        home: const XoGameScreen(),
      ));
      await tester.tap(find.text('ضد صديق'));
      await tester.pump();
      for (final index in [0, 3, 1, 4, 2]) {
        await _play(tester, index);
      }
      expect(tester.takeException(), isNull);
      expect(find.text('فاز X'), findsOneWidget);
      expect(_marks('X'), findsNWidgets(3));
      await _play(tester, 8);
      expect(_marks('O'), findsNWidgets(2));
      await tester.tap(find.byTooltip('جولة جديدة'));
      await tester.pump();
      expect(_marks('X'), findsNothing);
      expect(_marks('O'), findsNothing);
      expect(find.text('دور X'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
    });
  }
}
