import '../../core/game_definition.dart';
import 'hand51_duel_screen.dart';
import 'hand51_game.dart';

/// Shared by the main catalogue and the local Wi-Fi game picker.
final hand51Definition = GameDefinition(
  id: 'hand51',
  name: 'Hand 51',
  playersText: 'لاعبان على Wi-Fi أو ضد الروبوت',
  status: '13 ورقة • جوكران • 3 جولات • أندرويد أو Safari',
  capabilities: const GameCapabilities(robot: true, lan: true, browser: true),
  instructions: GameInstructions(
    objective: 'كوّن مجموعات وتسلسلات وتخلّص من أوراقك بأقل عقوبة.',
    controls:
        'خذ ورقة من الرزمة أو آخر ورقة مرمية. مرّر يدك أفقيًا واضغط لاختيار أوراقك.',
    keyRule:
        'اجمع 51 نقطة على الأقل قبل تأكيد الفتح. للرمي، حدّد ورقة واحدة ثم اضغط «ارمِ».',
  ),
  builder: (_, networkCore) => networkCore == null
      ? const Hand51GameScreen()
      : Hand51DuelScreen(network: networkCore),
);
