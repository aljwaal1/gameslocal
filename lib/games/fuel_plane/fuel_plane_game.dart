import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/audio_feedback.dart';
import '../../core/app_settings.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import '../arcade/arcade_timing.dart';
import 'plane_campaign.dart';
import 'plane_scene_geometry.dart';
import 'plane_scene_motion.dart';
import 'plane_scene_painter.dart';
import 'plane_stage_scenery.dart';

class FuelPlaneGameScreen extends StatefulWidget {
  const FuelPlaneGameScreen({super.key, this.networkCore});
  final LocalNetworkCore? networkCore;
  @override
  State<FuelPlaneGameScreen> createState() => _FuelPlaneGameScreenState();
}

class _Obj {
  _Obj({
    required this.x,
    required this.y,
    required this.type,
    this.velocityX = 0,
    this.dodgeOnly = false,
    required this.size,
  });
  double x, y;
  late double previousX, previousY;
  final PlaneObstacleKind type;
  final double size;
  final double velocityX;
  final bool dodgeOnly;
}

class _Bullet {
  _Bullet(this.x, this.y, {this.remote = false});
  double x, y;
  late double previousY;
  final bool remote;
}

// Sweep the projectile through the original square hitbox in the moving
// obstacle's frame of reference. A long step can cross the whole hitbox.
double? _bulletHitProgress(_Bullet bullet, _Obj obstacle) {
  var entry = 0.0, exit = 1.0;
  bool clipAxis(double begin, double end) {
    final change = end - begin;
    if (change == 0) return begin.abs() < obstacle.size;
    final a = (-obstacle.size - begin) / change;
    final b = (obstacle.size - begin) / change;
    entry = max(entry, min(a, b));
    exit = min(exit, max(a, b));
    return entry < exit;
  }

  return clipAxis(bullet.x - obstacle.previousX, bullet.x - obstacle.x) &&
          clipAxis(bullet.previousY - obstacle.previousY, bullet.y - obstacle.y)
      ? entry
      : null;
}

