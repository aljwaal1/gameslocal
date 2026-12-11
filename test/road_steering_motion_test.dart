import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/games/retro_road/road_contact.dart';
import 'package:gameslocal/games/retro_road/road_steering_motion.dart';

void main() {
  test('A fast lane change cannot jump through a car in the contact zone', () {
    expect(roadContactAt(.3, .5, .82), isFalse);
    expect(roadContactAt(.7, .5, .82), isFalse);
    expect(
      roadContactDuring(
          previousPlayerX: .3,
          playerX: .7,
          carX: .5,
          previousCarY: .79,
          carY: .84),
      isTrue,
    );
    expect(
      roadContactDuring(
          previousPlayerX: .3,
          playerX: .7,
          carX: .5,
          previousCarY: .86,
          carY: .99),
      isFalse,
      reason: 'traffic cleared the contact plane before lane paths crossed',
    );
  });

  test('swept entry time keeps substeps comparable for both seats', () {
    final initial = roadFirstContact(
      previousPlayerX: .28,
      playerX: .28,
      carX: .28,
      previousCarY: .82,
      carY: .827,
    );
    final delayed = roadFirstContact(
      previousPlayerX: .64,
      playerX: .64,
      carX: .64,
      previousCarY: .75,
      carY: .759,
    );
    expect(initial, 0);
    expect(delayed, closeTo(4 / 9, 1e-8));
    expect(
      roadFirstContact(
        previousPlayerX: .28,
        playerX: .28,
        carX: .64,
        previousCarY: .75,
        carY: .759,
      ),
      isNull,
    );
  });

  test('Long steps use actual steering before traffic clears the lane', () {
    final motion = RoadSteeringMotion()..aimAt(.16);
    for (var i = 0; i < 50; i++) {
      motion.step(.09);
    }
    motion.aimAt(.84);
    var contact = false;
    final previousX = motion.position;
    motion.step(.09, onSegment: (x0, x1, t0, t1) {
      contact |= roadContactDuring(
        previousPlayerX: x0,
        playerX: x1,
        carX: .35,
        previousCarY: .858 + .06 * t0,
        carY: .858 + .06 * t1,
      );
    });
    expect(contact, isFalse);
    expect(
      roadContactDuring(
        previousPlayerX: previousX,
        playerX: motion.position,
        carX: .35,
        previousCarY: .858,
        carY: .918,
      ),
      isTrue,
      reason: 'Replacing the curved path with one chord yields a false hit',
    );
  });

  test('Steering is frame-rate independent for the same elapsed duration', () {
    final fine = RoadSteeringMotion()..aimAt(.78);
    final coarse = RoadSteeringMotion()..aimAt(.78);
    for (var i = 0; i < 30; i++) {
      fine.step(.01);
    }
    for (var i = 0; i < 5; i++) {
      coarse.step(.06);
    }
    expect(fine.position, closeTo(coarse.position, 1e-10));
    expect(fine.lean, closeTo(coarse.lean, 1e-10));
    expect(coarse.position, inInclusiveRange(.77, .78));
  });

  test('Wet grip is slower, direction changes settle and bounds stay safe', () {
    final dry = RoadSteeringMotion()..aimAt(.8);
    final wet = RoadSteeringMotion()..aimAt(.8);
    dry.step(.03);
    wet.step(.03, grip: .65);
    expect(dry.position, greaterThan(wet.position));
    expect(wet.position, greaterThan(.5));
    expect(wet.lean, greaterThan(0));
    wet.aimAt(-5);
    for (var i = 0; i < 30; i++) {
      wet.step(.03, grip: .65);
      expect(wet.position, inInclusiveRange(.16, .84));
    }
    wet.aimAt(double.infinity);
    wet.step(double.nan);
    expect(wet.position, closeTo(.16, .001));
    wet.reset();
    expect(wet.position, .5);
    expect(wet.target, .5);
    expect(wet.lean, 0);
  });
}
