import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/checkers/checkers_game.dart';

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

  Future<dynamic> open(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: CheckersGameScreen()));
    return tester.state(find.byType(CheckersGameScreen));
  }

  List<Piece> pieces(dynamic state) =>
      (state.board as List<List<Piece>>).expand((row) => row).toList();

  Future<void> tapCell(WidgetTester tester, int row, int col) async {
    final rect = tester.getRect(find.byType(GridView));
    await tester.tapAt(rect.topLeft +
        Offset((col + .5) * rect.width / 8, (row + .5) * rect.height / 8));
    await tester.pump();
  }

  testWidgets('a reset during thinking cannot move a piece on the new board',
      (tester) async {
    final state = await open(tester);
    final initial = pieces(state);
    await tapCell(tester, 5, 0);
    await tapCell(tester, 4, 1);
    expect(find.text('الكمبيوتر يفكر...'), findsOneWidget);
    await tester.tap(find.byTooltip('إعادة المباراة'));
    await tester.pump(const Duration(milliseconds: 551));

    expect(pieces(state), initial);
    expect(find.text('أنت الأحمر - دورك'), findsOneWidget);
  });

  testWidgets('switching to two players cancels the old robot turn',
      (tester) async {
    final state = await open(tester);
    final initial = pieces(state);
    await tapCell(tester, 5, 0);
    await tapCell(tester, 4, 1);
    expect(state.botThinking, isTrue);
    await tester.tap(find.text('لاعب ضد لاعب'));
    await tester.pump(const Duration(milliseconds: 551));

    expect(pieces(state), initial);
    expect(find.text('دور الأحمر'), findsOneWidget);
  });

  testWidgets('reset between robot captures prevents the stale second jump',
      (tester) async {
    final state = await open(tester);
    final initial = pieces(state);
    final board = state.board as List<List<Piece>>;
    for (final row in board) {
      row.fillRange(0, 8, Piece.empty);
    }
    board[1][0] = Piece.black;
    board[2][1] = Piece.red;
    board[4][3] = Piece.red;
    board[7][0] = Piece.redKing;
    await tapCell(tester, 7, 0);
    await tapCell(tester, 6, 1);
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.text('الكمبيوتر يكمل الأكل...'), findsOneWidget);
    expect(board[3][2], Piece.black);
    expect(board[4][3], Piece.red);

    await tester.tap(find.byTooltip('إعادة المباراة'));
    await tester.pump(const Duration(milliseconds: 351));
    expect(pieces(state), initial);
    expect(find.text('أنت الأحمر - دورك'), findsOneWidget);
  });

  testWidgets('an uninterrupted robot turn still moves exactly once',
      (tester) async {
    final state = await open(tester);
    final initial = pieces(state);
    await tapCell(tester, 5, 0);
    await tapCell(tester, 4, 1);
    final afterRed = pieces(state);
    expect(afterRed, isNot(initial));
    await tester.pump(const Duration(milliseconds: 549));
    expect(pieces(state), afterRed);
    await tester.pump(const Duration(milliseconds: 1));
    expect(pieces(state), isNot(afterRed));
    expect(state.blackPieceCount, 16);
    expect(find.text('أنت الأحمر - دورك'), findsOneWidget);
    final afterBlack = pieces(state);
    await tester.pump(const Duration(milliseconds: 600));
    expect(pieces(state), afterBlack);
  });
}
