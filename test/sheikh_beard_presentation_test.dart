import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/games/line_games/line_games.dart';

void main() {
  for (final size in [const Size(320, 640), const Size(640, 320)]) {
    testWidgets('Beard keeps the full board and taps usable at $size in RTL',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = AppSettingsController.instance;
      final sound = settings.soundEnabled;
      final vibration = settings.vibrationEnabled;
      settings.soundEnabled = false;
      settings.vibrationEnabled = false;
      addTearDown(() {
        settings.soundEnabled = sound;
        settings.vibrationEnabled = vibration;
      });
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.3)),
          child:
              Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
        home: const LineGameScreen(kind: LineGameKind.sheikhBeard),
      ));
      final board = find
          .byWidgetPredicate(
            (widget) => widget is CustomPaint && widget.painter != null,
          )
          .last;
      final rect = tester.getRect(board);
      expect(rect.height, greaterThan(size.width > size.height ? 215 : 290));
      expect(rect.bottom, lessThanOrEqualTo(size.height));

      final first = find.bySemanticsLabel('نقطة 1، صف 1، متاحة');
      expect(first, findsOneWidget);
      final point = rect.topLeft + const Offset(350, 65) * (rect.width / 700);
      final press = await tester.startGesture(point);
      await tester.pump();
      await press.cancel();
      await tester.pump();
      expect(first, findsOneWidget);
      await tester.tapAt(point);
      await tester.pump();
      expect(find.bySemanticsLabel('نقطة 1، صف 1، أنت'), findsOneWidget);
      expect(find.textContaining('دورك'), findsNothing);
      await tester.pump(const Duration(milliseconds: 530));
      expect(find.textContaining('دورك'), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }
}