class _FuelPlaneGameScreenState extends State<FuelPlaneGameScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final Random rnd = Random();
  PlaneCampaign _campaign = PlaneCampaign();
  double? _gestureStartY;
  bool _boost = false, _awaitingContinue = false;
  int _fuelCheckpoint = 105, _crossingCheckpoint = 85;
  int _dodgeCheckpoint = 120, _dodgeWave = 0;

  // Ordered, bounded formations. Even the paired waves leave a corridor
  // wider than a plane. There is no homing or player-position targeting.
  static const _dodgePatterns = <List<double>>[
    [.5],
    [.26, .74],
    [.34],
    [.66],
    [.24, .56],
    [.44, .76],
  ];
  double _gateY = -.08;
  double get _tank => isNetworkGame ? 100 : PlaneCampaign.tank;
  bool get _boosting => !isNetworkGame && _boost;

  late final GameFlightEngine _engine;
  GameFeedbackCancellation _feedback = GameFeedbackCancellation();
  bool _foreground = true;
  bool _awaitingAudioSnapshot = false;
  StreamSubscription<LocalNetworkState>? _networkAudioSub;
  GameFeedbackCancellation? _fuelAlarmLifetime;
  Timer? _fuelAlarmTimer;
  static const _fuelAlarmInterval = Duration(seconds: 3);

  void _newFeedbackLifetime() {
    _feedback.cancel();
    _feedback = GameFeedbackCancellation();
    if (!_foreground) _feedback.cancel();
  }

  void _onFeedbackSettingsChanged() {
    _newFeedbackLifetime();
    _syncFuelAlarm();
  }

  bool get _canPlayMatchAudio {
    final status = widget.networkCore?.state.status;
    return status != LocalNetworkStatus.disconnected &&
        status != LocalNetworkStatus.error &&
        !_awaitingAudioSnapshot;
  }

  void _onNetworkAudioState(LocalNetworkState state) {
    if (!mounted) return;
    if (state.status == LocalNetworkStatus.disconnected ||
        state.status == LocalNetworkStatus.error) {
      if (!isHost) _awaitingAudioSnapshot = true;
    }
    _syncEngine();
  }

  bool get _shouldSoundFuelAlarm {
    return mounted &&
        _foreground &&
        running &&
        alive &&
        fuel > 0 &&
        _criticalFuel &&
        _canPlayMatchAudio &&
        AppSettingsController.instance.soundEnabled;
  }

  void _stopFuelAlarm() {
    _fuelAlarmTimer?.cancel();
    _fuelAlarmTimer = null;
    _fuelAlarmLifetime?.cancel();
    _fuelAlarmLifetime = null;
  }

  void _syncFuelAlarm() {
    if (!_shouldSoundFuelAlarm) {
      _stopFuelAlarm();
      return;
    }
    if (_fuelAlarmTimer != null) return;
    final lifetime = _fuelAlarmLifetime = GameFeedbackCancellation();
    _fuelAlarmTimer = Timer.periodic(_fuelAlarmInterval, (_) {
      if (_shouldSoundFuelAlarm) {
        unawaited(GameFeedback.planeLowFuelAlarm(lifetime));
      } else {
        _stopFuelAlarm();
      }
    });
    unawaited(GameFeedback.planeLowFuelAlarm(lifetime));
  }

  void _syncEngine() {
    _engine.setFlying(
      _foreground && running && alive && _canPlayMatchAudio,
      playbackRate: _boosting ? 1.18 : 1,
      ducked: _criticalFuel,
    );
    _syncFuelAlarm();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _newFeedbackLifetime();
    if (!_foreground) {
      _clearFlightGesture();
      timer?.cancel();
      simulationClock.stop();
    } else if (running && (!isNetworkGame || isHost)) {
      simulationClock.start();
      lastSimulationMicros = simulationClock.elapsedMicroseconds;
      timer?.cancel();
      timer = Timer.periodic(const Duration(milliseconds: 30), (_) => tick());
    }
    _syncEngine();
  }

  Timer? timer;
  Timer? _effectTimer;
  late final PlaneSceneMotion _motion;
  double planeX = .5,
      remoteX = .5,
      fuel = PlaneCampaign.tank,
      remoteFuel = 100,
      speed = .0065;
  int score = 0,
      remoteScore = 0,
      distance = 0,
      level = 1,
      best = 0,
      fireCooldown = 0,
      remoteFireCooldown = 0,
      scoreTick = 0;
  bool running = false, gameOver = false, alive = true, remoteAlive = true;
  int networkMode = 0; // 0 مواجهة، 1 تعاون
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
  final List<_Obj> objects = [];
  final List<_Bullet> bullets = [];

  @override
  void initState() {
    super.initState();
    fuel = _tank;
    _motion = PlaneSceneMotion(this);
    _engine = GameFlightEngine();
    WidgetsBinding.instance.addObserver(this);
    AppSettingsController.instance.addListener(_onFeedbackSettingsChanged);
    final network = widget.networkCore;
    if (network != null) {
      networkSub = network.messages.listen(_onNetworkMessage);
      _networkAudioSub = network.stateStream.listen(_onNetworkAudioState);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettingsController.instance.removeListener(_onFeedbackSettingsChanged);
    _stopFuelAlarm();
    _feedback.cancel();
    _engine.dispose();
    networkSub?.cancel();
    _networkAudioSub?.cancel();
    timer?.cancel();
    simulationClock.stop();
    _effectTimer?.cancel();
    _motion.dispose();
    super.dispose();
  }

  void start() {
    if (isNetworkGame && !isHost) {
      widget.networkCore?.sendMove(<String, dynamic>{
        'action': 'plane_start_request',
      }, senderId: localPlayerId);
      return;
    }
    _newFeedbackLifetime();
    timer?.cancel();
    _effectTimer?.cancel();
    _motion.reset();
    simulationClock
      ..reset()
      ..start();
    lastSimulationMicros = 0;
    tickCarry = 0;
    setState(() {
      planeX = .5;
      remoteX = .5;
      _campaign = PlaneCampaign();
      _resetCheckpoint();
      _dodgeCheckpoint = 120;
      _dodgeWave = 0;
      _awaitingContinue = false;
      fuel = _tank;
      remoteFuel = 100;
      speed = .0065;
      score = 0;
      remoteScore = 0;
      distance = 0;
      level = 1;
      fireCooldown = 0;
      remoteFireCooldown = 0;
      scoreTick = 0;
      running = true;
      gameOver = false;
      alive = true;
      remoteAlive = true;
      resultText = '';
      effectVisible = false;
      objects.clear();
      bullets.clear();
    });
    timer = Timer.periodic(const Duration(milliseconds: 30), (_) => tick());
    _syncEngine();
    if (isNetworkGame && isHost) _sendState('plane_start');
  }

  void _resetCheckpoint() {
    _fuelCheckpoint = 105;
    _crossingCheckpoint = 85;
    _gateY = -.08;
    _boost = false;
    _gestureStartY = null;
  }

  void _continueFlight() {
    _newFeedbackLifetime();
    _motion.reset();
    simulationClock
      ..reset()
      ..start();
    lastSimulationMicros = 0;
    tickCarry = 0;
    setState(() {
      _resetCheckpoint();
      planeX = .5;
      fuel = _tank;
      fireCooldown = 0;
      objects.clear();
      bullets.clear();
      alive = true;
      running = true;
      _awaitingContinue = false;
      resultText = '';
      effectVisible = false;
    });
    timer = Timer.periodic(const Duration(milliseconds: 30), (_) => tick());
    _syncEngine();
  }

  void tick() {
    if (!running || !_foreground) return;
    if (isNetworkGame && !isHost) return;
    final now = simulationClock.elapsedMicroseconds;
    final elapsed = lastSimulationMicros == 0
        ? 0.03
        : (now - lastSimulationMicros) / 1000000;
    lastSimulationMicros = now;
    final step = ArcadeTiming.tickScale(elapsed);
    tickCarry += step;
    final wholeTicks = tickCarry.floor();
    tickCarry -= wholeTicks;
    var fired = false, hit = false, refueled = false, stageCleared = false;
    distance += wholeTicks;
    scoreTick += wholeTicks;
    while (scoreTick >= 12) {
      if (alive) score++;
      if (isNetworkGame && remoteAlive) remoteScore++;
      scoreTick -= 12;
    }
    if (alive) {
      fuel -= step *
          (isNetworkGame ? .045 : PlaneCampaign.fuelDrain(boosting: _boosting));
    }
    if (isNetworkGame && remoteAlive) remoteFuel -= .045 * step;
    level = isNetworkGame ? 1 + distance ~/ 1500 : _campaign.stage;
    speed = min(.018, .0065 + level * .0009);

    // In a two-player room, overlapping automatic fire should complement
    // steering, not replace it. Keep the solo cadence exactly as before.
    final shotInterval = (isNetworkGame
            ? 19 - min(4, level ~/ 2)
            : max(7, 14 - min(5, level ~/ 2)))
        .toInt();
    if (alive) {
      if (fireCooldown <= 0) {
        bullets.add(_Bullet(planeX, .745));
        _motion.fire();
        fireCooldown = shotInterval;
        fired = true;
      } else {
        fireCooldown -= wholeTicks;
      }
    }
    if (isNetworkGame && remoteAlive) {
      if (remoteFireCooldown <= 0) {
        bullets.add(_Bullet(remoteX, .745, remote: true));
        _motion.fire(remote: true);
        remoteFireCooldown = shotInterval;
      } else {
        remoteFireCooldown -= wholeTicks;
      }
    }

    final worldStep = step * PlaneCampaign.speedFactor(boosting: _boosting);
    if (!isNetworkGame) {
      _campaign.advance(step, boosting: _boosting);
      if (_campaign.gateReady) {
        _campaign.openGate();
        _gateY = min(.26, _gateY + speed * worldStep);
      } else {
        if (_campaign.travel >= _fuelCheckpoint) {
          objects.add(
            _Obj(
              x: .2 + rnd.nextDouble() * .6,
              y: -.08,
              type: PlaneObstacleKind.fuel,
              size: .064,
            ),
          );
          _fuelCheckpoint += 122;
        }
        if (_campaign.travel >= _crossingCheckpoint) {
          final fromLeft = rnd.nextBool();
          objects.add(
            _Obj(
              x: fromLeft ? -.08 : 1.08,
              y: .26,
              type: PlaneObstacleKind.crossing,
              size: .061,
              velocityX: (fromLeft ? 1 : -1) * (.012 + min(level, 6) * .001),
            ),
          );
          _crossingCheckpoint += 105;
        }
      }
    }

    if (isNetworkGame && distance >= _dodgeCheckpoint) {
      final lanePattern = _dodgePatterns[_dodgeWave % _dodgePatterns.length];
      for (final x in lanePattern) {
        objects.add(_Obj(
          x: x,
          y: -.08,
          type: PlaneObstacleKind.ship,
          size: .066,
          dodgeOnly: true,
        ));
      }
      _dodgeWave++;
      _dodgeCheckpoint = distance + 148 - min(48, (level - 1) * 8);
    }

    final spawn = .018 + min(.018, level * .002);
    if ((isNetworkGame || !_campaign.gateReady) &&
        rnd.nextDouble() < ArcadeTiming.scaledProbability(spawn, step)) {
      final roll = rnd.nextDouble();
      final type = roll < .25
          ? PlaneObstacleKind.fuel
          : (roll < .78 ? PlaneObstacleKind.ship : PlaneObstacleKind.enemy);
      objects.add(
        _Obj(
          x: .12 + rnd.nextDouble() * .76,
          y: -.08,
          type: type,
          size: type == PlaneObstacleKind.fuel ? .052 : .066,
        ),
      );
    }

    for (final o in objects) {
      o.previousX = o.x;
      o.previousY = o.y;
      if (o.type == PlaneObstacleKind.crossing) {
        o.x += o.velocityX * worldStep;
        o.y += speed * worldStep * .83;
      } else {
        o.y += speed * worldStep;
      }
    }
    for (final b in bullets) {
      b.previousY = b.y;
      b.y -= .040 * step;
    }
    objects.removeWhere((o) => o.y > 1.12 || o.x < -.15 || o.x > 1.15);
    bullets.removeWhere((b) => b.y < -.08);

    final hitObjects = <_Obj>[], hitBullets = <_Bullet>[];
    for (final b in bullets) {
      _Obj? target;
      var firstImpact = double.infinity;
      for (final o in objects) {
        if (o.type == PlaneObstacleKind.fuel || hitObjects.contains(o)) {
          continue;
        }
        final impact = _bulletHitProgress(b, o);
        // A long step may cross more than one object. Resolve the first
        // contact in world space, not the first item in the spawn list.
        if (impact != null &&
            (impact < firstImpact || (impact == firstImpact && o.dodgeOnly))) {
          target = o;
          firstImpact = impact;
        }
      }
      if (target == null) continue;
      hitBullets.add(b);
      if (target.dodgeOnly) continue; // Blocks fire without scoring.
      hitObjects.add(target);
      _motion.burst(
        target.previousX + (target.x - target.previousX) * firstImpact,
        target.previousY + (target.y - target.previousY) * firstImpact,
      );
      if (b.remote) {
        remoteScore += 75;
      } else {
        score += 75;
      }
      hit = true;
    }
    if (!isNetworkGame && _campaign.gateHealth > 0) {
      for (final bullet in bullets) {
        if (hitBullets.contains(bullet) || (bullet.y - _gateY).abs() >= .045)
          continue;
        hitBullets.add(bullet);
        if (_campaign.hitGate()) {
          _motion.burst(.5, _gateY, crash: true);
          score += 500;
          level = _campaign.stage;
          _fuelCheckpoint = 105;
          _crossingCheckpoint = 85;
          _gateY = -.08;
          fuel = min(_tank, fuel + PlaneCampaign.pickup);
          stageCleared = true;
          hit = true;
          break;
        }
      }
    }
    objects.removeWhere(hitObjects.contains);
    bullets.removeWhere(hitBullets.contains);

    final wasAlive = alive, wasRemoteAlive = remoteAlive;
    for (final o in List<_Obj>.of(objects)) {
      final reach = o.size * .92;
      if ((.82 - o.y).abs() >= reach) continue;
      final hostGap = (planeX - o.x).abs();
      final guestGap = (remoteX - o.x).abs();
      final hostContact = alive && hostGap < reach;
      final guestContact = isNetworkGame && remoteAlive && guestGap < reach;
      if (!hostContact && !guestContact) continue;

      if (o.type == PlaneObstacleKind.fuel) {
        // A pickup is consumed once. Prefer the closer seat; if centered
        // between both, help the plane with less fuel (host breaks exact ties).
        final aligned = (hostGap - guestGap).abs() < 1e-9;
        final giveHost = hostContact &&
            (!guestContact ||
                (aligned ? fuel <= remoteFuel : hostGap < guestGap));
        if (giveHost) {
          fuel = min(_tank, fuel + (isNetworkGame ? 22 : PlaneCampaign.pickup));
          score += 120;
        } else {
          remoteFuel = min(100, remoteFuel + 22);
          remoteScore += 120;
        }
        objects.remove(o);
        refueled = true;
      } else {
        // Hazards persist and can collide with both seats during the same tick.
        // Do not award a win by short-circuiting the guest's contact.
        if (hostContact) {
          fuel = 0;
          alive = false;
        }
        if (guestContact) {
          remoteFuel = 0;
          remoteAlive = false;
        }
      }
    }

    final fuelExhausted = alive && fuel <= 0;
    if (fuelExhausted) {
      fuel = 0;
      alive = false;
    }
    if (isNetworkGame && remoteAlive && remoteFuel <= 0) {
      remoteFuel = 0;
      remoteAlive = false;
    }

    _showCrashes(wasAlive: wasAlive, wasRemoteAlive: wasRemoteAlive);

    final shouldEnd = isNetworkGame
        ? (networkMode == 0
            ? (!alive || !remoteAlive)
            : (!alive && !remoteAlive))
        : !alive;
    if (shouldEnd) {
      running = false;
      _awaitingContinue = !isNetworkGame && _campaign.loseLife();
      gameOver = !_awaitingContinue;
      timer?.cancel();
      simulationClock.stop();
      best = max(best, score);
      if (isNetworkGame) {
        resultText = networkMode == 1
            ? 'انتهت المهمة التعاونية • مجموع النقاط ' +
                (score + remoteScore).toString()
            : (!alive && !remoteAlive
                ? 'تعادل'
                : (!alive ? 'فاز اللاعب الآخر' : 'فزت بالمواجهة'));
      } else {
        resultText = fuelExhausted ? 'نفد الوقود • انفجرت الطائرة' : '';
      }
      _showEffect('انتهت الجولة');
    }
    if (fired) GameFeedback.planeShot(_feedback);
    final crashed = (wasAlive && !alive) || (wasRemoteAlive && !remoteAlive);
    if (hit || crashed) GameFeedback.planeExplosion(_feedback);
    if (refueled) GameFeedback.planeRefuel(_feedback);
    if (shouldEnd &&
        isNetworkGame &&
        networkMode == 0 &&
        alive &&
        !remoteAlive) {
      GameFeedback.win(GameAudioTheme.plane, _feedback);
    }
    if (!shouldEnd) {
      if (stageCleared) {
        _showEffect('اجتزت المرحلة • +1 حياة');
      } else if (refueled) {
        _showEffect('وقود إضافي');
      } else if (hit) {
        _showEffect('إصابة!');
      }
    }
    _syncEngine();

    if (isNetworkGame && isHost && (++syncTick % 2 == 0 || shouldEnd)) {
      _sendState('plane_state');
    }
    if (mounted) setState(() {});
  }

  void setPlane(double dx, double width) {
    if (!running || width <= 0 || !alive) return;
    _moveLocalPlane(PlaneSceneGeometry(Size(width, 1)).worldXForTouch(dx));
  }

  void _moveLocalPlane(double x) {
    if (!_foreground || !running || !alive) return;
    _motion.turn(x - planeX);
    setState(() => planeX = x);
    if (isNetworkGame && !isHost) {
      widget.networkCore?.sendMove(<String, dynamic>{
        'action': 'plane_control',
        'x': planeX,
      }, senderId: localPlayerId);
    }
  }

  void _sendState(String action) {
    widget.networkCore?.sendMove(<String, dynamic>{
      'action': action,
      'mode': networkMode,
      'planeX': planeX,
      'remoteX': remoteX,
      'fuel': fuel,
      'remoteFuel': remoteFuel,
      'score': score,
      'remoteScore': remoteScore,
      'distance': distance,
      'level': level,
      'running': running,
      'gameOver': gameOver,
      'alive': alive,
      'remoteAlive': remoteAlive,
      'resultText': resultText,
      'objects': objects
          .map(
            (o) => <String, dynamic>{
              'x': o.x,
              'y': o.y,
              'type': o.type.index,
              'size': o.size,
              if (o.dodgeOnly) 'dodgeOnly': true,
              if (o.type == PlaneObstacleKind.crossing)
                'heading': o.velocityX > 0 ? 1 : -1,
            },
          )
          .toList(),
      'bullets': bullets
          .map((b) => <String, dynamic>{'x': b.x, 'y': b.y, 'remote': b.remote})
          .toList(),
    }, senderId: localPlayerId);
  }

  void _onNetworkMessage(NetworkMessage m) {
    if (!mounted ||
        m.senderId == localPlayerId ||
        m.type != NetworkMessageType.move) return;
    final action = m.payload['action']?.toString();
    if (action == 'plane_start_request' && isHost) {
      if (!running && _foreground) start();
      return;
    }
    if (action == 'plane_control' && isHost) {
      if (!running || !remoteAlive || !_foreground) return;
      final raw = m.payload['x'];
      if (raw is num && raw.isFinite) {
        final x = raw.toDouble();
        final next = x.clamp(.08, .92).toDouble();
        _motion.turn(next - remoteX, remote: true);
        setState(() => remoteX = next);
      }
      return;
    }
    if (action == 'plane_mode' && isHost && !running) {
      networkMode = ((m.payload['mode'] as num?)?.toInt() ?? 0).clamp(0, 1);
      _sendState('plane_state');
      return;
    }
    if ((action == 'plane_state' || action == 'plane_start') && !isHost) {
      final rawObjects = m.payload['objects'] as List<dynamic>? ?? const [];
      final rawBullets = m.payload['bullets'] as List<dynamic>? ?? const [];
      final oldScore = score;
      final oldDistance = distance;
      final oldFuel = fuel;
      final oldRemoteFuel = remoteFuel;
      final oldRemoteScore = remoteScore;
      final oldPlaneX = planeX, oldRemoteX = remoteX;
      final wasAlive = alive, wasRemoteAlive = remoteAlive;
      final previousBullets = List<_Bullet>.of(bullets);
      final previousObjects = List<_Obj>.of(objects);
      final roundStarted =
          action == 'plane_start' || (!running && m.payload['running'] == true);
      if (roundStarted) {
        _stopFuelAlarm();
        _newFeedbackLifetime();
        _effectTimer?.cancel();
        _motion.reset();
      }
      final wasGameOver = gameOver;
      setState(() {
        networkMode =
            ((m.payload['mode'] as num?)?.toInt() ?? networkMode).clamp(0, 1);
        planeX = ((m.payload['remoteX'] as num?)?.toDouble() ?? planeX).clamp(
          .08,
          .92,
        );
        remoteX = ((m.payload['planeX'] as num?)?.toDouble() ?? remoteX).clamp(
          .08,
          .92,
        );
        fuel = (m.payload['remoteFuel'] as num?)?.toDouble() ?? fuel;
        remoteFuel = (m.payload['fuel'] as num?)?.toDouble() ?? remoteFuel;
        score = (m.payload['remoteScore'] as num?)?.toInt() ?? score;
        remoteScore = (m.payload['score'] as num?)?.toInt() ?? remoteScore;
        distance = (m.payload['distance'] as num?)?.toInt() ?? distance;
        level = (m.payload['level'] as num?)?.toInt() ?? level;
        running = m.payload['running'] == true;
        if (roundStarted) effectVisible = false;
        gameOver = m.payload['gameOver'] == true;
        alive = m.payload['remoteAlive'] != false;
        remoteAlive = m.payload['alive'] != false;
        final hostText = (m.payload['resultText'] ?? '').toString();
        resultText = hostText == 'فزت بالمواجهة'
            ? 'فاز اللاعب الآخر'
            : hostText == 'فاز اللاعب الآخر'
                ? 'فزت بالمواجهة'
                : hostText;
        objects
          ..clear()
          ..addAll(
            rawObjects.whereType<Map>().map(
                  (e) => _Obj(
                    x: (e['x'] as num).toDouble(),
                    y: (e['y'] as num).toDouble(),
                    type: PlaneObstacleKind.values[
                        (e['type'] as num).toInt().clamp(
                              0,
                              PlaneObstacleKind.values.length - 1,
                            )],
                    size: (e['size'] as num).toDouble(),
                    velocityX: e['heading'] == 1 ? 1 : -1,
                    dodgeOnly: e['dodgeOnly'] == true && e['type'] == 1,
                  ),
                ),
          );
        bullets
          ..clear()
          ..addAll(
            rawBullets.whereType<Map>().map(
                  (e) => _Bullet(
                    (e['x'] as num).toDouble(),
                    (e['y'] as num).toDouble(),
                    remote: e['remote'] != true,
                  ),
                ),
          );
      });
      if (!roundStarted) {
        _motion.turn(planeX - oldPlaneX);
        _motion.turn(remoteX - oldRemoteX, remote: true);
      }
      _showSnapshotShots(previousBullets);
      if (!roundStarted &&
          (score - oldScore >= 75 || remoteScore - oldRemoteScore >= 75)) {
        _showSnapshotHits(previousObjects, previousBullets);
      }
      _showCrashes(wasAlive: wasAlive, wasRemoteAlive: wasRemoteAlive);
      final passive = max(0, distance ~/ 12 - oldDistance ~/ 12);
      final localEvents = _snapshotEvents(
        score - oldScore - (wasAlive ? passive : 0),
        fuel - oldFuel,
      );
      final remoteEvents = _snapshotEvents(
        remoteScore - oldRemoteScore - (wasRemoteAlive ? passive : 0),
        remoteFuel - oldRemoteFuel,
      );
      final refueled = !roundStarted && localEvents.refueled;
      final crashed = !roundStarted &&
          ((wasAlive && !alive) || (wasRemoteAlive && !remoteAlive));
      final hit = !roundStarted && (localEvents.hit || remoteEvents.hit);
      if (crashed || hit) GameFeedback.planeExplosion(_feedback);
      if (refueled) GameFeedback.planeRefuel(_feedback);
      if (!wasGameOver && gameOver) {
        _showEffect(resultText.isEmpty ? 'انتهت الجولة' : resultText);
        if (resultText == 'فزت بالمواجهة')
          GameFeedback.win(GameAudioTheme.plane, _feedback);
      } else if (wasAlive && !alive) {
        _showEffect('طائرتك تحطمت');
      } else if (refueled) {
        _showEffect('وقود إضافي');
      } else if (hit) {
        _showEffect('إصابة!');
      }
      // A client must not restart these two continuous cues from stale
      // fuel/flight state when the connection recovers.
      if (widget.networkCore?.state.status == LocalNetworkStatus.connected) {
        _awaitingAudioSnapshot = false;
      }
      _syncEngine();
    }
  }

  // Existing snapshots carry scores rather than event IDs. Passive points are
  // removed before decoding pickup=120 and impact=75. For normal two-tick
  // snapshots there can be fewer than five pickups; their distinct remainder
  // distinguishes even capped refills from hits without changing the protocol.
  ({bool refueled, bool hit}) _snapshotEvents(int scoreGain, double fuelGain) {
    final units = max(0, scoreGain) ~/ 15;
    final pickups = (units * 2) % 5;
    final valid = units >= pickups * 8;
    return (
      refueled: fuelGain > .5 || (valid && pickups > 0),
      hit: valid && units - pickups * 8 >= 5,
    );
  }

  void setNetworkMode(int mode) {
    if (running) return;
    setState(() => networkMode = mode.clamp(0, 1));
    if (isNetworkGame) {
      widget.networkCore?.sendMove(<String, dynamic>{
        'action': 'plane_mode',
        'mode': networkMode,
      }, senderId: localPlayerId);
    }
  }

  void _showEffect(String text) {
    if (!mounted) return;
    setState(() {
      effectText = text;
      effectVisible = true;
    });
    _effectTimer?.cancel();
    _effectTimer = Timer(const Duration(milliseconds: 420), () {
      if (mounted) setState(() => effectVisible = false);
    });
  }

  void _showCrashes({required bool wasAlive, required bool wasRemoteAlive}) {
    if (wasAlive && !alive) {
      _motion.burst(planeX, PlaneSceneGeometry.playerY, crash: true);
    }
    if (wasRemoteAlive && !remoteAlive) {
      _motion.burst(remoteX, PlaneSceneGeometry.playerY, crash: true);
    }
  }

  void _showSnapshotShots(List<_Bullet> previous) {
    for (final bullet in bullets) {
      if (bullet.y < .50) continue;
      final seen = previous.any(
        (old) =>
            old.remote == bullet.remote &&
            old.x == bullet.x &&
            old.y >= bullet.y &&
            old.y - bullet.y <= .25,
      );
      if (!seen) {
        _motion.fire(remote: bullet.remote);
        if (!bullet.remote) GameFeedback.planeShot(_feedback);
      }
    }
  }

  void _showSnapshotHits(List<_Obj> previous, List<_Bullet> previousBullets) {
    // A hit is visualized from the existing snapshots. Scoring and collision
    // remain authoritative on the host.
    for (final obstacle in previous) {
      if (obstacle.type == PlaneObstacleKind.fuel) continue;
      final remained = objects.any(
        (current) =>
            current.x == obstacle.x &&
            current.type == obstacle.type &&
            current.y >= obstacle.y,
      );
      if (remained) continue;
      final crossed = previousBullets.any(
        (bullet) =>
            (bullet.x - obstacle.x).abs() < obstacle.size &&
            bullet.y >= obstacle.y - obstacle.size &&
            bullet.y <= obstacle.y + obstacle.size + .26,
      );
      if (crossed) _motion.burst(obstacle.x, obstacle.y);
    }
  }

  bool get _lowFuel => fuel <= _tank * .25;
  bool get _criticalFuel => fuel <= _tank * .08;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xff0a202c),
        appBar: AppBar(
          titleSpacing: 8,
          title: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text('طائرة الوقود', maxLines: 1),
          ),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12),
              child: Center(child: _buildFuelChip()),
            ),
          ],
          backgroundColor: const Color(0xff0a202c),
          foregroundColor: Colors.white,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final field = _buildField();
                final hud = _buildHud();
                final control =
                    running ? _buildControl() : const SizedBox.shrink();
                final wide = constraints.maxWidth >= 470 &&
                    constraints.maxWidth > constraints.maxHeight * 1.5;
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: field),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 194,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: SingleChildScrollView(child: hud)),
                            const SizedBox(height: 8),
                            control,
                          ],
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    hud,
                    const SizedBox(height: 8),
                    Expanded(child: field),
                    const SizedBox(height: 8),
                    control,
                  ],
                );
              },
            ),
          ),
        ),
      );

  Widget _buildFuelChip() {
    final color = _lowFuel
        ? const Color(0xffff6573)
        : fuel <= _tank * .5
            ? const Color(0xffffd260)
            : const Color(0xff55e59a);
    final fuelRatio = (fuel / _tank).clamp(0.0, 1.0);
    // Round upwards so the display never says 8% before the siren starts.
    final percentage = '${(fuelRatio * 100).ceil()}%';
    final status = _criticalFuel
        ? 'وقود حرج'
        : _lowFuel
            ? 'وقود منخفض'
            : 'الوقود';
    return Semantics(
      key: const ValueKey('plane-fuel-chip'),
      label: status,
      value: percentage,
      excludeSemantics: true,
      child: SizedBox(
        width: 130,
        height: 42,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xff123442),
            border: Border.all(
              color: _criticalFuel ? color : const Color(0xff365561),
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _criticalFuel
                              ? Icons.error_outline_rounded
                              : _lowFuel
                                  ? Icons.warning_amber_rounded
                                  : Icons.local_gas_station_rounded,
                          color: color,
                          size: 15,
                        ),
                        const SizedBox(width: 4),
                        if (_lowFuel) ...[
                          Text(
                            status,
                            style: TextStyle(
                              color: color,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          percentage,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            color: color,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: fuelRatio,
                    minHeight: 5,
                    color: color,
                    backgroundColor: const Color(0xff365561),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHud() {
    const dataStyle = TextStyle(color: Color(0xffecf8ff), fontSize: 13);
    return DecoratedBox(
      decoration: _panel(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 3,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  'نقاطك: $score',
                  style: dataStyle.copyWith(fontWeight: FontWeight.w800),
                ),
                if (isNetworkGame)
                  Text(
                    'الآخر: $remoteScore',
                    style: dataStyle.copyWith(color: const Color(0xffffc366)),
                  ),
                Text(
                    running && !isNetworkGame
                        ? 'المرحلة $level · ${PlaneStageScenery.forStage(level).label}'
                        : 'المرحلة: $level',
                    style: dataStyle),
                if (isNetworkGame && running && objects.any((o) => o.dodgeOnly))
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      'تفادَ العائق البرتقالي • لا تكسره النيران',
                      style: dataStyle.copyWith(color: const Color(0xffffb654)),
                    ),
                  ),
                if (!isNetworkGame)
                  Text('الأرواح: ${_campaign.lives}', style: dataStyle),
                if (!isNetworkGame && _campaign.gateHealth > 0)
                  Text(
                    'السد: ${_campaign.gateHealth} إصابات',
                    style: dataStyle,
                  ),
                if (running && alive && _boosting)
                  const Text('تسريع', style: dataStyle),
                if (!isNetworkGame)
                  Text(
                    'الأفضل: $best',
                    style: dataStyle.copyWith(color: const Color(0xffb4dce8)),
                  ),
              ],
            ),
            if (isNetworkGame && !running)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('مواجهة')),
                    ButtonSegment(value: 1, label: Text('تعاون')),
                  ],
                  selected: {networkMode},
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    foregroundColor: const Color(0xffecf8ff),
                    selectedForegroundColor: const Color(0xff0a202c),
                    selectedBackgroundColor: const Color(0xffa3e7f1),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    visualDensity: VisualDensity.compact,
                  ),
                  onSelectionChanged: (value) => setNetworkMode(value.first),
                ),
              ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _panel() => BoxDecoration(
        color: const Color(0xff123442),
        border: Border.all(color: const Color(0xff2b4f5e)),
        borderRadius: BorderRadius.circular(14),
      );

  Widget _buildControl() => DecoratedBox(
        decoration: _panel(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 5, 8, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                !alive
                    ? 'طائرتك تحطمت'
                    : isNetworkGame
                        ? 'حرّك الطائرة يمينًا ويسارًا'
                        : 'حرّك الطائرة • اسحب للأعلى للتسريع',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xffd2e8ef),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 5,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 10),
                  activeTrackColor: const Color(0xff81e8f5),
                  inactiveTrackColor: const Color(0xff466270),
                  thumbColor: const Color(0xffd8faff),
                ),
                // World X always grows towards the physical right, independent
                // of the surrounding language and other HUD controls.
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Semantics(
                    label: 'اتجاه الطائرة',
                    child: Slider(
                      value: planeX.clamp(.08, .92),
                      min: .08,
                      max: .92,
                      onChanged: running && alive ? _moveLocalPlane : null,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  void _clearFlightGesture() {
    _gestureStartY = null;
    if (!_boost) return;
    setState(() => _boost = false);
    _syncEngine();
  }

  Widget _buildField() => ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanDown: (details) {
                if (!_foreground) return;
                _gestureStartY = details.localPosition.dy;
                setPlane(details.localPosition.dx, width);
              },
              onPanUpdate: (details) {
                final startY = _gestureStartY;
                if (!_foreground || startY == null) return;
                final boosting = running &&
                    !isNetworkGame &&
                    startY - details.localPosition.dy > 24;
                if (_boost != boosting) {
                  _boost = boosting;
                  _syncEngine();
                }
                setPlane(details.localPosition.dx, width);
              },
              onPanEnd: (_) => _clearFlightGesture(),
              onPanCancel: _clearFlightGesture,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('plane-scene'),
                      painter: PlaneScenePainter(
                        scenery: PlaneStageScenery.forStage(level),
                        localX: planeX,
                        localIsHost: !isNetworkGame || isHost,
                        boosting: running && alive && _boosting,
                        gateY: _campaign.gateHealth > 0 ? _gateY : null,
                        gateRatio:
                            _campaign.gateHealth / _campaign.gateCapacity,
                        remoteX: isNetworkGame ? remoteX : null,
                        localAlive: alive,
                        remoteAlive: remoteAlive,
                        obstacles: [
                          for (final object in objects)
                            PlaneObstacle(
                              object.x,
                              object.y,
                              object.size,
                              object.type,
                              heading: object.velocityX > 0 ? 1 : -1,
                              dodgeOnly: object.dodgeOnly,
                            ),
                        ],
                        projectiles: [
                          for (final bullet in bullets)
                            PlaneProjectile(
                              bullet.x,
                              bullet.y,
                              remote: bullet.remote,
                            ),
                        ],
                        distance: distance,
                        motion: _motion,
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: running && alive && _lowFuel ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: _criticalFuel
                                ? const Color(0xffff6573)
                                : const Color(0xfffc927f),
                            width: _criticalFuel ? 3 : 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (running)
                    Align(
                      alignment: Alignment.topCenter,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: effectVisible ? 1 : 0,
                          duration: const Duration(milliseconds: 120),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: DecoratedBox(
                              decoration: _panel(),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                child: Text(
                                  effectText,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (!running) _buildRoundCard(),
                ],
              ),
            );
          },
        ),
      );

  Widget _buildRoundCard() => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 290),
            child: DecoratedBox(
              decoration: _panel().copyWith(color: const Color(0xf0102c39)),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _awaitingContinue
                          ? 'طائرة احتياطية جاهزة'
                          : gameOver
                              ? 'انتهت الجولة'
                              : 'جاهز للطيران؟',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (!isNetworkGame && resultText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          resultText,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xffff9eaa),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      gameOver
                          ? (isNetworkGame ? resultText : 'نقاطك: $score')
                          : (isNetworkGame
                              ? (networkMode == 0
                                  ? 'مواجهة: آخر طائرة تبقى تفوز'
                                  : 'تعاون: اجمعا النقاط وابقيا معًا')
                              : 'اسحب للأعلى للتسريع. الإطلاق تلقائي.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xffd2e8ef),
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    FilledButton.icon(
                      onPressed: _awaitingContinue ? _continueFlight : start,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xffa3e7f1),
                        foregroundColor: const Color(0xff0a202c),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(
                        _awaitingContinue
                            ? 'استكمال المرحلة'
                            : gameOver
                                ? 'إعادة اللعب'
                                : 'ابدأ',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
