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

const _homeIce = Color(0xFF42F3D4);
const _awayIce = Color(0xFFFF81BA);
const _inkIce = Color(0xFF0B1A2C);
const _goalLeft = .31;
const _goalRight = .69;
const _goalPostDepth = .035;
// One pixel-space clearance for both axes (puck radius plus the rail lip).
const _railClearance = .042;

enum _HockeyPace {
  calm(.8, 'هادئة · ٨٠٪'),
  standard(1, 'عادية · ١٠٠٪'),
  fast(1.2, 'سريعة · ١٢٠٪');

  const _HockeyPace(this.rate, this.label);
  final double rate;
  final String label;
}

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
  _HockeyPace _pace = _HockeyPace.standard;
  bool _wallCueThisTick = false;
  bool goalFlash = false;
  bool _goalForBottom = true;
  String goalEffect = '';
  Timer? _goalFlashTimer;
  GameFeedbackCancellation _impactLifetime = GameFeedbackCancellation();
  StreamSubscription<NetworkMessage>? networkSub;
  static const _stepsPerSecond = 120;
  static const _stepUnits = Duration.microsecondsPerSecond;
  static const _maxFrameMicros = 50000;
  static const _stepsPerSnapshot = 4;
  int _stepBudget = 0, _snapshotPhase = 0;
  Size fieldSize = const Size(360, 720);
  HockeyBotState botState = HockeyBotState.initial(const Offset(180, 115.2));
  Size botFieldSize = Size.zero;
  BotDifficulty? botDifficulty;

  Offset _pixels(Offset value) =>
      HockeyGeometry.velocityToPixels(value, fieldSize);
  Offset _normalized(Offset value) =>
      HockeyGeometry.velocityToNormalized(value, fieldSize);
  Offset _limitPuck(Offset value) {
    final playbackSpeed = isNetworkGame ? 1.0 : max(1.0, _pace.rate);
    return _normalized(_limit(HockeyPhysics.limitVelocity(_pixels(value)),
        HockeyPhysics.maximumPuckSpeed / playbackSpeed));
  }

  void _resetBot() {
    botState = HockeyBotState.initial(_pixels(top));
    botFieldSize = fieldSize;
    botDifficulty = null;
    if (botMode) topVelocity = Offset.zero;
  }

  bool get isNetworkGame => widget.networkCore != null;
  bool get isHost => widget.networkCore?.state.mode == LocalNetworkMode.host;
  bool get _bottomIsHost => !isNetworkGame || isHost;
  Color get _bottomIce => _bottomIsHost ? _homeIce : _awayIce;
  Color get _topIce => _bottomIsHost ? _awayIce : _homeIce;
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
    _impactLifetime.cancel();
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
    // Keep a fractional step across display frames, in integer units to
    // avoid drift at refresh rates that do not divide the physics frequency.
    // Bound catch-up after a dropped frame or resumed app to six steps.
    _stepBudget += min(now - previous, _maxFrameMicros) * _stepsPerSecond;
    if (_stepBudget < _stepUnits) return;
    final dt = (isNetworkGame ? 1.0 : _pace.rate) / _stepsPerSecond;
    final previousPuck = puck, previousVelocity = velocity, previousTop = top;
    var publish = false;
    _wallCueThisTick = false;
    while (_stepBudget >= _stepUnits) {
      _stepBudget -= _stepUnits;
      if (_advanceStep(dt)) return;
      if (isNetworkGame && ++_snapshotPhase == _stepsPerSnapshot) {
        _snapshotPhase = 0;
        publish = true;
      }
    }
    if (puck != previousPuck ||
        velocity != previousVelocity ||
        top != previousTop) setState(() {});
    // Coalesce late frames: do not flood a guest with back-to-back snapshots.
    if (publish) _sendState();
  }

  /// Returns true if the point ended. Fixed steps bound puck travel to 7.5
  /// logical pixels per collision check even in the faster local mode.
  bool _advanceStep(double dt) {
    final advanced = HockeyPhysics.advancePuck(
        position: _pixels(puck),
        velocity: _pixels(_limitPuck(velocity)),
        dt: dt);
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

    const xClearance = _railClearance;
    final yClearance = fieldSize.width * xClearance / fieldSize.height;
    var wallImpact = 0.0;
    void reflect(Offset inwardNormal) {
      final hit = HockeyPhysics.resolveWallCollision(
        velocity: _pixels(v),
        normal: inwardNormal,
      );
      v = _normalized(hit.velocity);
      wallImpact = max(wallImpact, hit.impactSpeed);
    }

    if (p.dx < xClearance || p.dx > 1 - xClearance) {
      reflect(Offset(p.dx < xClearance ? 1 : -1, 0));
      p = Offset(p.dx.clamp(xClearance, 1 - xClearance), p.dy);
    }

    for (final post in const [
      Offset(_goalLeft, _goalPostDepth),
      Offset(_goalRight, _goalPostDepth),
      Offset(_goalLeft, 1 - _goalPostDepth),
      Offset(_goalRight, 1 - _goalPostDepth)
    ]) {
      final hit = _collidePost(post, p, v);
      p = hit.position;
      v = hit.velocity;
    }
    final inGoal = p.dx > _goalLeft && p.dx < _goalRight;
    if (!inGoal && p.dy < yClearance) {
      reflect(const Offset(0, 1));
      p = Offset(p.dx, yClearance);
    }
    if (!inGoal && p.dy > 1 - yClearance) {
      reflect(const Offset(0, -1));
      p = Offset(p.dx, 1 - yClearance);
    }
    // Position correction alone is silent. If both wall normals are hit in
    // this frame, emit one wall cue for the corner impact.
    if (wallImpact > 0 && !_wallCueThisTick) {
      _wallCueThisTick = true;
      GameFeedback.hockeyImpact(
          HockeyImpactSurface.rail, wallImpact, _impactLifetime);
    }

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

    final crossedGoalMouth = p.dx > _goalLeft && p.dx < _goalRight;
    if (p.dy < -.05 && crossedGoalMouth) {
      bottomScore++;
      _goal(true);
      return true;
    }
    if (p.dy > 1.05 && crossedGoalMouth) {
      topScore++;
      _goal(false);
      return true;
    }

    puck = p;
    velocity = _limitPuck(v);
    return false;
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
    if (hit.struck) {
      GameFeedback.hockeyImpact(
          HockeyImpactSurface.mallet, hit.impactSpeed, _impactLifetime);
    }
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
    if (hit.struck) {
      GameFeedback.hockeyImpact(
          HockeyImpactSurface.post, hit.impactSpeed, _impactLifetime);
    }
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
      // The host's phase is authoritative, even if input was sent before the
      // guest received the final score.
      if (!playing) return;
      final x = m.payload['x'];
      final y = m.payload['y'];
      if (x is! num || y is! num || !x.isFinite || !y.isFinite) return;
      final old = top;
      top = _paddlePosition(
          Offset(x.clamp(.10, .90).toDouble(), 1.0 - y.toDouble()), false);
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
        if (scoreReset) {
          _renewImpactLifetime();
          _clearGoalFlash();
        }
        if (scored) _showGoalFlash(localScored);
      });
      if (scored) {
        GameFeedback.goal(GameAudioTheme.hockey, _impactLifetime);
      }
    }
  }

  void _showGoalFlash(bool human) {
    _goalFlashTimer?.cancel();
    _goalForBottom = human;
    goalEffect = isNetworkGame || botMode
        ? (human ? 'هدف لك!' : 'هدف للخصم!')
        : (human ? 'هدف للاعب ١!' : 'هدف للاعب ٢!');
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
    _stepBudget = _snapshotPhase = 0;
    GameFeedback.goal(GameAudioTheme.hockey, _impactLifetime);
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

  void _renewImpactLifetime() {
    _impactLifetime.cancel();
    _impactLifetime = GameFeedbackCancellation();
  }

  void _reset({bool send = true}) {
    if (isNetworkGame && !isHost && send) {
      widget.networkCore?.sendMove(<String, dynamic>{'action': 'hockey_reset'},
          senderId: localPlayerId);
      return;
    }
    _renewImpactLifetime();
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
      _stepBudget = _snapshotPhase = 0;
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

  String get _bottomName => isNetworkGame || botMode ? 'أنت' : 'اللاعب ١';
  String get _topName =>
      isNetworkGame ? 'الخصم' : (botMode ? 'الروبوت' : 'اللاعب ٢');

  Widget _modeSelector() {
    if (isNetworkGame) {
      return const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.link_rounded, size: 18, color: _homeIce),
        SizedBox(width: 6),
        Flexible(
            child: Text('عبر الشبكة', style: TextStyle(color: Colors.white70)))
      ]);
    }
    Widget mode(String name, IconData icon, bool robot) {
      final selected = robot == botMode;
      return Expanded(
        child: ChoiceChip(
          label: Text(name, textAlign: TextAlign.center, maxLines: 2),
          avatar: Icon(icon, size: 15, color: selected ? _inkIce : _homeIce),
          selected: selected,
          showCheckmark: false,
          backgroundColor: const Color(0xFF182D42),
          selectedColor: _homeIce,
          side: const BorderSide(color: Color(0xFF33506A)),
          labelPadding: const EdgeInsetsDirectional.only(start: 3, end: 2),
          labelStyle: TextStyle(
              color: selected ? _inkIce : Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700),
          onSelected: (activate) {
            if (!activate || botMode == robot) return;
            botMode = robot;
            _reset();
          },
        ),
      );
    }

    return Row(children: [
      mode('ضد الروبوت', Icons.smart_toy_outlined, true),
      const SizedBox(width: 6),
      mode('مع صديق', Icons.people_alt_outlined, false),
    ]);
  }

  List<Widget> _hud(String subtitle, {required bool wide}) => [
        _modeSelector(),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
              child: _Score(
                  name: _bottomName, score: bottomScore, color: _bottomIce)),
          const SizedBox(width: 8),
          Expanded(
              child: _Score(name: _topName, score: topScore, color: _topIce)),
        ]),
        const SizedBox(height: 6),
        Semantics(
          liveRegion: !playing,
          child: Text(subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: playing ? const Color(0xFFBDD0E0) : _homeIce,
                  fontWeight: playing ? FontWeight.w600 : FontWeight.w900,
                  fontSize: 13)),
        ),
        SizedBox(height: wide ? 4 : 8),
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
                            painter: _HockeyPainter(puck, bottom, top, velocity,
                                bottomIsHost: _bottomIsHost)));
                  })),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: goalFlash ? 1 : 0,
                        duration: const Duration(milliseconds: 120),
                        child: Center(
                          child: (goalEffect.isEmpty || !goalFlash)
                              ? const SizedBox.shrink()
                              : Semantics(
                                  liveRegion: true,
                                  child: Container(
                                    margin: const EdgeInsets.all(8),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 9),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                          color: _goalForBottom
                                              ? _bottomIce
                                              : _topIce),
                                      color: const Color(0xF00B1A2C),
                                    ),
                                    child: Text(goalEffect,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            color: _goalForBottom
                                                ? _bottomIce
                                                : _topIce,
                                            fontSize: 22,
                                            fontWeight: FontWeight.w900)),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ])));
      });

  @override
  Widget build(BuildContext context) {
    final subtitle = playing
        ? 'حرّك المضرب · أول من يسجّل 5 أهداف يفوز'
        : (bottomScore > topScore && (botMode || isNetworkGame)
            ? 'فزت بالمباراة!'
            : 'فاز ${bottomScore > topScore ? _bottomName : _topName} بالمباراة');
    return Scaffold(
        backgroundColor: const Color(0xFF061321),
        appBar: AppBar(
            title: const Text('الهوكي الهوائي'),
            backgroundColor: const Color(0xFF061321),
            foregroundColor: Colors.white,
            actions: [
              if (!isNetworkGame)
                PopupMenuButton<_HockeyPace>(
                  tooltip: 'سرعة المباراة',
                  icon: Icon(Icons.speed_rounded,
                      color: _pace == _HockeyPace.standard
                          ? Colors.white
                          : _homeIce),
                  onSelected: (pace) => setState(() => _pace = pace),
                  itemBuilder: (context) => _HockeyPace.values
                      .map((pace) => CheckedPopupMenuItem(
                            value: pace,
                            checked: _pace == pace,
                            child: Text(pace.label),
                          ))
                      .toList(),
                ),
              IconButton(
                  onPressed: _reset,
                  tooltip: 'إعادة المباراة',
                  icon: const Icon(Icons.refresh_rounded))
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
                                ..._hud(subtitle, wide: true),
                                if (!playing) _replay(),
                              ]))),
                          const SizedBox(width: 16),
                          Expanded(child: _field()),
                        ]);
                  }
                  return Column(children: [
                    ..._hud(subtitle, wide: false),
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
  Widget build(BuildContext context) => Semantics(
        label: '$name: $score أهداف',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(
            color: color.withAlpha(22),
            border: Border.all(color: color.withAlpha(150)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(children: [
            Icon(Icons.circle, color: color, size: 9),
            const SizedBox(width: 5),
            Expanded(
              child: Text(name,
                  maxLines: 2,
                  style: TextStyle(
                      color: color, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
            const SizedBox(width: 3),
            Text('$score',
                style: TextStyle(
                    color: color, fontWeight: FontWeight.w900, fontSize: 22)),
          ]),
        ),
      );
}

class _HockeyPainter extends CustomPainter {
  const _HockeyPainter(this.puck, this.bottom, this.top, this.velocity,
      {required this.bottomIsHost});
  final bool bottomIsHost;
  Color get bottomIce => bottomIsHost ? _homeIce : _awayIce;
  Color get topIce => bottomIsHost ? _awayIce : _homeIce;
  static const _hostView = [
    Color(0xFF3C2040),
    Color(0xFF17263C),
    Color(0xFF18334E),
    Color(0xFF162D48),
    Color(0xFF094443),
  ];
  final Offset puck, bottom, top, velocity;
  Offset p(Offset x, Size s) => Offset(x.dx * s.width, x.dy * s.height);
  @override
  void paint(Canvas c, Size s) {
    if (s.isEmpty) return;
    final rect = Offset.zero & s;
    final w = s.width;
    final h = s.height;
    final mid = rect.center;
    final rim = min(5.0, w * .025);
    final round = RRect.fromRectAndRadius(rect, Radius.circular(w * .065));
    c.save();
    c.clipRRect(round);
    c.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .18, .50, .82, 1],
          colors: bottomIsHost ? _hostView : _hostView.reversed.toList(),
        ).createShader(rect),
    );
    // Leave both net mouths open; a painted solid rail here would imply the
    // puck cannot exit where scoring actually occurs.
    c.save();
    c.clipPath(Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect)
      ..addRect(Rect.fromLTRB(w * _goalLeft, 0, w * _goalRight, rim))
      ..addRect(Rect.fromLTRB(w * _goalLeft, h - rim, w * _goalRight, h)));
    c.drawRRect(
      round.deflate(rim / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = rim
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topIce, const Color(0xFF5B749B), bottomIce],
        ).createShader(rect),
    );

    c.restore();

    final traces = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final boundary = w * _railClearance;
    for (final (color, edge, inward) in [
      (topIce, 0.0, 1.0),
      (bottomIce, h, -1.0),
    ]) {
      traces.color = color.withAlpha(48);
      final goalY = edge + inward * h * .115;
      c.drawLine(Offset(boundary, goalY), Offset(w - boundary, goalY), traces);
      final crease = Rect.fromCenter(
          center: Offset(mid.dx, edge + inward * h * _goalPostDepth),
          width: w * .57,
          height: min(h * .25, w * .46));
      c.drawArc(crease, inward > 0 ? 0 : pi, pi, false, traces);
    }

    final line = Paint()
      ..color = const Color(0xFF7FADC4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = max(1.0, w * .006);
    c.drawLine(Offset(rim, mid.dy), Offset(w - rim, mid.dy), line);
    c.drawCircle(mid, w * .15, line);
    c.drawCircle(mid, w * .011, Paint()..color = const Color(0xFFB6D5E1));
    _goal(c, s, true, topIce);
    _goal(c, s, false, bottomIce);

    final puckPx = p(puck, s);
    final trail = p(velocity, s);
    final trailDistance = min(trail.distance * .085, w * .32);
    if (trailDistance > 3) {
      final end = puckPx - trail / trail.distance * trailDistance;
      for (int i = 5; i >= 1; i--) {
        final t = i / 6;
        c.drawCircle(
          Offset.lerp(puckPx, end, t)!,
          w * .035 * (1 - t * .57),
          Paint()..color = _homeIce.withAlpha((70 * (1 - t)).round()),
        );
      }
    }

    _disc(c, p(top, s), w * .065, topIce, paddle: true);
    _disc(c, p(bottom, s), w * .065, bottomIce, paddle: true);
    _disc(c, puckPx, w * .035, const Color(0xFFF7F9ED), paddle: false);
    c.restore();
  }

  void _goal(Canvas c, Size s, bool topGoal, Color color) {
    final edge = topGoal ? 0.0 : s.height;
    final post =
        topGoal ? s.height * _goalPostDepth : s.height * (1 - _goalPostDepth);
    final far = post + (post - edge) * .45;
    final left = s.width * _goalLeft;
    final right = s.width * _goalRight;
    final mouth = Rect.fromPoints(Offset(left, edge), Offset(right, far));
    c.drawRect(mouth, Paint()..color = color.withAlpha(35));
    final net = Paint()
      ..color = color.withAlpha(108)
      ..strokeWidth = 1;
    for (int i = 1; i < 10; i++) {
      final x = left + (right - left) * i / 10;
      c.drawLine(Offset(x, edge), Offset(x, far), net);
    }
    for (int i = 1; i < 4; i++) {
      final y = edge + (far - edge) * i / 4;
      c.drawLine(Offset(left, y), Offset(right, y), net);
    }
    final rail = Paint()
      ..color = color
      ..strokeWidth = max(2.0, s.width * .012)
      ..strokeCap = StrokeCap.round;
    c.drawLine(Offset(left, edge), Offset(left, far), rail);
    c.drawLine(Offset(right, edge), Offset(right, far), rail);
    c.drawLine(Offset(left, far), Offset(right, far), rail);
    for (final x in [left, right]) {
      c.drawCircle(Offset(x, post), rail.strokeWidth * .95,
          Paint()..color = const Color(0xFFD7EAF6));
    }
  }

  void _disc(Canvas c, Offset center, double r, Color color,
      {required bool paddle}) {
    final edge = Rect.fromCircle(center: center, radius: r);
    c.drawCircle(center.translate(0, r * .19), r,
        Paint()..color = const Color(0x99040810));
    c.drawCircle(
        center,
        r,
        Paint()
          ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFFF5F7FC),
                color,
                Color.lerp(color, _inkIce, .52)!,
              ]).createShader(edge));
    c.drawCircle(
        center, r * .79, Paint()..color = Color.lerp(color, _inkIce, .65)!);
    c.drawCircle(
        center.translate(0, -r * .12),
        r * (paddle ? .55 : .64),
        Paint()
          ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                color,
                Color.lerp(color, _inkIce, .27)!,
              ]).createShader(edge));
    if (paddle) {
      c.drawCircle(center.translate(0, -r * .14), r * .25,
          Paint()..color = const Color(0xAFFFFFFF));
    }
  }

  @override
  bool shouldRepaint(covariant _HockeyPainter old) =>
      bottomIsHost != old.bottomIsHost ||
      puck != old.puck ||
      bottom != old.bottom ||
      top != old.top ||
      velocity != old.velocity;
}
