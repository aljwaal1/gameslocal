import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/retro_road/road_scene_painter.dart';

RoadScenePainter frame({
  double player = .5,
  double? peer = .75,
  double travel = 34,
  double lean = 0,
  RoadSceneWeather weather = RoadSceneWeather.day,
  List<RoadTrafficVisual>? traffic,
}) =>
    RoadScenePainter(
      playerX: player,
      opponentX: peer,
      traffic: traffic ??
          [const RoadTrafficVisual(.28, .81, 0), RoadTrafficVisual(.4, .4, 1)],
      weather: weather,
      travel: travel,
      steer: lean,
    );

void main() {
  test('a fresh but identical road snapshot does not request another paint',
      () {
    final old = frame();
    final replacement = frame();
    expect(identical(old.traffic, replacement.traffic), isFalse);
    expect(replacement.shouldRepaint(old), isFalse);
  });

  test('every visible road-state update still requests a paint', () {
    final old = frame();
    for (final next in [
      frame(player: .53),
      frame(peer: null),
      frame(travel: 35),
      frame(lean: .02),
      frame(weather: RoadSceneWeather.rain),
      frame(traffic: []),
      frame(traffic: const [
        RoadTrafficVisual(.28, .82, 0),
        RoadTrafficVisual(.4, .4, 1)
      ]),
      frame(traffic: const [
        RoadTrafficVisual(.28, .81, 0),
        RoadTrafficVisual(.4, .4, 2)
      ]),
    ]) {
      expect(next.shouldRepaint(old), isTrue);
    }
  });
}
