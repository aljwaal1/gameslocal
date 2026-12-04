import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/football/penalty_actor_painter.dart';
import 'package:gameslocal/games/football/penalty_arena_art.dart';
import 'package:gameslocal/games/football/penalty_scene_geometry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rear net recedes, goal is under half the pitch, and turf widens', () {
    for (final size in [
      const Size(320, 640),
      const Size(390, 844),
      const Size(640, 320),
      const Size(320, 180)
    ]) {
      final goal = PenaltySceneGeometry.goalFor(size);
      final scene = PenaltySceneGeometry(size, goal);
      final rear = scene.netBack;
      final lineDepth =
          (scene.goalLine - scene.pitchBack) / (size.height - scene.pitchBack);
      final pitchWidth =
          scene.turf(1, lineDepth).dx - scene.turf(-1, lineDepth).dx;
      expect(goal.width, lessThan(pitchWidth / 2));
      expect(goal.width / goal.height, closeTo(2.35, .001));
      expect(rear.bottom, lessThan(goal.bottom));
      expect(rear.left, greaterThan(goal.left));
      expect(rear.right, lessThan(goal.right));
      expect(scene.turf(1, 1).dx, greaterThan(scene.turf(1, lineDepth).dx));
      expect(scene.keeperGround, greaterThan(goal.bottom));
    }
  });

  test(
    'center crop preserves the real stadium aspect ratio and safe bounds',
    () {
      const source = Size(1080, 608);
      for (final size in [
        const Size(320, 220),
        const Size(390, 345),
        const Size(640, 155),
      ]) {
        final crop = PenaltyArenaArt.backdropSource(source, size);
        expect(crop.size.aspectRatio, closeTo(size.aspectRatio, .001));
        expect(crop.left, greaterThanOrEqualTo(0));
        expect(crop.top, greaterThanOrEqualTo(0));
        expect(crop.right, lessThanOrEqualTo(source.width + .001));
        expect(crop.bottom, lessThanOrEqualTo(source.height + .001));
        expect(crop.center, source.center(Offset.zero));
      }
    },
  );

  test(
    'all five new poses decode with silhouettes and transparent corners',
    () async {
      final art = await PenaltyActorPainter.load();
      expect(art.stadium!.width, greaterThanOrEqualTo(1000));
      for (final image in [
        art.keeperReady,
        art.keeperDive,
        art.playerReady,
        art.playerRun,
        art.playerKick,
      ]) {
        expect(image.width, greaterThanOrEqualTo(300));
        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        expect(rgba.getUint8(3), 0);
        var opaquePixels = 0;
        for (var i = 3; i < rgba.lengthInBytes; i += 4) {
          if (rgba.getUint8(i) > 220) opaquePixels++;
        }
        expect(opaquePixels, greaterThan(image.width * image.height * .09));
      }
      final kick = art.playerKick;
      final pixels = (await kick.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final x = (kick.width * .935).round();
      final y = (kick.height * .54).round();
      expect(
        List.generate(
          15,
          (i) => pixels.getUint8(((y + i - 7) * kick.width + x) * 4 + 3),
        ).any((alpha) => alpha > 125),
        isTrue,
        reason:
            'The raised boot remains on the existing animated contact anchor.',
      );
    },
  );

  test(
    'actual raster has a bright goal frame and clear green turf across sizes',
    () async {
      final art = await PenaltyActorPainter.load();
      final arena = PenaltyArenaArt();
      addTearDown(arena.dispose);
      for (final size in [
        const Size(320, 640),
        const Size(390, 844),
        const Size(640, 320),
      ]) {
        final goal = PenaltySceneGeometry.goalFor(size);
        final recorder = ui.PictureRecorder();
        arena.paint(Canvas(recorder), size, goal, stadium: art.stadium);
        final scene = recorder.endRecording();
        final image = await scene.toImage(
          size.width.round(),
          size.height.round(),
        );
        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        List<int> rgb(Offset point) {
          final index = (point.dy.round() * image.width + point.dx.round()) * 4;
          return [
            rgba.getUint8(index),
            rgba.getUint8(index + 1),
            rgba.getUint8(index + 2),
          ];
        }

        final crossbar = rgb(Offset(goal.center.dx, goal.top));
        final grass = rgb(Offset(size.width * .36, size.height * .80));
        final seats = rgb(Offset(size.width * .17, size.height * .08));
        expect(crossbar.every((c) => c > 190), isTrue);
        expect(grass[1], greaterThan(grass[0] + 35));
        expect(grass[1], greaterThan(grass[2] + 12));
        expect(seats, isNot(grass));
        image.dispose();
        scene.dispose();
      }
    },
  );
}
