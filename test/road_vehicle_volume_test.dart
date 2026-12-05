import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/retro_road/road_scene_geometry.dart';
import 'package:gameslocal/games/retro_road/road_scene_painter.dart';

void main() {
  for (final size in [const ui.Size(296, 452), const ui.Size(616, 192)]) {
    testWidgets('a visible rear lamp panel sits below the deck at $size',
        (tester) async {
      await tester.runAsync(() async {
        const travel = 450.0;
        const x = .5;
        const y = RoadSceneGeometry.playerY;
        final g = RoadSceneGeometry(size, travel: travel);
        final center = g.project(x, y);
        final width = g.carSize(y).width;
        final recorder = ui.PictureRecorder();
        const RoadScenePainter(
          playerX: x,
          traffic: [],
          weather: RoadSceneWeather.day,
          travel: travel,
        ).paint(ui.Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image =
            await picture.toImage(size.width.round(), size.height.round());
        try {
          final pixels =
              (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          var reds = 0;
          for (var y = (center.dy + .24 * width).ceil();
              y < center.dy + .65 * width;
              y++) {
            for (var x = (center.dx - .56 * width).ceil();
                x < center.dx + .56 * width;
                x++) {
              final offset = (y * size.width.round() + x) * 4;
              final red = pixels.getUint8(offset);
              final green = pixels.getUint8(offset + 1);
              final blue = pixels.getUint8(offset + 2);
              if (red > 180 && red - green > 68 && red - blue > 35) reds++;
            }
          }
          expect(reds, greaterThan(8),
              reason: 'projected rear face has lit taillights in both forms');
        } finally {
          image.dispose();
          picture.dispose();
        }
      });
    });
  }
}
