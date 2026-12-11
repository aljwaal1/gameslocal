import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const nativeGameFiles = <String>[
    'lib/games/xo/xo_game.dart',
    'lib/games/checkers/checkers_game.dart',
    'lib/games/chess/chess_game.dart',
    'lib/games/cards/cards_game.dart',
    'lib/games/domino/domino_game.dart',
    'lib/games/domino/domino_four_player_game.dart',
    'lib/games/line_games/line_games.dart',
    'lib/games/name_animal_object/name_animal_object_game.dart',
    'lib/games/football/world_class_penalty_game_v2.dart',
  ];

  test('board games retain their fixed gameplay viewport', () {
    // Card hands require scrolling to keep enlarged identities touchable.
    // Their full screens, narrow hand and text scaling are exercised by
    // card_screen_layout_test.dart and card_readability_test.dart.
    // Category answers are a keyboard-driven form, not a game board.
    // name_animal_object_round_test.dart mounts it and verifies that it fits
    // without scrolling when possible and remains usable above a keyboard.
    for (final path in nativeGameFiles.where((path) =>
        !path.contains('/cards/') && !path.contains('/name_animal_object/'))) {
      final source = File(path).readAsStringSync();
      expect(
        source.contains('SingleChildScrollView('),
        isFalse,
        reason: '$path must not introduce vertical or horizontal scrolling',
      );
      expect(
        source.contains('ListView('),
        isFalse,
        reason: '$path must fit the active game into one screen',
      );
    }
  });

  test('every active native game is connected to the shared audio engine', () {
    for (final path in nativeGameFiles) {
      final source = File(path).readAsStringSync();
      expect(
        source.contains('audio_feedback.dart'),
        isTrue,
        reason: '$path must use the shared sound system',
      );
      expect(
        source.contains('GameFeedback.'),
        isTrue,
        reason: '$path must emit at least one gameplay sound event',
      );
    }
  });

  test('browser game clients lock the viewport and expose browser audio', () {
    final audio =
        File('lib/core/network/browser_guest_audio.dart').readAsStringSync();
    expect(audio, contains('window.AudioContext || window.webkitAudioContext'));
    const browserFiles = <String>[
      'lib/games/xo/xo_iphone_bridge.dart',
      'lib/games/checkers/checkers_iphone_web.dart',
      'lib/games/name_animal_object/iphone_web_bridge.dart',
      'lib/games/line_games/line_games.dart',
      'lib/core/network/arcade_browser_page.dart',
    ];

    for (final path in browserFiles) {
      final source = File(path).readAsStringSync();
      expect(
        source.contains('browserGuestAudioControl') &&
            source.contains('browserGuestAudioScript') &&
            source.contains('gamesLocalAudio.joinGesture()'),
        isTrue,
        reason: '$path must provide sound to QR/browser players',
      );
    }

    for (final path in browserFiles.take(3)) {
      final source = File(path).readAsStringSync();
      expect(
        source.contains('overflow:hidden'),
        isTrue,
        reason: '$path must not rely on page scrolling during play',
      );
    }
  });
}
