import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/audio_feedback.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import 'road_contact.dart';
import 'road_scene_geometry.dart';
import 'road_scene_painter.dart';
import 'road_speed_control.dart';
import 'road_steering_motion.dart';
import '../arcade/arcade_timing.dart';

class RetroRoadGameScreen extends StatefulWidget {
  const RetroRoadGameScreen({super.key, this.networkCore});
  final LocalNetworkCore? networkCore;
  @override
  State<RetroRoadGameScreen> createState() => _RetroRoadGameScreenState();
}

enum _Weather { day, sunset, night, fog, snow, rain }

extension on _Weather {
  String get label => switch (this) {
        _Weather.day => 'نهار',
        _Weather.sunset => 'غروب',
        _Weather.night => 'ليل',
        _Weather.fog => 'ضباب',
        _Weather.snow => 'ثلج',
        _Weather.rain => 'مطر',
      };
  double get steering => switch (this) {
        _Weather.snow => 1.45,
        _Weather.rain => 1.22,
        _ => 1.0,
      };
}

class _Traffic {
  _Traffic(this.x, this.y, this.lane, this.factor);
  double x, y;
  final int lane;
  final double factor;
}

class _RetroRoadGameScreenState extends State<RetroRoadGameScreen>
    with WidgetsBindingObserver {
  final Random rnd = Random();
  late final GameFlightEngine _motor;
  bool _foreground = true;
  final _steering = RoadSteeringMotion(response: 24);
  final _guestSteering = RoadSteeringMotion(response: 24);
  double? _guestAim;
  final _pace = RoadSpeedControl();
  var _cruiseProfile = RoadCruiseProfile.standard;
  final _keyboardPedals = <bool>{};
  final _pedalPointers = <bool, int>{};
  final _pedalPulses = <bool, Timer>{};
  GameFeedbackCancellation _feedback = GameFeedbackCancellation();
  Timer? _effectTimer;

  double get _trafficSpeed =>
      min(.020, .0068 + day * .0008 + distance / 220000);

  void _syncMotor() {
    _motor.setFlying(
      _foreground && running && !localCrashed,
      playbackRate: RoadSpeedControl.engineRate(speed),
    );
  }

  bool _pedalDown(bool braking) =>
      _pedalPointers.containsKey(braking) ||
      _pedalPulses.containsKey(braking) ||
      _keyboardPedals.contains(braking);

  bool get _canUsePedal =>
      running && !localCrashed && !isNetworkGame && _foreground;

  void _pressPedal(bool braking, int pointer) {
    if (!_canUsePedal || _pedalPointers.containsKey(braking)) return;
    setState(() => _pedalPointers[braking] = pointer);
  }

  void _releasePedal(bool braking, int pointer) {
    if (_pedalPointers[braking] != pointer) return;
    setState(() => _pedalPointers.remove(braking));
  }

  void _pulsePedal(bool braking) {
    if (!_canUsePedal) return;
    _pedalPulses.remove(braking)?.cancel();
    setState(() {
      _pedalPulses[braking] = Timer(const Duration(milliseconds: 350), () {
        if (mounted) setState(() => _pedalPulses.remove(braking));
      });
    });
  }

  void _resetPedals() {
    _pedalPointers.clear();
    _keyboardPedals.clear();
    for (final timer in _pedalPulses.values) {
      timer.cancel();
    }
    _pedalPulses.clear();
  }

  void _resetFeedback() {
    _feedback.cancel();
    _feedback = GameFeedbackCancellation();
    if (!_foreground) _feedback.cancel();
  }

  void _clearEffect() {
    _effectTimer?.cancel();
    _effectTimer = null;
    effectText = '';
    effectVisible = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (mounted) {
      setState(() {
        if (!_foreground) _resetPedals();
      });
    }
    _resetFeedback();
    if (!isNetworkGame && running) {
      if (_foreground) {
        simulationClock.start();
        lastSimulationMicros = simulationClock.elapsedMicroseconds;
        _scheduleTick();
      } else {
        timer?.cancel();
        simulationClock.stop();
      }
    }
    _syncMotor();
  }

  Timer? timer;
  double playerX = .5, remoteX = .5, speed = .0068;
  int score = 0, distance = 0, day = 1, passed = 0, best = 0, scoreTick = 0;
  bool running = false,
      gameOver = false,
      localCrashed = false,
      remoteCrashed = false;
  String resultText = '';
  String effectText = '';
  bool effectVisible = false;
  StreamSubscription<NetworkMessage>? networkSub;
  int syncTick = 0;
  final Stopwatch simulationClock = Stopwatch();
  int lastSimulationMicros = 0;
  double tickCarry = 0;

  bool get isNetworkGame => widget.networkCore != null;
  bool get isHost => widget.networkCore?.state.mode == LocalNetworkMode.host;
  String get localPlayerId => widget.networkCore?.localPlayerId ?? 'local';
  _Weather weather = _Weather.day, lastWeather = _Weather.day;
  final List<_Traffic> cars = [];

  @override
  void initState() {
    super.initState();
    _motor = GameFlightEngine(road: true);
    WidgetsBinding.instance.addObserver(this);
    if (isNetworkGame)
      networkSub = widget.networkCore!.messages.listen(_onNetworkMessage);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _motor.dispose();
    _resetPedals();
    _feedback.cancel();
    _effectTimer?.cancel();
    networkSub?.cancel();
    timer?.cancel();
    simulationClock.stop();
    super.dispose();
  }

  void start() {
    if (isNetworkGame && !isHost) {
      widget.networkCore?.sendMove(<String, dynamic>{
        'action': 'road_start_request',
      }, senderId: localPlayerId);
      return;
    }
    timer?.cancel();
    _resetFeedback();
    _steering.reset();
    _guestSteering.reset();
    _guestAim = null;
    _pace.reset();
    _resetPedals();
    simulationClock
      ..reset()
      ..start();
    lastSimulationMicros = 0;
    tickCarry = 0;
    setState(() {
      playerX = .5;
      remoteX = .5;
      speed = isNetworkGame ? .0068 : _pace.pace;
      score = 0;
      distance = 0;
      day = 1;
      passed = 0;
      scoreTick = 0;
      running = true;
      gameOver = false;
      localCrashed = false;
      remoteCrashed = false;
      resultText = '';
      _clearEffect();
      weather = _Weather.day;
      lastWeather = _Weather.day;
      cars.clear();
    });
    _syncMotor();
    _scheduleTick();
    if (isNetworkGame && isHost) _sendState('road_start');
  }

  void _scheduleTick() {
    timer?.cancel();
    timer = Timer.periodic(const Duration(milliseconds: 30), (_) => tick());
  }

  void tick() {
    if (!running || (!_foreground && !isNetworkGame)) return;
    if (isNetworkGame && !isHost) return;
    final now = simulationClock.elapsedMicroseconds;
    final elapsed = lastSimulationMicros == 0
        ? 0.03
        : (now - lastSimulationMicros) / 1000000;
    lastSimulationMicros = now;
    final step = ArcadeTiming.tickScale(elapsed);
    // The local pace advances the scenery, score, and spawn clock together,
    // preserving traffic density. Multiplayer still uses the original clock.
    if (!isNetworkGame) {
      speed = _pace.step(
        seconds: step * ArcadeTiming.referenceSeconds,
        racePace: _trafficSpeed,
        throttle: _pedalDown(false),
        brake: _pedalDown(true),
        profile: _cruiseProfile,
      );
    }
    final worldStep =
        isNetworkGame ? step : step * (_pace.travelPace / _trafficSpeed);
    tickCarry += worldStep;
    final wholeTicks = tickCarry.floor();
    tickCarry -= wholeTicks;
    var event = 0;
    distance += wholeTicks;
    scoreTick += wholeTicks;
    while (scoreTick >= 10) {
      score++;
      scoreTick -= 10;
    }
    if (isNetworkGame) speed = _trafficSpeed;
    updateWeather();
    if (weather != lastWeather) {
      event = 2;
      lastWeather = weather;
    }

    // Exact traffic generation from the tested carsgame Retro Road.
    final spawn = .018 + min(.014, day * .0022);
    if (rnd.nextDouble() < ArcadeTiming.scaledProbability(spawn, worldStep)) {
      const lanes = [.28, .40, .52, .64, .76];
      final lane = rnd.nextInt(lanes.length);
      cars.add(
        _Traffic(
          lanes[lane] + (rnd.nextDouble() - .5) * .020,
          -.10,
          lane,
          .70 + rnd.nextDouble() * .42,
        ),
      );
    }

    final travel = (isNetworkGame ? speed : _pace.travelPace) * step;
    for (final car in cars) {
      car.y += travel * car.factor;
    }
    // Both seats follow the same swept world trajectory on the host.
    // Network controls specify a target, never a collision coordinate.
    double? advance(RoadSteeringMotion carSteering) {
      double? firstImpact;
      carSteering.step(
        step * ArcadeTiming.referenceSeconds,
        grip: 1 / weather.steering,
        onSegment: (x0, x1, t0, t1) {
          if (firstImpact != null) return;
          for (final car in cars) {
            final movement = travel * car.factor;
            final fraction = roadFirstContact(
              previousPlayerX: x0,
              playerX: x1,
              carX: car.x,
              previousCarY: car.y - movement * (1 - t0),
              carY: car.y - movement * (1 - t1),
            );
            if (fraction == null) continue;
            final impact = t0 + fraction * (t1 - t0);
            final previous = firstImpact;
            if (previous == null || impact < previous) firstImpact = impact;
          }
        },
      );
      return firstImpact;
    }

    final ownImpact = advance(_steering);
    playerX = _steering.position;
    final guestImpact = isNetworkGame ? advance(_guestSteering) : null;
    if (isNetworkGame) remoteX = _guestSteering.position;
    final before = cars.length;
    cars.removeWhere((c) => c.y > 1.15);
    final removed = before - cars.length;
    if (removed > 0) {
      passed += removed;
      score += removed * 100;
      event = 1;
    }

    if (passed >= 40) {
      day++;
      passed = 0;
      cars.clear();
      score += 750;
      event = 3;
    }

    if (isNetworkGame) {
      // Pick the first contact on the shared host timeline, not every hit
      // between two redraws. Allow for floating-point round-off on a true tie.
      const tieEpsilon = 1e-8;
      if (!localCrashed &&
          ownImpact != null &&
          (guestImpact == null || ownImpact <= guestImpact + tieEpsilon)) {
        localCrashed = true;
        event = 4;
      }
      if (!remoteCrashed &&
          guestImpact != null &&
          (ownImpact == null || guestImpact <= ownImpact + tieEpsilon)) {
        remoteCrashed = true;
        event = 4;
      }
      if (localCrashed || remoteCrashed) {
        running = false;
        gameOver = true;
        timer?.cancel();
        simulationClock.stop();
        resultText = localCrashed && remoteCrashed
            ? 'تعادل — اصطدمتما معًا'
            : (localCrashed ? 'فاز اللاعب الآخر' : 'فزت بالسباق');
      }
    } else if (ownImpact != null) {
      running = false;
      gameOver = true;
      best = max(best, score);
      _resetPedals();
      timer?.cancel();
      simulationClock.stop();
      event = 4;
    }

    if (event == 4) {
      _announceFinish();
    } else if (event == 3) {
      _showEffect('🏁 يوم جديد!');
      GameFeedback.win(GameAudioTheme.road, _feedback);
    } else if (event == 2) {
      _showEffect('🌦 ' + weather.label);
      GameFeedback.tap(GameAudioTheme.road, _feedback);
    } else if (event == 1 && (!isNetworkGame || passed % 5 == 0)) {
      GameFeedback.capture(GameAudioTheme.road, _feedback);
    }
    if (isNetworkGame && isHost) {
      if (++syncTick % 2 == 0 || !running) _sendState('road_state');
    }
    _syncMotor();
    if (mounted) setState(() {});
  }

  void updateWeather() {
    final p = passed / 40;
    weather = p < .16
        ? _Weather.day
        : p < .31
            ? _Weather.sunset
            : p < .47
                ? _Weather.night
                : p < .63
                    ? _Weather.fog
                    : p < .81
                        ? _Weather.snow
                        : _Weather.rain;
  }

  bool hasCrashAt(double x) =>
      cars.any((car) => roadContactAt(x, car.x, car.y));

  bool get _canSteer => _foreground && running && !localCrashed;

  KeyEventResult _driveByKeyboard(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (!_canSteer) return KeyEventResult.ignored;
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        move(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (!_canUsePedal) return KeyEventResult.ignored;
      final brake = key == LogicalKeyboardKey.arrowDown;
      if (event is KeyDownEvent && !_keyboardPedals.contains(brake)) {
        setState(() => _keyboardPedals.add(brake));
      } else if (event is KeyUpEvent && _keyboardPedals.contains(brake)) {
        setState(() => _keyboardPedals.remove(brake));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void move(double dir) {
    if (!_canSteer) return;
    final base =
        !isNetworkGame || isHost ? _steering.target : (_guestAim ?? playerX);
    _steerTo(base + dir * (isNetworkGame ? .034 : .111) * weather.steering);
  }

  void dragRoad(double dx, double width) {
    if (!_canSteer || width <= 0) return;
    _steerTo(dx / width);
  }

  void _steerTo(double target) {
    if (!target.isFinite) return;
    if (!isNetworkGame || isHost) {
      _steering.aimAt(target);
      return;
    }
    final x = target.clamp(.16, .84);
    setState(() => _guestAim = x);
    widget.networkCore?.sendMove(<String, dynamic>{
      'action': 'road_control',
      'x': x,
    }, senderId: localPlayerId);
  }

  void _sendState(String action) {
    widget.networkCore?.sendMove(<String, dynamic>{
      'action': action,
      'playerX': playerX,
      'remoteX': remoteX,
      'score': score,
      'distance': distance,
      'day': day,
      'passed': passed,
      'weather': weather.index,
      'running': running,
      'gameOver': gameOver,
      'localCrashed': localCrashed,
      'remoteCrashed': remoteCrashed,
      'resultText': resultText,
      'cars': cars
          .map(
            (e) => <String, dynamic>{
              'x': e.x,
              'y': e.y,
              'lane': e.lane,
              'factor': e.factor,
            },
          )
          .toList(),
    }, senderId: localPlayerId);
  }

  void _onNetworkMessage(NetworkMessage m) {
    if (!mounted ||
        m.senderId == localPlayerId ||
        m.type != NetworkMessageType.move) return;
    final action = m.payload['action']?.toString();
    if (action == 'road_start_request' && isHost) {
      start();
      return;
    }
    if (action == 'road_control' && isHost) {
      // Late controls must not alter the final pose or pre-start state.
      if (!running || gameOver || localCrashed || remoteCrashed) return;
      final x = _finiteRoadNumber(m.payload['x']);
      if (x != null) _guestSteering.aimAt(x);
      return;
    }
    if ((action == 'road_state' || action == 'road_start') && !isHost) {
      final rawCars = m.payload['cars'] ?? const [];
      if (rawCars is! List) return;
      final nextCars = <_Traffic>[];
      for (final entry in rawCars) {
        if (entry is! Map) return;
        final x = _finiteRoadNumber(entry['x']);
        final y = _finiteRoadNumber(entry['y']);
        final lane = _finiteRoadNumber(entry['lane']);
        final factor = _finiteRoadNumber(entry['factor']);
        if (x == null || y == null || lane == null || factor == null) return;
        if (lane != lane.truncate() || lane < 0 || lane > 4 || factor <= 0) {
          return;
        }
        nextCars.add(_Traffic(x, y, lane.toInt(), factor));
      }
      for (final key in [
        'remoteX',
        'playerX',
        'score',
        'distance',
        'day',
        'passed',
        'weather'
      ]) {
        final raw = m.payload[key];
        if (raw != null && _finiteRoadNumber(raw) == null) return;
      }
      final oldWeather = weather;
      final oldDay = day;
      final wasGameOver = gameOver;
      final newRace = action == 'road_start';
      if (newRace) _resetFeedback();
      setState(() {
        if (newRace) _clearEffect();
        playerX = ((m.payload['remoteX'] as num?)?.toDouble() ?? playerX).clamp(
          .16,
          .84,
        );
        remoteX = ((m.payload['playerX'] as num?)?.toDouble() ?? remoteX).clamp(
          .16,
          .84,
        );
        _steering.reset(playerX);
        _guestSteering.reset(remoteX);
        score = (m.payload['score'] as num?)?.toInt() ?? score;
        distance = (m.payload['distance'] as num?)?.toInt() ?? distance;
        day = (m.payload['day'] as num?)?.toInt() ?? day;
        passed = (m.payload['passed'] as num?)?.toInt() ?? passed;
        speed = _trafficSpeed;
        final wi = (m.payload['weather'] as num?)?.toInt() ?? 0;
        weather = _Weather.values[wi.clamp(0, _Weather.values.length - 1)];
        running = m.payload['running'] == true;
        gameOver = m.payload['gameOver'] == true;
        if (newRace || !running || gameOver) _guestAim = null;
        localCrashed = m.payload['remoteCrashed'] == true;
        remoteCrashed = m.payload['localCrashed'] == true;
        final hostText = (m.payload['resultText'] ?? '').toString();
        resultText = hostText == 'فزت بالسباق'
            ? 'فاز اللاعب الآخر'
            : hostText == 'فاز اللاعب الآخر'
                ? 'فزت بالسباق'
                : hostText;
        cars
          ..clear()
          ..addAll(nextCars);
      });
      _syncMotor();
      if (!wasGameOver && gameOver) {
        _announceFinish();
      } else if (day > oldDay) {
        _showEffect('🏁 يوم جديد!');
        GameFeedback.win(GameAudioTheme.road, _feedback);
      } else if (weather != oldWeather) {
        _showEffect('🌦 ' + weather.label);
        GameFeedback.tap(GameAudioTheme.road, _feedback);
      }
    }
  }

  double? _finiteRoadNumber(Object? value) {
    if (value is! num || !value.isFinite) return null;
    return value.toDouble();
  }

  void _announceFinish() {
    if (resultText.startsWith('تعادل')) {
      _showEffect('💥 اصطدام الطرفين');
      GameFeedback.tap(GameAudioTheme.road, _feedback);
    } else if (resultText == 'فزت بالسباق') {
      _showEffect('🏁 فوز!');
      GameFeedback.win(GameAudioTheme.road, _feedback);
    } else {
      _showEffect('💥 حادث!');
      GameFeedback.lose(GameAudioTheme.road, _feedback);
    }
  }

  void _showEffect(String text) {
    if (!mounted) return;
    _effectTimer?.cancel();
    setState(() {
      effectText = text;
      effectVisible = true;
    });
    _effectTimer = Timer(const Duration(milliseconds: 460), () {
      _effectTimer = null;
      if (mounted) setState(() => effectVisible = false);
    });
  }

  @override
  Widget build(BuildContext context) => Focus(
        autofocus: true,
        onKeyEvent: _driveByKeyboard,
        onFocusChange: (focused) {
          if (mounted && !focused && _keyboardPedals.isNotEmpty) {
            setState(_keyboardPedals.clear);
          }
        },
        child: _buildScreen(context),
      );

  Widget _buildScreen(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 400;
    final progress = (passed / 40).clamp(0.0, 1.0);
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F5),
      appBar: AppBar(
        toolbarHeight: compact ? 36 : 48,
        title: const Text(
          'طريق التحمل',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        backgroundColor: const Color(0xFFF1F5F5),
        foregroundColor: const Color(0xFF243D4A),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _stat('النقاط', score),
                      _stat('اليوم', day),
                      if (!isNetworkGame) _cruiseControl(),
                      _stat('الأفضل', best),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 4,
                            backgroundColor: const Color(0xFFD8E3E5),
                            color: const Color(0xFF398D96),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        weather.label,
                        style: const TextStyle(
                          color: Color(0xFF496470),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 10),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                ),
                child: LayoutBuilder(
                  builder: (context, roadBox) {
                    final geometry = RoadSceneGeometry(
                      Size(roadBox.maxWidth, roadBox.maxHeight),
                    );
                    void touch(Offset point) => dragRoad(
                          geometry.worldXForTouch(point.dx) * roadBox.maxWidth,
                          roadBox.maxWidth,
                        );
                    return Stack(
                      children: [
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanDown: (d) => touch(d.localPosition),
                            onPanUpdate: (d) => touch(d.localPosition),
                            child: TweenAnimationBuilder<double>(
                              tween: Tween<double>(begin: .5, end: playerX),
                              duration: const Duration(milliseconds: 190),
                              builder: (context, settlingX, child) =>
                                  RepaintBoundary(
                                child: CustomPaint(
                                  key: const ValueKey('road-scene'),
                                  size: Size.infinite,
                                  painter: RoadScenePainter(
                                    playerX: playerX,
                                    localIsHost: !isNetworkGame || isHost,
                                    opponentX: isNetworkGame ? remoteX : null,
                                    traffic: cars
                                        .map(
                                          (c) => RoadTrafficVisual(
                                            c.x,
                                            c.y,
                                            c.lane,
                                          ),
                                        )
                                        .toList(),
                                    weather:
                                        RoadSceneWeather.values[weather.index],
                                    travel: distance + tickCarry,
                                    steer: !isNetworkGame || isHost
                                        ? _steering.lean
                                        : (playerX - settlingX) * 1.5,
                                    aimX: running && isNetworkGame
                                        ? (isHost
                                            ? _steering.target
                                            : _guestAim)
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: effectVisible ? 1 : 0,
                              duration: const Duration(milliseconds: 120),
                              child: Align(
                                alignment: const Alignment(0, -.55),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xEA253E4C),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    effectText,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (!running)
                          Positioned.fill(
                            child: Center(
                              child: SingleChildScrollView(
                                child: Container(
                                  margin: const EdgeInsets.all(12),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 12,
                                  ),
                                  constraints: const BoxConstraints(
                                    maxWidth: 340,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xF0F5F8F6),
                                    borderRadius: BorderRadius.circular(18),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x260C2531),
                                        blurRadius: 20,
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        gameOver
                                            ? 'انتهى السباق'
                                            : 'جاهز للطريق؟',
                                        style: const TextStyle(
                                          color: Color(0xFF243D4A),
                                          fontSize: 21,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 5),
                                      Text(
                                        gameOver
                                            ? (isNetworkGame
                                                ? resultText
                                                : 'نقاطك: $score')
                                            : (isNetworkGame
                                                ? 'سباق مباشر: تجنب السيارات وابقَ آخر سيارة'
                                                : 'اختر وتيرة من عداد السرعة، واضغط مطولًا للتسارع أو الفرملة. تجاوز 40 سيارة لتنتقل إلى يوم جديد'),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Color(0xFF4F6671),
                                          fontSize: 12,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      FilledButton.icon(
                                        onPressed: start,
                                        icon: const Icon(
                                          Icons.play_arrow_rounded,
                                        ),
                                        label: Text(
                                          gameOver ? 'إعادة اللعب' : 'ابدأ',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Row(
                // A driving position is physical, not a reading direction.
                textDirection: TextDirection.ltr,
                children: [
                  Expanded(
                    child: _direction(-1),
                  ),
                  if (!isNetworkGame) ...[
                    const SizedBox(width: 6),
                    Expanded(child: _pedal(true)),
                    const SizedBox(width: 6),
                    Expanded(child: _pedal(false)),
                    const SizedBox(width: 6),
                  ] else
                    const SizedBox(width: 10),
                  Expanded(
                    child: _direction(1),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _direction(int direction) {
    final right = direction == 1;
    final onPressed = _canSteer ? () => move(direction.toDouble()) : null;
    final icon = Icon(
      right ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
      textDirection: TextDirection.ltr,
      size: isNetworkGame ? 18 : 15,
    );
    final label = Text(right ? 'يمين' : 'يسار');
    if (isNetworkGame) {
      return FilledButton.icon(onPressed: onPressed, icon: icon, label: label);
    }
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(padding: EdgeInsets.zero),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          icon,
          const SizedBox(width: 3),
          label,
        ]),
      ),
    );
  }

  Widget _pedal(bool braking) {
    final enabled = _canUsePedal;
    final pressed = _pedalDown(braking);
    final label = braking ? 'فرامل' : 'تسارع';
    final color = braking ? const Color(0xFF9F2348) : const Color(0xFF006C55);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      onTap: enabled ? () => _pulsePedal(braking) : null,
      child: ExcludeSemantics(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) => _pressPedal(braking, event.pointer),
          onPointerUp: (event) => _releasePedal(braking, event.pointer),
          onPointerCancel: (event) => _releasePedal(braking, event.pointer),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            alignment: Alignment.center,
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: !enabled
                  ? const Color(0xFFDCE6E8)
                  : Color.lerp(color, Colors.black, pressed ? .28 : 0),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: pressed ? Colors.white70 : Colors.transparent,
                width: 2,
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                  braking ? Icons.compress_rounded : Icons.speed_rounded,
                  color: enabled ? Colors.white : const Color(0xFF405662),
                  size: 15,
                ),
                const SizedBox(width: 3),
                Text(label,
                    style: TextStyle(
                      color: enabled ? Colors.white : const Color(0xFF405662),
                      fontWeight: FontWeight.w700,
                    )),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  static String _cruiseLabel(RoadCruiseProfile profile) => switch (profile) {
        RoadCruiseProfile.relaxed => 'هادئ',
        RoadCruiseProfile.standard => 'متوازن',
        RoadCruiseProfile.sport => 'رياضي',
      };

  Widget _cruiseControl() => Expanded(
        child: PopupMenuButton<RoadCruiseProfile>(
          key: const ValueKey('road-cruise-profile'),
          tooltip: 'وتيرة القيادة: ${_cruiseLabel(_cruiseProfile)}',
          initialValue: _cruiseProfile,
          onSelected: (profile) => setState(() => _cruiseProfile = profile),
          itemBuilder: (context) => [
            for (final profile in RoadCruiseProfile.values)
              CheckedPopupMenuItem(
                value: profile,
                checked: profile == _cruiseProfile,
                child: Text(_cruiseLabel(profile)),
              ),
          ],
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(minHeight: 40),
            decoration: BoxDecoration(
              color: const Color(0xFFD4F6EF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'السرعة ${(speed * 10000).round()}',
                    style: const TextStyle(
                      color: Color(0xFF005144),
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Icon(Icons.expand_more_rounded,
                      size: 15, color: Color(0xFF005144)),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _stat(String label, int value) => Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            '$label: $value',
            style: const TextStyle(
              color: Color(0xFF243D4A),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
}
