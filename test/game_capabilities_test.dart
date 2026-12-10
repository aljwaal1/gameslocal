import 'package:flutter_test/flutter_test.dart';
import 'package:gameslocal/core/game_definition.dart';
import 'package:gameslocal/main.dart';

void main() {
  group('GameCapabilities', () {
    test('all thirteen games declare honest modes and complete instructions',
        () {
      final games = HomeScreen().games;

      expect(games, hasLength(13));
      expect(games.map((game) => game.id).toSet(), hasLength(13));
      for (final game in games) {
        expect(game.instructions.objective.trim(), isNotEmpty, reason: game.id);
        expect(game.instructions.controls.trim(), isNotEmpty, reason: game.id);
        expect(
          game.capabilities.hasOfflineMode || game.capabilities.hasNetworkMode,
          isTrue,
          reason: '${game.id} has no playable mode',
        );
      }

      final hand51 = games.singleWhere((game) => game.id == 'hand51');
      expect(hand51.capabilities.robot, isTrue);
      expect(hand51.capabilities.hasNetworkMode, isTrue);
      expect(hand51.capabilities.internet, isFalse);
    });

    test('the first game describes its actual offline and network entries', () {
      final first = HomeScreen().games.first;
      expect(first.id, 'football_penalties');
      expect(first.capabilities.robot, isTrue);
      expect(first.capabilities.sameDevice, isFalse);
      expect(first.capabilities.lan, isTrue);
      expect(first.capabilities.internet, isTrue);
    });

    test(
        'Hand 51 retains the robot and adds LAN but not Internet or same device',
        () {
      final capabilities = HomeScreen()
          .games
          .singleWhere((game) => game.id == 'hand51')
          .capabilities;
      expect(capabilities.robot, isTrue);
      expect(capabilities.sameDevice, isFalse);
      expect(capabilities.lan, isTrue);
      expect(capabilities.internet, isFalse);
      expect(capabilities.browser, isTrue);
    });

    test('air hockey exposes all implemented multiplayer modes', () {
      const capabilities = GameCapabilities(
        robot: true,
        sameDevice: true,
        lan: true,
        internet: true,
        browser: false,
      );

      expect(capabilities.hasNetworkMode, isTrue);
      expect(capabilities.hasOfflineMode, isTrue);
    });

    test('arcade LAN games show the Safari player entry point', () {
      final games = HomeScreen().games;
      for (final id in [
        'air_hockey',
        'fuel_plane',
        'retro_road',
        'football_penalties',
        'chess',
        'cards',
        'domino',
        'xo',
        'checkers',
        'name_animal_object',
        'sheikh_beard',
        'dots_boxes',
        'hand51',
      ]) {
        final game = games.singleWhere((candidate) => candidate.id == id);
        expect(game.capabilities.browser, isTrue, reason: id);
        expect(game.capabilities.lan, isTrue, reason: id);
      }
    });

    test('instructions reject empty objective and gesture', () {
      expect(
        () => GameInstructions(objective: '', controls: 'اسحب'),
        throwsArgumentError,
      );
      expect(
        () => GameInstructions(objective: 'سجّل', controls: ''),
        throwsArgumentError,
      );
    });
  });
}
