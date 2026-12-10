import '../../games/air_hockey/air_hockey_browser.dart';
import '../../games/cards/cards_browser.dart';
import '../../games/chess/chess_browser.dart';
import '../../games/domino/domino_browser.dart';
import '../../games/football/penalty_browser.dart';
import '../../games/fuel_plane/fuel_plane_browser.dart';
import '../../games/hand51/hand51_browser.dart';
import '../../games/hand51/hand51_duel.dart';
import '../../games/retro_road/retro_road_browser.dart';

class ArcadeBrowserGame {
  const ArcadeBrowserGame({
    required this.title,
    required this.instructions,
    required this.script,
    this.controlAction,
    required this.snapshotActions,
    this.minX = 0,
    this.maxX = 1,
    this.specialInput,
    this.startAction,
    this.hockey = false,
  });

  final String title;
  final String instructions;
  final String script;
  final String? controlAction;
  final Map<String, dynamic>? Function(Map<dynamic, dynamic>)? specialInput;
  final Set<String> snapshotActions;
  final double minX;
  final double maxX;
  final String? startAction;
  final bool hockey;

  Map<String, dynamic>? control(Object? raw) {
    if (raw is! Map) return null;
    final sanitize = specialInput;
    if (sanitize != null) return sanitize(raw);
    final action = raw['action'];
    if (startAction != null && action == startAction) {
      return {'action': startAction};
    }
    if (controlAction == null || action != controlAction) return null;
    final x = raw['x'];
    if (x is! num || !x.isFinite) return null;
    final move = <String, dynamic>{
      'action': controlAction,
      'x': x.clamp(minX, maxX).toDouble(),
    };
    if (hockey) {
      final y = raw['y'];
      if (y is! num || !y.isFinite) return null;
      move['y'] = y.clamp(.51, .92).toDouble();
    }
    return move;
  }
}

ArcadeBrowserGame? arcadeBrowserGameFor(String id) => switch (id) {
      'air_hockey' => const ArcadeBrowserGame(
          title: 'هوكي الطاولة',
          instructions: 'حرّك المضرب بإصبعك داخل نصفك من الطاولة.',
          script: airHockeyBrowserScript,
          controlAction: 'hockey_control',
          snapshotActions: {'hockey_state'},
          minX: .10,
          maxX: .90,
          hockey: true,
        ),
      'retro_road' => const ArcadeBrowserGame(
          title: 'سباق السيارات',
          instructions: 'اسحب يمينًا ويسارًا وتفادَ السيارات في مسار السباق.',
          script: retroRoadBrowserScript,
          controlAction: 'road_control',
          snapshotActions: {'road_state', 'road_start'},
          minX: .16,
          maxX: .84,
          startAction: 'road_start_request',
        ),
      'fuel_plane' => const ArcadeBrowserGame(
          title: 'طائرة الوقود',
          instructions: 'اسحب يمينًا ويسارًا، والتقط الوقود وتفادَ العوائق.',
          script: fuelPlaneBrowserScript,
          controlAction: 'plane_control',
          snapshotActions: {'plane_state', 'plane_start'},
          minX: .08,
          maxX: .92,
          startAction: 'plane_start_request',
        ),
      'chess' => const ArcadeBrowserGame(
          title: 'الشطرنج',
          instructions: 'أنت تلعب بالأسود. اضغط قطعة ثم خانة قانونية.',
          script: chessBrowserScript,
          snapshotActions: {'browser_chess_state'},
          specialInput: _chessInput,
        ),
      'domino' => const ArcadeBrowserGame(
          title: 'الدومينو',
          instructions: 'طابق طرف السلسلة أو اسحب قطعة عندما لا تملك حركة.',
          script: dominoBrowserScript,
          snapshotActions: {'browser_domino_state'},
          specialInput: _dominoInput,
        ),
      'cards' => const ArcadeBrowserGame(
          title: 'الشدة / السراقة',
          instructions: 'اختر ورقة من يدك في دورك. راقب آخر لمّة مكشوفة.',
          script: cardsBrowserScript,
          snapshotActions: {'browser_cards_state'},
          specialInput: _cardsInput,
        ),
      'football_penalties' => const ArcadeBrowserGame(
          title: 'ركلات الترجيح',
          instructions: 'وجّه ركلتك في دورك ثم سدّد. يحسب أندرويد النتيجة.',
          script: penaltyBrowserScript,
          snapshotActions: {'browser_penalty_state'},
          specialInput: _penaltyInput,
        ),
      'hand51' => const ArcadeBrowserGame(
          title: 'Hand 51',
          instructions: 'اسحب ورقة، كوّن مجموعات بقيمة 51، ثم ارمِ ورقة واحدة.',
          script: hand51BrowserScript,
          snapshotActions: {'hand51_state'},
          specialInput: _hand51Input,
        ),
      _ => null,
    };

Map<String, dynamic>? _chessInput(Map raw) {
  if (raw['action'] == 'browser_chess_state_request') {
    return {'action': 'browser_chess_state_request'};
  }
  final from = raw['from'], to = raw['to'];
  if (raw['action'] != 'chess_move' ||
      from is! int ||
      to is! int ||
      from < 0 ||
      from > 63 ||
      to < 0 ||
      to > 63 ||
      from == to) return null;
  return {'action': 'chess_move', 'from': from, 'to': to};
}

Map<String, dynamic>? _dominoInput(Map raw) {
  final action = raw['action'], revision = raw['revision'];
  if (action == 'browser_domino_ready') {
    return {'game': 'domino', 'action': action};
  }
  if (revision is! int || revision < 1) return null;
  if (action == 'browser_domino_draw' || action == 'browser_domino_pass') {
    return {'game': 'domino', 'action': action, 'revision': revision};
  }
  final left = raw['left'], right = raw['right'];
  if (action != 'browser_domino_play' ||
      left is! int ||
      right is! int ||
      left < 0 ||
      left > right ||
      right > 6) return null;
  return {
    'game': 'domino',
    'action': action,
    'revision': revision,
    'left': left,
    'right': right
  };
}

Map<String, dynamic>? _cardsInput(Map raw) {
  final action = raw['action'], revision = raw['revision'];
  final suit = raw['suit'], rank = raw['rank'];
  if (action != 'browser_cards_play' ||
      revision is! int ||
      revision < 0 ||
      !const {'A', '2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K'}
          .contains(rank) ||
      !const {'♥', '♦', '♣', '♠'}.contains(suit)) return null;
  return {
    'game': 'cards',
    'action': action,
    'rank': rank,
    'suit': suit,
    'revision': revision
  };
}

Map<String, dynamic>? _penaltyInput(Map raw) {
  final action = raw['action'], turn = raw['turn'], round = raw['round'];
  if (action != 'browser_penalty_shot' ||
      turn is! int ||
      turn < 0 ||
      round is! int ||
      round < 0) return null;
  bool valid(String name, double min, double max) {
    final v = raw[name];
    return v is num && v.isFinite && v >= min && v <= max;
  }

  if (!valid('x', .02, .98) ||
      !valid('y', .03, .97) ||
      !valid('power', .52, 1) ||
      !valid('curve', -.45, .45)) return null;
  return {
    'action': action,
    'turn': turn,
    'round': round,
    for (final k in ['x', 'y', 'power', 'curve']) k: raw[k]
  };
}

Map<String, dynamic>? _hand51Input(Map raw) {
  if (raw['action'] == 'hand51_sync') return {'action': 'hand51_sync'};
  return Hand51Command.parse(raw)?.toJson();
}
