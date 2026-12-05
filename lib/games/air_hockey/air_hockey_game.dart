import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../../core/audio_feedback.dart';
import '../../core/app_settings.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import 'hockey_physics.dart';
import 'hockey_bot_controller.dart';

class AirHockeyGameScreen extends StatefulWidget {
  const AirHockeyGameScreen({super.key, this.networkCore});
  final LocalNetworkCore? networkCore;
  @override
  State<AirHockeyGameScreen> createState() => _AirHockeyGameScreenState();
}

class _AirHockeyGameScreenState extends State<AirHockeyGameScreen>
    with SingleTickerProviderStateMixin {
  late final Ticker clock;
  final settings = AppSettingsController.instance;
  final Map<int, _PointerSample> pointerSamples = {};
  final Map<int, bool> pointerLower = {};

  Offset puck = const Offset(.5, .5), velocity = Offset.zero;
  Offset bottom = const Offset(.5, .84), top = const Offset(.5, .16);
  Offset bottomVelocity = Offset.zero, topVelocity = Offset.zero;
  int bottomScore = 0, topScore = 0;
  int? lastMicros;
  bool botMode = true,
      playing = true,
      bottomContact = false,
      topContact = false;
  bool goalFlash = false;
  String goalEffect = '';
  Timer? _goalFlashTimer;
  StreamSubscription<NetworkMessage>? networkSub;
  int syncTick = 0;
  Size fieldSize = const Size(360, 720);
  HockeyBotState botState = HockeyBotState.initial(const Offset(180, 115.2));
  Size botFieldSize = Size.zero;
  BotDifficulty? botDifficulty;

  Offset _pixels(Offset value) =>
      HockeyGeometry.velocityToPixels(value, fieldSize);
  Offset _normalized(Offset value) =>
      HockeyGeometry.velocityToNormalized(value, fieldSize);
  Offset _limitPuck(Offset value) =>
      _normalized(HockeyPhysics.limitVelocity(_pixels(value)));

  void _resetBot() {
    botState = HockeyBotState.initial(_pixels(top));
    botFieldSize = fieldSize;
    botDifficulty = null;
    if (botMode) topVelocity = Offset.zero;
  }

  bool get isNetworkGame => widget.networkCore != null;
  bool get isHost => widget.networkCore?.state.mode == LocalNetworkMode.host;
  String get localPlayerId => widget.networkCore?.localPlayerId ?? 'local';

  @override
  void initState() {
    super.initState();
    if (isNetworkGame) {
      botMode = false;
      networkSub = widget.networkCore!.messages.listen(_onNetworkMessage);
    }
    clock = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    _goalFlashTimer?.cancel();
    networkSub?.cancel();
    clock.dispose();
    super.dispose();
  }

  Offset _limit(Offset v, double max) =>
      v.distance > max ? v / v.distance * max : v;

  void _tick(Duration elapsed) {
    if (!mounted || !playing || (isNetworkGame && !isHost)) return;
    final now = elapsed.inMicroseconds;
    final previous = lastMicros;
    lastMicros = now;
    if (previous == null || now <= previous) return;
    final dt = min((now - previous) / 1000000, .034);
    final advanced = HockeyPhysics.advancePuck(
        position: _pixels(puck), velocity: _pixels(velocity), dt: dt);
    var p = _normalized(advanced.position);
    var v = _normalized(advanced.velocity * pow(.997, dt * 60).toDouble());

    if (botMode) {
      final difficulty = settings.botDifficultyFor('air_hockey');
      if (botFieldSize != fieldSize || botDifficulty != difficulty) {
        _resetBot();
        botDifficulty = difficulty;
      }
      final controller =
          HockeyBotController(HockeyBotProfile.forDifficulty(difficulty));
      final oldTop = _pixels(top);
      botState = controller.step(
          state: botState,
          puckPosition: _pixels(p),
          puckVelocity: _pixels(v),
          field: fieldSize,
          dt: dt);
      top = _normalized(botState.position);
      // The collision receives actual pixel movement, including field bounds.
      topVelocity = _normalized((botState.position - oldTop) / dt);
    }

    const radius = .042;
    var wallImpact = false;
    void reflect(Offset inwardNormal) {
      final hit = HockeyPhysics.resolveWallCollision(
        velocity: _pixels(v),
        normal: inwardNormal,
      );
      v = _normalized(hit.velocity);
      wallImpact = wallImpact || hit.struck;
    }

    if (p.dx < radius || p.dx > 1 - radius) {
      reflect(Offset(p.dx < radius ? 1 : -1, 0));
      p = Offset(p.dx.clamp(radius, 1 - radius), p.dy);
    }
    final inGoal = p.dx > .31 && p.dx < .69;
    for (final post in const [
      Offset(.31, .035),
      Offset(.69, .035),
      Offset(.31, .965),
      Offset(.69, .965)
    ]) {
      final hit = _collidePost(post, p, v);
      p = hit.position;
      v = hit.velocity;
    }
    if (!inGoal && p.dy < radius) {
      reflect(const Offset(0, 1));
      p = Offset(p.dx, radius);
    }
    if (!inGoal && p.dy > 1 - radius) {
      reflect(const Offset(0, -1));
      p = Offset(p.dx, 1 - radius);
    }
    // Position correction alone is silent. If both wall normals are hit in
    // this frame, emit one wall cue for the corner impact.
    if (wallImpact) GameFeedback.move(GameAudioTheme.hockey);

    final lower = _collide(bottom, p, bottomVelocity, bottomContact, v);
    p = lower.position;
    v = lower.velocity;
    bottomContact = lower.contact;
    final upper = _collide(top, p, topVelocity, topContact, v);
    p = upper.position;
    v = upper.velocity;
    topContact = upper.contact;
    // Apply human input from this frame once. An idle paddle cannot carry
    // momentum from an older gesture or network packet.
    bottomVelocity = Offset.zero;
    if (!botMode) topVelocity = Offset.zero;

    if (p.dy < -.05 && inGoal) {
      bottomScore++;
      _goal(true);
      return;
    }
    if (p.dy > 1.05 && inGoal) {
      topScore++;
      _goal(false);
      return;
    }

    setState(() {
      puck = p;
      velocity = _limitPuck(v);
    });
    if (isNetworkGame && isHost && ++syncTick % 2 == 0) _sendState();
  }

  ({Offset position, Offset velocity, bool contact}) _collide(Offset paddle,
      Offset p, Offset paddleSpeed, bool wasTouching, Offset current) {
    final hit = HockeyPhysics.resolvePaddleCollision(
        puckPosition: _pixels(p),
        puckVelocity: _pixels(current),
        paddlePosition: _pixels(paddle),
        paddleVelocity: _pixels(paddleSpeed),
        combinedRadius: HockeyPhysics.paddlePuckRadius(fieldSize),
        wasTouching: wasTouching);
    if (hit.struck) GameFeedback.capture(GameAudioTheme.hockey);
    return (
      position: _normalized(hit.position),
      velocity: _normalized(hit.velocity),
      contact: hit.contact
    );
  }

  ({Offset position, Offset velocity}) _collidePost(
      Offset post, Offset p, Offset current) {
    final hit = HockeyPhysics.resolvePostCollision(
        puckPosition: _pixels(p),
        puckVelocity: _pixels(current),
        postPosition: _pixels(post),
        combinedRadius: fieldSize.width * .064);
    if (hit.struck) GameFeedback.post(GameAudioTheme.hockey);
    return (
      position: _normalized(hit.position),
      velocity: _normalized(hit.velocity)
    );
  }

  void _sendState() {
    widget.networkCore?.sendMove(<String, dynamic>{
      'action': 'hockey_state',
      'puckX': puck.dx,
      'puckY': puck.dy,
      'bottomX': bottom.dx,
      'bottomY': bottom.dy,
      'topX': top.dx,
      'topY': top.dy,
      'bottomScore': bottomScore,
      'topScore': topScore,
      'playing': playing,
    }, senderId: localPlayerId);
  }

  void _onNetworkMessage(NetworkMessage m) {
    if (!mounted ||
        m.senderId == localPlayerId ||
        m.type != NetworkMessageType.move) return;
    final action = m.payload['action']?.toString();
    if (action == 'hockey_control' && isHost) {
      final x = (m.payload['x'] as num?)?.toDouble();
      final y = (m.payload['y'] as num?)?.toDouble();
      if (x == null || y == null || !x.isFinite || !y.isFinite) return;
      final old = top;
      top = _paddlePosition(Offset(x.clamp(.10, .90), 1 - y), false);
      topVelocity = _normalized(_limit(_pixels(top - old) * 30, 1350));
      _sweepPaddle(old, top, topVelocity, false);
      setState(() {});
      return;
    }
    if (action == 'hockey_reset') {
      if (isHost) {
        _reset(send: false);
        _sendState();
      }
      return;
    }
    if (action == 'hockey_state' && !isHost) {
      final px = (m.payload['puckX'] as num?)?.toDouble() ?? .5;
      final py = (m.payload['puckY'] as num?)?.toDouble() ?? .5;
      final bx = (m.payload['bottomX'] as num?)?.toDouble() ?? .5;
      final by = (m.payload['bottomY'] as num?)?.toDouble() ?? .84;
      final tx = (m.payload['topX'] as num?)?.toDouble() ?? .5;
      final ty = (m.payload['topY'] as num?)?.toDouble() ?? .16;
      final nextBottom =
          (m.payload['topScore'] as num?)?.toInt() ?? bottomScore;
      final nextTop = (m.payload['bottomScore'] as num?)?.toInt() ?? topScore;
      final scoreReset = nextBottom < bottomScore || nextTop < topScore;
      final scored =
          !scoreReset && (nextBottom > bottomScore || nextTop > topScore);
      final localScored = nextBottom > bottomScore;
      setState(() {
        puck = Offset.lerp(puck, Offset(px, 1 - py), .58)!;
        bottom = Offset.lerp(bottom, Offset(tx, 1 - ty), .72)!;
        top = Offset.lerp(top, Offset(bx, 1 - by), .72)!;
        bottomScore = nextBottom;
        topScore = nextTop;
        playing = m.payload['playing'] != false;
        if (scoreReset) _clearGoalFlash();
        if (scored) _showGoalFlash(localScored);
      });
      if (scored) {
        GameFeedback.goal(GameAudioTheme.hockey);
      }
    }
  }

  void _showGoalFlash(bool human) {
    _goalFlashTimer?.cancel();
    goalEffect = human ? 'هدف لك!' : 'هدف للخصم!';
    goalFlash = true;
    _goalFlashTimer = Timer(const Duration(milliseconds: 420), () {
      _goalFlashTimer = null;
      if (mounted) setState(() => goalFlash = false);
    });
  }

  void _clearGoalFlash() {
    _goalFlashTimer?.cancel();
    _goalFlashTimer = null;
    goalFlash = false;
    goalEffect = '';
  }

  void _goal(bool human) {
    GameFeedback.goal(GameAudioTheme.hockey);
    _showGoalFlash(human);
    if (bottomScore >= 5 || topScore >= 5) playing = false;
    setState(() {
      puck = Offset(.5, human ? .35 : .65);
      velocity = Offset.zero;
      bottomVelocity = Offset.zero;
      topVelocity = Offset.zero;
      bottomContact = false;
      topContact = false;
      _resetBot();
    });
    // The fifth goal stops ticking, so broadcast it before the next frame.
    if (isNetworkGame && isHost) _sendState();
  }

  void _reset({bool send = true}) {
    if (isNetworkGame && !isHost && send) {
      widget.networkCore?.sendMove(<String, dynamic>{'action': 'hockey_reset'},
          senderId: localPlayerId);
      return;
    }
    setState(() {
      _clearGoalFlash();
      bottomScore = 0;
      topScore = 0;
      playing = true;
      puck = const Offset(.5, .5);
      velocity = Offset.zero;
      bottom = const Offset(.5, .84);
      top = const Offset(.5, .16);
      bottomVelocity = Offset.zero;
      topVelocity = Offset.zero;
      bottomContact = false;
      topContact = false;
      lastMicros = null;
      pointerSamples.clear();
      pointerLower.clear();
      _resetBot();
    });
    if (isNetworkGame && isHost && send) _sendState();
  }

  Offset _norm(PointerEvent e, BoxConstraints c) => Offset(
      (e.localPosition.dx / c.maxWidth).clamp(.10, .90),
      (e.localPosition.dy / c.maxHeight).clamp(.08, .92));
  void _down(PointerDownEvent e, BoxConstraints c) {
    final pos = _norm(e, c), lower = pos.dy >= .5;
    if (isNetworkGame && !lower) return;
    if (!lower && botMode) return;
    pointerLower[e.pointer] = lower;
    final next = _paddlePosition(pos, lower);
    pointerSamples[e.pointer] = _PointerSample(next, e.timeStamp);
    // Tapping can reposition a paddle in free space, but it must not teleport
    // into the puck and displace it through overlap correction.
    if (HockeyGeometry.pixelDelta(next, puck, fieldSize).distance <
        HockeyPhysics.paddlePuckRadius(fieldSize)) return;
    if (lower) {
      bottom = next;
      bottomVelocity = Offset.zero;
    } else {
      top = next;
      topVelocity = Offset.zero;
    }
    setState(() {});
  }

  void _move(PointerMoveEvent e, BoxConstraints c) {
    final lower = pointerLower[e.pointer], sample = pointerSamples[e.pointer];
    if (lower == null || sample == null) return;
    final next = _paddlePosition(_norm(e, c), lower);
    final dt = max((e.timeStamp - sample.time).inMicroseconds / 1000000, .001);
    final instant =
        _normalized(_limit(_pixels(next - sample.position) / dt, 1350));
    if (lower) {
      bottomVelocity = bottomVelocity * .28 + instant * .72;
      if (!isNetworkGame || isHost) {
        _sweepPaddle(bottom, next, bottomVelocity, true);
      }
      bottom = next;
      _sendGuestPaddle();
    } else {
      topVelocity = topVelocity * .28 + instant * .72;
      _sweepPaddle(top, next, topVelocity, false);
      top = next;
    }
    pointerSamples[e.pointer] = _PointerSample(next, e.timeStamp);
    setState(() {});
  }

  void _sweepPaddle(Offset from, Offset to, Offset speed, bool lower) {
    if (!playing || (lower ? bottomContact : topContact)) return;
    final start = _pixels(from);
    final motion = _pixels(to - from);
    final puckPosition = _pixels(puck);
    final radius = HockeyPhysics.paddlePuckRadius(fieldSize);
    final time = HockeyPhysics.paddleContactTime(
        start: start, motion: motion, puck: puckPosition, radius: radius);
    if (time == null) return;
    final hit = _collide(
        _normalized(start + motion * time), puck, speed, false, velocity);
    puck = hit.position;
    velocity = hit.velocity;
    if (lower) {
      bottomContact = hit.contact;
    } else {
      topContact = hit.contact;
    }
  }

  Offset _paddlePosition(Offset pos, bool lower) =>
      Offset(pos.dx, lower ? pos.dy.clamp(.51, .92) : pos.dy.clamp(.08, .49));

  void _sendGuestPaddle() {
    if (!isNetworkGame || isHost) return;
    widget.networkCore?.sendMove(<String, dynamic>{
      'action': 'hockey_control',
      'x': bottom.dx,
      'y': bottom.dy,
    }, senderId: localPlayerId);
  }

  void _up(PointerEvent e) {
    pointerSamples.remove(e.pointer);
    pointerLower.remove(e.pointer);
  }

  Widget _modeSelector() => Row(children: [
        if (!isNetworkGame)
          Expanded(
              child: ChoiceChip(
                  label: const Text('ضد الروبوت'),
                  selected: botMode,
                  onSelected: (_) {
                    botMode = true;
                    _reset();
                  })),
        if (!isNetworkGame) const SizedBox(width: 8),
        Expanded(
            child: ChoiceChip(
                label: Text(isNetworkGame ? 'عبر الشبكة' : 'مع صديق'),
                selected: isNetworkGame || !botMode,
                onSelected: isNetworkGame
                    ? null
                    : (_) {
                        botMode = false;
                        _reset();
                      }))
      ]);

  List<Widget> _hud(String subtitle) => [
        Text(subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 16)),
        const SizedBox(height: 8),
        _modeSelector(),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: _Score(
                  name: 'اللاعب 1',
                  score: bottomScore,
                  color: const Color(0xFF22D3EE))),
          const SizedBox(width: 14),
          Expanded(
              child: _Score(
                  name: botMode ? 'الروبوت' : 'اللاعب 2',
                  score: topScore,
                  color: const Color(0xFFF472B6))),
        ]),
        const SizedBox(height: 8),
      ];

  Widget _replay() => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
              onPressed: _reset,
              icon: const Icon(Icons.replay_rounded),
              label: const Text('مباراة جديدة'))));

  Widget _field() => LayoutBuilder(builder: (context, viewport) {
        // Radii and network coordinates remain unchanged. Constrain the actual
        // field aspect so even a paddle at y=.08 clears its width-based radius.
        final width = min(viewport.maxWidth, viewport.maxHeight * 1.05);
        return Center(
            child: SizedBox(
                width: width,
                height: viewport.maxHeight,
                child: Stack(children: [
                  Positioned.fill(child: LayoutBuilder(builder: (context, c) {
                    fieldSize = Size(c.maxWidth, c.maxHeight);
                    return Listener(
                        onPointerDown: (e) => _down(e, c),
                        onPointerMove: (e) => _move(e, c),
                        onPointerUp: _up,
                        onPointerCancel: _up,
                        child: CustomPaint(
                            size: fieldSize,
                            painter:
                                _HockeyPainter(puck, bottom, top, velocity)));
                  })),
                  Positioned.fill(
                      child: IgnorePointer(
                          child: AnimatedOpacity(
                              opacity: goalFlash ? 1 : 0,
                              duration: const Duration(milliseconds: 120),
                              child: Container(
                                  decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(30),
                                      color: Colors.white.withAlpha(32)),
                                  alignment: Alignment.center,
                                  child: Text(goalEffect,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 34,
                                          fontWeight: FontWeight.w900,
                                          shadows: [
                                            Shadow(
                                                color: Colors.black54,
                                                blurRadius: 12)
                                          ])))))),
                ])));
      });

  @override
  Widget build(BuildContext context) {
    final subtitle = playing
        ? 'حرّك المضرب واضرب القرص • الفوز بـ5 أهداف'
        : (bottomScore > topScore
            ? 'فاز اللاعب 1 🎉'
            : 'فاز ${botMode ? 'الروبوت' : 'اللاعب 2'} 🎉');
    return Scaffold(
        backgroundColor: const Color(0xFF061321),
        appBar: AppBar(
            title: const Text('الهوكي الهوائي'),
            backgroundColor: const Color(0xFF061321),
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                  onPressed: _reset, icon: const Icon(Icons.refresh_rounded))
            ]),
        body: SafeArea(
            child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: LayoutBuilder(builder: (context, c) {
                  if (c.maxWidth >= 480 && c.maxWidth > c.maxHeight * 1.25) {
                    // Only the HUD may scroll on short screens; the playable field
                    // keeps the entire available height and stable touch geometry.
                    return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                              width: min(260, c.maxWidth * .42),
                              child: SingleChildScrollView(
                                  child: Column(children: [
                                ..._hud(subtitle),
                                if (!playing) _replay(),
                              ]))),
                          const SizedBox(width: 16),
                          Expanded(child: _field()),
                        ]);
                  }
                  return Column(children: [
                    ..._hud(subtitle),
                    Expanded(child: _field()),
                    if (!playing) _replay(),
                  ]);
                }))));
  }
}

