import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/app_settings.dart';
import 'package:gameslocal/main.dart';
import 'package:gameslocal/settings/settings_screen.dart';

void main() {
  testWidgets(
      'difficulty choices remain readable and tappable at 320px RTL with 200% text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    AppSettingsController.instance.soundEnabled = false;
    addTearDown(() => AppSettingsController.instance.soundEnabled = true);
    await tester.pumpWidget(const GamesLocalApp());
    await tester.tap(find.byTooltip('الإعدادات'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final (label, difficulty) in [
      ('صعب', BotDifficulty.hard),
      ('متوسط', BotDifficulty.normal),
      ('سهل', BotDifficulty.easy),
    ]) {
      final option = find.text(label);
      await tester.scrollUntilVisible(option, 70,
          scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(option);
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(320));
      await tester.tap(option);
      expect(AppSettingsController.instance.botDifficulty, difficulty);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    AppSettingsController.instance.setBotDifficultyForAll(BotDifficulty.easy);
  });
}
