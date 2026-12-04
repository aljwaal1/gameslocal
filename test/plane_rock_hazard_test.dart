import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/fuel_plane/plane_scene_geometry.dart';
import 'package:gameslocal/games/fuel_plane/plane_scene_painter.dart';
import 'package:gameslocal/games/fuel_plane/plane_stage_scenery.dart';

void main() {
  for (final size in [const ui.Size(296, 446), const ui.Size(446, 248)]) {
    testWidgets('canyon rock is visible and centered on its hitbox at $size',
        (tester) async {
      const x = .55;
      const y = .4;
      final scene = PlaneSceneGeometry(size);
      final center = scene.project(x, y);
      final radius = (scene.aircraftSize(y).width * .57).ceil();
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        PlaneScenePainter(
          localX: .5,
          localAlive: false,
          scenery: PlaneStageScenery.canyon,
          distance: 120,
          obstacles: const [PlaneObstacle(x, y, .066, PlaneObstacleKind.ship)],
          projectiles: const [],
        ).paint(ui.Canvas(recorder), size);
        final picture = recorder.endRecording();
        final width = size.width.toInt();
        final image = await picture.toImage(width, size.height.toInt());
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          var rockPixels = 0;
          var rimPixels = 0;
          final middle = (center.dy.round() * width + center.dx.round()) * 4;
          expect(bytes.getUint8(middle), inInclusiveRange(130, 205),
              reason: 'the neutral stone is at the collision center');
          for (var dy = -radius; dy <= radius; dy++) {
            for (var dx = -radius; dx <= radius; dx++) {
              final index =
                  ((center.dy.round() + dy) * width + center.dx.round() + dx) *
                      4;
              final red = bytes.getUint8(index);
              final green = bytes.getUint8(index + 1);
              final blue = bytes.getUint8(index + 2);
              if (red >= 130 &&
                  red < 210 &&
                  red - blue >= 6 &&
                  red - blue < 42) {
                rockPixels++;
              }
              if (red >= 210 &&
                  green >= 160 &&
                  blue >= 115 &&
                  red - blue > 45) {
                rimPixels++;
              }
            }
          }
          expect(rockPixels, greaterThan(40), reason: 'neutral rock facets');
          expect(rimPixels, greaterThan(10), reason: 'contrasting rock rim');
        } finally {
          image.dispose();
          picture.dispose();
        }
      });
    });
  }
}