class _PointerSample {
  const _PointerSample(this.position, this.time);
  final Offset position;
  final Duration time;
}

class _Score extends StatelessWidget {
  const _Score({required this.name, required this.score, required this.color});
  final String name;
  final int score;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
          color: color.withAlpha(25),
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(16)),
      child: Text(name + '  ' + score.toString(),
          style: TextStyle(
              color: color, fontWeight: FontWeight.w900, fontSize: 16)));
}

class _HockeyPainter extends CustomPainter {
  const _HockeyPainter(this.puck, this.bottom, this.top, this.velocity);
  final Offset puck, bottom, top, velocity;
  Offset p(Offset x, Size s) => Offset(x.dx * s.width, x.dy * s.height);
  @override
  void paint(Canvas c, Size s) {
    final rect = Offset.zero & s;
    c.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(30)),
        Paint()
          ..shader = const LinearGradient(colors: [
            Color(0xFF071B33),
            Color(0xFF0B3556),
            Color(0xFF071B33)
          ], begin: Alignment.topCenter, end: Alignment.bottomCenter)
              .createShader(rect));
    final line = Paint()
      ..color = const Color(0x8838BDF8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    c.drawLine(Offset(0, s.height / 2), Offset(s.width, s.height / 2), line);
    c.drawCircle(Offset(s.width / 2, s.height / 2), s.width * .14, line);
    _goal(c, s, true, const Color(0xFFF472B6));
    _goal(c, s, false, const Color(0xFF22D3EE));
    final puckPx = p(puck, s);
    final trail = Offset(velocity.dx * s.width, velocity.dy * s.height);
    for (int i = 5; i >= 1; i--) {
      final t = i / 6;
      final center = puckPx - trail * (.018 * i);
      c.drawCircle(center, s.width * .035 * (1 - t * .35),
          Paint()..color = Colors.white.withAlpha((34 * (1 - t)).round() + 8));
    }
    _disc(c, p(top, s), s.width * .065, const Color(0xFFF472B6));
    _disc(c, p(bottom, s), s.width * .065, const Color(0xFF22D3EE));
    _disc(c, puckPx, s.width * .035, Colors.white);
    final sheen = Paint()
      ..shader = const LinearGradient(
              colors: [Color(0x00FFFFFF), Color(0x18FFFFFF), Color(0x00FFFFFF)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight)
          .createShader(rect);
    c.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(30)), sheen);
  }

  void _goal(Canvas c, Size s, bool topGoal, Color color) {
    final y = topGoal ? 0.0 : s.height,
        inward = topGoal ? 1.0 : -1.0,
        width = s.width * .38,
        left = (s.width - width) / 2;
    final frame = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    c.drawLine(Offset(left, y), Offset(left, y + inward * 24), frame);
    c.drawLine(
        Offset(left + width, y), Offset(left + width, y + inward * 24), frame);
    c.drawLine(Offset(left, y + inward * 24),
        Offset(left + width, y + inward * 24), frame);
    final net = Paint()
      ..color = color.withAlpha(95)
      ..strokeWidth = 1.2;
    for (var i = 1; i < 6; i++) {
      final x = left + width * i / 6;
      c.drawLine(Offset(x, y), Offset(x, y + inward * 24), net);
    }
    for (var i = 1; i < 3; i++) {
      final ny = y + inward * 24 * i / 3;
      c.drawLine(Offset(left, ny), Offset(left + width, ny), net);
    }
  }

  void _disc(Canvas c, Offset center, double r, Color color) {
    c.drawCircle(
        center,
        r,
        Paint()
          ..color = const Color(0x55000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    c.drawCircle(
        center,
        r,
        Paint()
          ..shader = RadialGradient(colors: [Colors.white, color])
              .createShader(Rect.fromCircle(center: center, radius: r)));
  }

  @override
  bool shouldRepaint(covariant _HockeyPainter old) => true;
}
