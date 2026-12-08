import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/design/app_theme.dart';
import 'package:gameslocal/main.dart';

void main() {
  final games = HomeScreen().games;

  test('all thirteen lobby accents are distinct and pass contrast', () {
    final accents = games.map((g) => GameCardPalette.accentFor(g.id)).toSet();
    expect(accents, hasLength(13));
    for (final accent in accents) {
      final tint = Color.alphaBlend(
        accent.withValues(alpha: .08),
        Colors.white,
      );
      final ratio =
          (tint.computeLuminance() + .05) / (accent.computeLuminance() + .05);
      expect(ratio, greaterThanOrEqualTo(4.5), reason: '$accent');
    }
  });

  testWidgets('AppBar title and icons honor dark game foreground',
      (tester) async {
    const title = Key('contrast-title');
    const action = Key('contrast-action');
    await tester.pumpWidget(MaterialApp(
      theme: AppThemeFactory.light(),
      home: Scaffold(
        appBar: AppBar(
          title: const Text('لعبة', key: title),
          backgroundColor: const Color(0xFF061321),
          foregroundColor: Colors.white,
          actions: const [Icon(Icons.speed, key: action)],
        ),
      ),
    ));
    expect(DefaultTextStyle.of(tester.element(find.byKey(title))).style.color,
        Colors.white);
    expect(
        IconTheme.of(tester.element(find.byKey(action))).color, Colors.white);
  });

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(640, 320)
  ]) {
    testWidgets('all cards remain reachable at $size in RTL 130%',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        theme: AppThemeFactory.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: Directionality(
            textDirection: TextDirection.rtl, child: HomeScreen()),
      ));
      for (final game in games) {
        final title = find.text(game.name);
        await tester.scrollUntilVisible(title, 120);
        await Scrollable.ensureVisible(tester.element(title), alignment: .5);
        await tester.pumpAndSettle();
        expect(title.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull, reason: game.name);
      }
    });
  }
}
