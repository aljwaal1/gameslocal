import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/checkers/checkers_game.dart';

void main() {
  testWidgets('wide arena leaves room for all eight rows', (tester) async {
    tester.view.physicalSize = const Size(640, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: CheckersGameScreen()));
    expect(tester.getSize(find.byType(GridView)).width, greaterThan(210));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a piece blocked by mandatory capture gives actionable feedback',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CheckersGameScreen()));
    final dynamic state = tester.state(find.byType(CheckersGameScreen));
    final board = state.board as List<List<Piece>>;
    for (final row in board) {
      row.fillRange(0, 8, Piece.empty);
    }
    board[5][0] = Piece.red;
    board[5][4] = Piece.redKing;
    board[4][5] = Piece.black;
    await tester.tapAt(tester.getTopLeft(find.byType(GridView)) +
        Offset(
          tester.getSize(find.byType(GridView)).width / 16,
          tester.getSize(find.byType(GridView)).height * 11 / 16,
        ));
    await tester.pump();
    expect(state.selectedRow, isNull);
    expect(find.text('الأسر إجباري • اختر الحجر المعلَّم'), findsOneWidget);
    final cells = tester.widgetList<Semantics>(find.byType(Semantics));
    expect(cells.map((x) => x.properties.label),
        contains('الصف 6، العمود 5، ملك أحمر، أسر إجباري'));
  });
}
