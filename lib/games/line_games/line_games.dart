import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app_settings.dart';
import '../../core/audio_feedback.dart';
import '../../core/pregame_qr_lobby.dart';
import '../../core/network/local_network_core.dart';
import '../../core/network/network_message.dart';
import 'dots_boxes_match.dart';
import 'sheikh_beard_match.dart';

enum LineGameKind { sheikhBeard, dotsBoxes }

class LineGameScreen extends StatefulWidget {
  const LineGameScreen({
    super.key,
    required this.kind,
    this.networkCore,
  });

  final LineGameKind kind;
  final LocalNetworkCore? networkCore;

  @override
  State<LineGameScreen> createState() => _LineGameScreenState();
}

class _WebPlayer {
  const _WebPlayer(this.id, this.name);

  final String id;
  final String name;
}

class _WebEvent {
  const _WebEvent(this.id, this.type, this.data);

  final String id;
  final String type;
  final Map<String, dynamic> data;
}

class _LineWebBridge {
  _LineWebBridge(this.kind);

  static const int port = 40446;

  final LineGameKind kind;
  HttpServer? _server;
  final Map<String, _WebPlayer> _players = <String, _WebPlayer>{};
  final Map<String, WebSocket> _sockets = <String, WebSocket>{};
  final StreamController<List<_WebPlayer>> players =
      StreamController<List<_WebPlayer>>.broadcast();
  final StreamController<_WebEvent> events =
      StreamController<_WebEvent>.broadcast();

  Future<String> start() async {
    await _server?.close(force: true);
    _server = await HttpServer.bind(
      InternetAddress.anyIPv4,
      port,
      shared: true,
    );
    _server!.listen(_handleRequest);

    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (!address.address.startsWith('169.254.')) {
          return 'http://${address.address}:$port';
        }
      }
    }
    return 'http://0.0.0.0:$port';
  }

  Future<void> _handleRequest(HttpRequest request) async {
    if (request.uri.path == '/ws' &&
        WebSocketTransformer.isUpgradeRequest(request)) {
      _attachSocket(await WebSocketTransformer.upgrade(request));
      return;
    }

    request.response.headers.contentType = ContentType.html;
    request.response.write(_html(kind));
    await request.response.close();
  }

  void _attachSocket(WebSocket socket) {
    String? playerId;

    socket.listen(
      (dynamic raw) {
        try {
          final dynamic decoded = jsonDecode(raw.toString());
          if (decoded is! Map) return;
          final message = decoded.map<String, dynamic>(
            (dynamic key, dynamic value) =>
                MapEntry<String, dynamic>(key.toString(), value),
          );
          final type = (message['type'] ?? '').toString();

          if (type == 'join') {
            final name = (message['name'] ?? '').toString().trim();
            playerId = 'web-${DateTime.now().microsecondsSinceEpoch}';
            final player = _WebPlayer(
              playerId!,
              name.isEmpty ? 'لاعب آيفون' : name,
            );
            _players[player.id] = player;
            _sockets[player.id] = socket;
            socket.add(
              jsonEncode(<String, dynamic>{
                'type': 'joined',
                'id': player.id,
                'name': player.name,
              }),
            );
            players.add(List<_WebPlayer>.unmodifiable(_players.values));
            return;
          }

          if (playerId != null) {
            events.add(_WebEvent(playerId!, type, message));
          }
        } catch (_) {}
      },
      onDone: () => _remove(playerId),
      onError: (_) => _remove(playerId),
    );
  }

  void _remove(String? id) {
    if (id == null) return;
    _players.remove(id);
    _sockets.remove(id);
    players.add(List<_WebPlayer>.unmodifiable(_players.values));
  }

  void broadcast(Map<String, dynamic> message) {
    final encoded = jsonEncode(message);
    for (final socket in List<WebSocket>.from(_sockets.values)) {
      try {
        socket.add(encoded);
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    for (final socket in List<WebSocket>.from(_sockets.values)) {
      await socket.close();
    }
    _sockets.clear();
    _players.clear();
    await _server?.close(force: true);
    _server = null;
    await players.close();
    await events.close();
  }

  static String _html(LineGameKind kind) {
    final title = kind == LineGameKind.sheikhBeard ? 'لعبة اللحية' : 'المربعات';
    final gameName = kind.name;
    return '''<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>$title</title>
<style>
*{box-sizing:border-box}body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;margin:0;background:#f6f3ff;color:#241a2e;padding:18px}
.card{background:#fff;border-radius:22px;padding:16px;margin:10px 0;box-shadow:0 8px 25px #3b17601a}
h1{text-align:center}input,button{width:100%;font-size:18px;padding:13px;border-radius:14px;margin:6px 0}
input{border:1px solid #d8cdea}button{border:0;background:#6f2dbd;color:#fff;font-weight:800}.hidden{display:none}
canvas{width:100%;aspect-ratio:1;background:#fff;border-radius:18px;touch-action:none}
.scores{display:flex;gap:8px;flex-wrap:wrap}.pill{flex:1;min-width:110px;background:#eee8ff;border-radius:14px;padding:10px;text-align:center}.turn{font-size:18px;font-weight:800;text-align:center;margin-bottom:12px}.turn-name{font-size:28px;font-weight:950;display:inline-block;margin-inline-start:6px}.player-name{font-weight:900;font-size:18px}
</style>
</head>
<body>
<section id="join" class="card">
<h1>$title</h1>
<input id="name" placeholder="اسم اللاعب">
<button id="joinBtn">دخول</button>
</section>
<section id="game" class="hidden">
<div class="card">
<div id="status">بانتظار بدء اللعبة...</div>
<div id="scores" class="scores"></div>
</div>
<canvas id="board" width="700" height="700"></canvas>
</section>
<script>
const kind='$gameName';
let ws,id,state={};
const canvas=document.getElementById('board');
const ctx=canvas.getContext('2d');
let audioCtx=null,lastScoreTotal=0;
function beep(freq=660,duration=.07,gain=.055){
  try{
    audioCtx=audioCtx||new (window.AudioContext||window.webkitAudioContext)();
    const o=audioCtx.createOscillator(),g=audioCtx.createGain();
    o.frequency.value=freq;g.gain.value=gain;o.connect(g);g.connect(audioCtx.destination);o.start();
    g.gain.exponentialRampToValueAtTime(.001,audioCtx.currentTime+duration);o.stop(audioCtx.currentTime+duration);
  }catch(e){}
}

document.getElementById('joinBtn').addEventListener('click',()=>{
  const name=document.getElementById('name').value.trim();
  if(!name)return;
  ws=new WebSocket(`ws://\${location.host}/ws`);
  ws.onopen=()=>ws.send(JSON.stringify({type:'join',name}));
  ws.onmessage=(event)=>{
    const message=JSON.parse(event.data);
    if(message.type==='joined'){
      id=message.id;
      document.getElementById('join').classList.add('hidden');
      document.getElementById('game').classList.remove('hidden');
    }else if(message.type==='state'){
      state=message;
      draw();
    }
  };
});

canvas.addEventListener('click',(event)=>{
  if(!ws||state.finished||state.turnId!==id)return;
  const rect=canvas.getBoundingClientRect();
  const px=(event.clientX-rect.left)*700/rect.width;
  const py=(event.clientY-rect.top)*700/rect.height;

  if(kind==='sheikhBeard'){
    let best=-1,dist=1e9;
    (state.points||[]).forEach((point,index)=>{
      if(point.ownerId)return;
      const d=(point.x-px)**2+(point.y-py)**2;
      if(d<dist){dist=d;best=index;}
    });
    if(best>=0&&dist<1000){
      beep(720,.055,.045);
      ws.send(JSON.stringify({type:'move',index:best}));
    }
  }else{
    let best=-1,dist=1e9;
    (state.edges||[]).forEach((edge,index)=>{
      const a=state.points[edge.a],b=state.points[edge.b];
      const vx=b.x-a.x,vy=b.y-a.y;
      const length=vx*vx+vy*vy;
      if(length===0)return;
      const t=((px-a.x)*vx+(py-a.y)*vy)/length;
      if(t<.16||t>.84)return;
      const qx=a.x+t*vx,qy=a.y+t*vy;
      const d=(px-qx)**2+(py-qy)**2;
      if(d<dist){dist=d;best=index;}
    });
    if(best>=0&&dist<961&&!state.edges[best].ownerId){
      beep(720,.055,.045);
      ws.send(JSON.stringify({type:'move',index:best}));
    }
  }
});

function draw(){
  ctx.clearRect(0,0,700,700);
  const turnPlayer=(state.players||[]).find(p=>p.id===state.turnId);
  const status=document.getElementById('status');
  status.className='turn';
  if(state.finished){
    status.textContent=state.message||'انتهت المباراة';
  }else if(turnPlayer){
    const name=document.createElement('span');
    name.className='turn-name';
    name.style.color=turnPlayer.color||'#6f2dbd';
    name.textContent=turnPlayer.name||'لاعب';
    status.replaceChildren(document.createTextNode('الدور: '),name);
  }else{
    status.textContent=state.message||'';
  }
  const scoreTotal=(state.players||[]).reduce((n,p)=>n+(p.score||0),0);
  if(scoreTotal>lastScoreTotal)beep(1040,.14,.075);
  lastScoreTotal=scoreTotal;
  const scorePills=(state.players||[]).map(p=>{
    const pill=document.createElement('div');
    pill.className='pill';
    const name=document.createElement('span');
    name.className='player-name';
    name.style.color=p.color||'#241a2e';
    name.textContent=p.name||'لاعب';
    const value=document.createElement('b');
    value.textContent=String(p.score||0);
    pill.append(name,document.createElement('br'),value);
    return pill;
  });
  document.getElementById('scores').replaceChildren(...scorePills);

  (state.boxes||[]).forEach(box=>{
    if(!box.color)return;
    const a=state.points[box.points[0]];
    const b=state.points[box.points[3]];
    ctx.fillStyle=box.color+'44';
    ctx.fillRect(a.x+8,a.y+8,b.x-a.x-16,b.y-a.y-16);
  });

  (state.lines||[]).forEach(line=>{
    const a=state.points[line.a],b=state.points[line.b];
    ctx.strokeStyle=line.color;
    ctx.lineWidth=10;
    ctx.lineCap='round';
    ctx.beginPath();ctx.moveTo(a.x,a.y);ctx.lineTo(b.x,b.y);ctx.stroke();
  });

  (state.edges||[]).forEach(edge=>{
    const a=state.points[edge.a],b=state.points[edge.b];
    ctx.strokeStyle=edge.color||'#ddd';
    ctx.lineWidth=edge.ownerId?8:3;
    ctx.lineCap='round';
    ctx.beginPath();ctx.moveTo(a.x,a.y);ctx.lineTo(b.x,b.y);ctx.stroke();
  });

  (state.points||[]).forEach(point=>{
    ctx.fillStyle=point.color||'#fff';
    ctx.strokeStyle='#382747';
    ctx.lineWidth=3;
    ctx.beginPath();ctx.arc(point.x,point.y,14,0,Math.PI*2);ctx.fill();ctx.stroke();
  });
}
</script>
</body>
</html>''';
  }
}

class _LineGameScreenState extends State<LineGameScreen> {
  final AppSettingsController settings = AppSettingsController.instance;
  final math.Random _random = math.Random();
  static const List<Color> _colors = <Color>[
    Color(0xFFE63946),
    Color(0xFF277DA1),
    Color(0xFF2A9D8F),
    Color(0xFFF4A261),
  ];

  final List<Offset> _points = <Offset>[];
  final List<int> _pointOwners = <int>[];
  final List<List<int>> _edges = <List<int>>[];
  final List<String?> _edgeOwners = <String?>[];
  final List<List<int>> _boxes = <List<int>>[];
  final List<String?> _boxOwners = <String?>[];
  final List<List<int>> _sheikhLines = <List<int>>[];
  final Map<String, String> _claimedSheikhLines = <String, String>{};
  final Map<String, int> _scores = <String, int>{};
  final List<_WebPlayer> _webPlayers = <_WebPlayer>[];

  StreamSubscription<NetworkMessage>? _networkSubscription;
  StreamSubscription<List<_WebPlayer>>? _webPlayersSubscription;
  StreamSubscription<_WebEvent>? _webEventsSubscription;
  _LineWebBridge? _bridge;

  String _webUrl = '';
  bool _showNetworkQrLobby = true;
  bool _resultSoundPlayed = false;
  Timer? _botMoveTimer;
  final Map<String, String> _synchronizedPlayerNames = <String, String>{};
  List<Map<String, String>> _guestRoster = const [];
  String? _authoritativeResultMessage;
  int _turnIndex = 0;

  bool get _isOffline => widget.networkCore == null;
  bool get _isHost =>
      _isOffline || widget.networkCore?.state.mode == LocalNetworkMode.host;

  GameAudioTheme get _audioTheme => widget.kind == LineGameKind.sheikhBeard
      ? GameAudioTheme.beard
      : GameAudioTheme.dots;

  String get _myId => widget.networkCore?.localPlayerId ?? 'local';

  String get _gameId =>
      widget.kind == LineGameKind.sheikhBeard ? 'sheikh_beard' : 'dots_boxes';

  List<Map<String, String>> get _players {
    if (_isOffline) {
      return const <Map<String, String>>[
        <String, String>{'id': 'local', 'name': 'أنت'},
        <String, String>{'id': 'bot', 'name': 'الروبوت'},
      ];
    }
    if (!_isHost && _guestRoster.isNotEmpty) return _guestRoster;
    final result = <Map<String, String>>[];
    for (final player
        in widget.networkCore?.state.players ?? const <LocalPlayer>[]) {
      result.add(<String, String>{
        'id': player.id,
        'name': player.name,
      });
    }
    for (final player in _webPlayers) {
      result.add(<String, String>{
        'id': player.id,
        'name': player.name,
      });
    }
    return result;
  }

  String get _turnId {
    final players = _players;
    if (players.isEmpty) return '';
    return players[_turnIndex % players.length]['id']!;
  }

  @override
  void initState() {
    super.initState();
    _buildBoard();
    if (_isOffline) {
      _scores
        ..['local'] = 0
        ..['bot'] = 0;
    }
    _networkSubscription =
        widget.networkCore?.messages.listen(_handleNetworkMessage);
    if (!_isOffline && _isHost) {
      _startWebBridge();
    }
  }

  void _buildBoard() {
    if (widget.kind == LineGameKind.sheikhBeard) {
      const rows = 8;
      final rowStarts = <int>[];

      for (var row = 0; row < rows; row++) {
        rowStarts.add(_points.length);
        final count = row + 1;
        final y = 65.0 + row * 78;
        final startX = 350.0 - (count - 1) * 38;
        for (var column = 0; column < count; column++) {
          _points.add(Offset(startX + column * 76, y));
        }
      }
      _pointOwners.addAll(List<int>.filled(_points.length, -1));

      // Each complete straight line is a scoring line. Its value is the
      // number of shaded points in that line. Keep all three board axes:
      // horizontal and both diagonal/cross directions.
      void addFullLine(List<int> line) {
        // Edge diagonals can be complete, valid straight lines with only two
        // points. They still score their full shaded length.
        if (line.length >= 2) _sheikhLines.add(line);
      }

      for (var row = 0; row < rows; row++) {
        addFullLine(List<int>.generate(
          row + 1,
          (index) => rowStarts[row] + index,
        ));
      }

      for (var column = 0; column < rows; column++) {
        final line = <int>[];
        for (var row = column; row < rows; row++) {
          line.add(rowStarts[row] + column);
        }
        addFullLine(line);
      }

      for (var diagonal = 0; diagonal < rows; diagonal++) {
        final line = <int>[];
        for (var row = diagonal; row < rows; row++) {
          line.add(rowStarts[row] + (row - diagonal));
        }
        addFullLine(line);
      }
      return;
    }

    const size = 6;
    for (var row = 0; row < size; row++) {
      for (var column = 0; column < size; column++) {
        _points.add(Offset(75 + column * 110, 75 + row * 110));
      }
    }
    _pointOwners.addAll(List<int>.filled(_points.length, -1));

    for (var row = 0; row < size; row++) {
      for (var column = 0; column < size - 1; column++) {
        _edges.add(<int>[row * size + column, row * size + column + 1]);
      }
    }
    for (var row = 0; row < size - 1; row++) {
      for (var column = 0; column < size; column++) {
        _edges.add(<int>[
          row * size + column,
          (row + 1) * size + column,
        ]);
      }
    }
    _edgeOwners.addAll(List<String?>.filled(_edges.length, null));

    for (var row = 0; row < size - 1; row++) {
      for (var column = 0; column < size - 1; column++) {
        _boxes.add(<int>[
          row * size + column,
          row * size + column + 1,
          (row + 1) * size + column,
          (row + 1) * size + column + 1,
        ]);
      }
    }
    _boxOwners.addAll(List<String?>.filled(_boxes.length, null));
  }

  Future<void> _startWebBridge() async {
    final bridge = _LineWebBridge(widget.kind);
    _bridge = bridge;

    _webPlayersSubscription = bridge.players.stream.listen((players) {
      if (!mounted) return;
      setState(() {
        _webPlayers
          ..clear()
          ..addAll(players);
        for (final player in players) {
          _scores.putIfAbsent(player.id, () => 0);
        }
        if (_players.isNotEmpty) {
          _turnIndex %= _players.length;
        } else {
          _turnIndex = 0;
        }
      });
      _broadcastState();
    });

    _webEventsSubscription = bridge.events.stream.listen((event) {
      if (event.type == 'move') {
        final index = (event.data['index'] as num?)?.toInt() ?? -1;
        _processMove(event.id, index);
      }
    });

    try {
      final url = await bridge.start();
      if (mounted) {
        setState(() => _webUrl = url);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _webUrl = 'تعذر تشغيل رابط الآيفون');
      }
    }
  }

  void _handleNetworkMessage(NetworkMessage message) {
    if (message.type != NetworkMessageType.move) return;
    final action = (message.payload['action'] ?? '').toString();

    if (action == 'line_move' && _isHost) {
      final index = (message.payload['index'] as num?)?.toInt() ?? -1;
      _processMove(message.senderId, index);
    } else if (action == 'line_state' && !_isHost) {
      final players =
          widget.networkCore?.state.players ?? const <LocalPlayer>[];
      final knownHost = players
          .any((player) => player.isHost && player.id == message.senderId);
      _applyState(message.payload, fromKnownHost: knownHost);
    }
  }

  void _requestMove(int index) {
    if (_isBoardFull || _turnId != _myId || index < 0) return;

    if (_isHost) {
      _processMove(_myId, index);
    } else {
      widget.networkCore?.sendMove(
        <String, dynamic>{
          'action': 'line_move',
          'index': index,
        },
        senderId: _myId,
      );
    }
  }

  void _processMove(String playerId, int index) {
    if (!_isHost || _isBoardFull || playerId != _turnId || index < 0) return;

    var gained = 0;
    final players = _players;
    final playerIndex =
        players.indexWhere((player) => player['id'] == playerId);
    if (playerIndex < 0) return;

    if (widget.kind == LineGameKind.sheikhBeard) {
      if (index >= _pointOwners.length || _pointOwners[index] >= 0) return;
      _pointOwners[index] = playerIndex;
      gained = _claimCompletedSheikhLines(playerIndex, playerId);
    } else {
      if (index >= _edgeOwners.length || _edgeOwners[index] != null) return;
      _edgeOwners[index] = playerId;
      gained = _claimCompletedBoxes(playerId);
    }

    if (gained > 0) {
      _scores[playerId] = (_scores[playerId] ?? 0) + gained;
    } else {
      _turnIndex = (_turnIndex + 1) % players.length;
    }

    if (_isBoardFull) {
      _playResultSound();
    } else if (gained > 0) {
      GameFeedback.capture(_audioTheme);
    } else {
      GameFeedback.move(_audioTheme);
    }

    setState(() {});
    _broadcastState();
    if (_isOffline && !_isBoardFull && _turnId == 'bot') {
      _scheduleBotMove();
    }
  }

  void _scheduleBotMove() {
    if (_botMoveTimer != null || _turnId != 'bot' || _isBoardFull) return;
    _botMoveTimer = Timer(const Duration(milliseconds: 520), () {
      _botMoveTimer = null;
      if (!mounted || _turnId != 'bot' || _isBoardFull) return;
      final index = _chooseBotMove();
      if (index >= 0) _processMove('bot', index);
    });
  }

  int _chooseBotMove() {
    final available = widget.kind == LineGameKind.sheikhBeard
        ? <int>[
            for (var i = 0; i < _pointOwners.length; i++)
              if (_pointOwners[i] < 0) i,
          ]
        : <int>[
            for (var i = 0; i < _edgeOwners.length; i++)
              if (_edgeOwners[i] == null) i,
          ];
    if (available.isEmpty) return -1;
    final difficulty = settings.botDifficultyFor(_gameId);
    if (difficulty == BotDifficulty.easy) {
      return available[_random.nextInt(available.length)];
    }

    final scored = <(int, int)>[
      for (final index in available) (index, _scoreCandidate(index)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    if (difficulty == BotDifficulty.normal) {
      final scoring = scored.where((entry) => entry.$2 > 0).toList();
      return scoring.isEmpty
          ? available[_random.nextInt(available.length)]
          : scoring[_random.nextInt(scoring.length)].$1;
    }
    return scored.first.$1;
  }

  int _scoreCandidate(int index) {
    if (widget.kind == LineGameKind.sheikhBeard) {
      var score = 0;
      for (final line in _sheikhLines) {
        if (_claimedSheikhLines.containsKey(line.join('-')) ||
            !line.contains(index)) {
          continue;
        }
        if (line.every(
          (point) => point == index || _pointOwners[point] >= 0,
        )) {
          score += line.length * 10;
        }
      }
      return score;
    }

    var completed = 0;
    var givesAway = 0;
    for (var boxIndex = 0; boxIndex < _boxes.length; boxIndex++) {
      if (_boxOwners[boxIndex] != null) continue;
      final box = _boxes[boxIndex];
      final edges = <int>[
        _edgeIndex(box[0], box[1]),
        _edgeIndex(box[2], box[3]),
        _edgeIndex(box[0], box[2]),
        _edgeIndex(box[1], box[3]),
      ];
      if (!edges.contains(index)) continue;
      final occupied = edges
          .where((edge) => edge == index || _edgeOwners[edge] != null)
          .length;
      if (occupied == 4) completed++;
      if (occupied == 3) givesAway++;
    }
    return completed * 100 - givesAway * 12;
  }

  int _claimCompletedSheikhLines(int ownerIndex, String playerId) {
    var gained = 0;
    for (final line in _sheikhLines) {
      final key = line.join('-');
      if (_claimedSheikhLines.containsKey(key)) continue;
      if (!line.every((pointIndex) => _pointOwners[pointIndex] >= 0)) {
        continue;
      }

      // The player who places the final point captures the completed line.
      // The score equals the number of shaded points in that line. A single
      // move may complete several straight lines, so every completed line
      // contributes its full length independently.
      for (final pointIndex in line) {
        _pointOwners[pointIndex] = ownerIndex;
      }
      _claimedSheikhLines[key] = playerId;
      gained += line.length;
    }
    return gained;
  }

  int _claimCompletedBoxes(String playerId) {
    var gained = 0;
    for (var boxIndex = 0; boxIndex < _boxes.length; boxIndex++) {
      if (_boxOwners[boxIndex] != null) continue;
      final box = _boxes[boxIndex];
      final neededEdges = <int>[
        _edgeIndex(box[0], box[1]),
        _edgeIndex(box[2], box[3]),
        _edgeIndex(box[0], box[2]),
        _edgeIndex(box[1], box[3]),
      ];
      if (neededEdges.every(
        (edgeIndex) => edgeIndex >= 0 && _edgeOwners[edgeIndex] != null,
      )) {
        _boxOwners[boxIndex] = playerId;
        gained++;
      }
    }
    return gained;
  }

  bool get _isBoardFull => widget.kind == LineGameKind.sheikhBeard
      ? _pointOwners.every((owner) => owner >= 0)
      : _edgeOwners.every((owner) => owner != null);

  Set<String> get _winnerIds {
    if (_scores.isEmpty) return const <String>{};
    final int best = _scores.values.reduce((int a, int b) => a > b ? a : b);
    return _scores.entries
        .where((entry) => entry.value == best)
        .map((entry) => entry.key)
        .toSet();
  }

  String _resultMessage(List<Map<String, String>> players) {
    final winners = _winnerIds;
    if (winners.length > 1) return 'تعادل';
    if (winners.isEmpty) return 'انتهت المباراة';
    final winner = winners.single;
    if (_isOffline && winner == _myId) return 'فزت';
    final snapshotName = _synchronizedPlayerNames[winner];
    if (snapshotName != null) return 'فاز $snapshotName';
    for (final player in players) {
      final name = player['name'];
      if (winner == player['id'] && name != null && name.isNotEmpty) {
        return 'فاز $name';
      }
    }
    return _authoritativeResultMessage ?? 'انتهت المباراة';
  }

  void _playResultSound() {
    if (_resultSoundPlayed) return;
    _resultSoundPlayed = true;
    final winners = _winnerIds;
    if (winners.length > 1) {
      GameFeedback.tap(_audioTheme);
    } else if (winners.contains(_myId)) {
      GameFeedback.win(_audioTheme);
    } else {
      GameFeedback.lose(_audioTheme);
    }
  }

  int _edgeIndex(int first, int second) {
    for (var index = 0; index < _edges.length; index++) {
      final edge = _edges[index];
      if ((edge[0] == first && edge[1] == second) ||
          (edge[0] == second && edge[1] == first)) {
        return index;
      }
    }
    return -1;
  }

  String? _colorHexForPlayer(String? playerId) {
    if (playerId == null) return null;
    final index = _players.indexWhere((player) => player['id'] == playerId);
    if (index < 0) return null;
    final value = _colors[index % _colors.length].value;
    return '#${value.toRadixString(16).padLeft(8, '0').substring(2)}';
  }

  Map<String, dynamic> _createState() {
    final players = _players;
    final serializedPlayers = <Map<String, dynamic>>[];

    for (var index = 0; index < players.length; index++) {
      final player = players[index];
      final id = player['id']!;
      serializedPlayers.add(<String, dynamic>{
        'id': id,
        'name': player['name'],
        'score': _scores[id] ?? 0,
        'color': _colorHexForPlayer(id),
      });
    }

    final serializedLines = <Map<String, dynamic>>[];
    _claimedSheikhLines.forEach((key, ownerId) {
      final line = key.split('-').map(int.parse).toList();
      serializedLines.add(<String, dynamic>{
        'a': line.first,
        'b': line.last,
        'ownerId': ownerId,
        'color': _colorHexForPlayer(ownerId),
      });
    });

    final serializedBoxes = <Map<String, dynamic>>[];
    for (var index = 0; index < _boxes.length; index++) {
      serializedBoxes.add(<String, dynamic>{
        'points': _boxes[index],
        'ownerId': _boxOwners[index],
        'color': _colorHexForPlayer(_boxOwners[index]),
      });
    }

    final turnName = players.isEmpty
        ? ''
        : players[_turnIndex % players.length]['name'] ?? '';

    return <String, dynamic>{
      'type': 'state',
      'kind': widget.kind.name,
      'turnId': _turnId,
      'turnIndex': _turnIndex,
      'finished': _isBoardFull,
      'message': _isBoardFull
          ? _resultMessage(players)
          : players.length < 2
              ? 'بانتظار لاعب آخر'
              : 'الدور: $turnName',
      'players': serializedPlayers,
      'scores': _scores,
      'points': List<Map<String, dynamic>>.generate(
        _points.length,
        (index) {
          final ownerIndex = _pointOwners[index];
          final ownerId = ownerIndex >= 0 && ownerIndex < players.length
              ? players[ownerIndex]['id']
              : null;
          return <String, dynamic>{
            'x': _points[index].dx,
            'y': _points[index].dy,
            'ownerId': ownerId,
            'color': _colorHexForPlayer(ownerId),
          };
        },
      ),
      'lines': serializedLines,
      'edges': List<Map<String, dynamic>>.generate(
        _edges.length,
        (index) => <String, dynamic>{
          'a': _edges[index][0],
          'b': _edges[index][1],
          'ownerId': _edgeOwners[index],
          'color': _colorHexForPlayer(_edgeOwners[index]),
        },
      ),
      'boxes': serializedBoxes,
    };
  }

  void _broadcastState() {
    if (!_isHost) return;
    final state = _createState();
    _bridge?.broadcast(state);
    widget.networkCore?.sendMove(
      <String, dynamic>{
        'action': 'line_state',
        ...state,
      },
      senderId: _myId,
    );
  }

  void _applyState(Map<String, dynamic> state, {required bool fromKnownHost}) {
    final int previousTotal =
        _scores.values.fold(0, (int sum, int score) => sum + score);
    final rawPlayers = state['players'] as List<dynamic>? ?? const [];
    final playerIds = <String>[];
    final parsedScores = <String, int>{};
    final parsedNames = <String, String>{};

    for (final item in rawPlayers) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString();
      if (id.isEmpty || parsedScores.containsKey(id)) continue;
      playerIds.add(id);
      parsedScores[id] = (item['score'] as num?)?.toInt() ?? 0;
      final name = item['name'];
      if (name is String && name.trim().isNotEmpty) {
        parsedNames[id] = name.trim();
      }
    }

    // QR participants are not present in LocalNetworkCore's native roster.
    // Keep the host's order on guests so turn and owner indices stay aligned.
    final nativePlayers =
        widget.networkCore?.state.players ?? const <LocalPlayer>[];
    final nativeNames = {
      for (final player in nativePlayers) player.id: player.name
    };
    final hostPresent = nativePlayers
        .any((player) => player.isHost && playerIds.contains(player.id));
    final synchronizedRoster =
        fromKnownHost && hostPresent && playerIds.contains(_myId)
            ? [
                for (final id in playerIds)
                  {
                    'id': id,
                    'name': parsedNames[id] ?? nativeNames[id] ?? 'لاعب المتصفح'
                  },
              ]
            : null;

    final rawPoints = state['points'] as List<dynamic>? ?? const [];
    for (var index = 0;
        index < rawPoints.length && index < _pointOwners.length;
        index++) {
      final item = rawPoints[index];
      if (item is! Map) continue;
      final ownerId = item['ownerId']?.toString();
      _pointOwners[index] = ownerId == null ? -1 : playerIds.indexOf(ownerId);
    }

    final rawEdges = state['edges'] as List<dynamic>? ?? const [];
    for (var index = 0;
        index < rawEdges.length && index < _edgeOwners.length;
        index++) {
      final item = rawEdges[index];
      if (item is Map) {
        _edgeOwners[index] = item['ownerId']?.toString();
      }
    }

    final rawBoxes = state['boxes'] as List<dynamic>? ?? const [];
    for (var index = 0;
        index < rawBoxes.length && index < _boxOwners.length;
        index++) {
      final item = rawBoxes[index];
      if (item is Map) {
        _boxOwners[index] = item['ownerId']?.toString();
      }
    }

    _claimedSheikhLines.clear();
    final rawLines = state['lines'] as List<dynamic>? ?? const [];
    for (final item in rawLines) {
      if (item is! Map) continue;
      final first = (item['a'] as num?)?.toInt();
      final last = (item['b'] as num?)?.toInt();
      final ownerId = item['ownerId']?.toString();
      if (first == null || last == null || ownerId == null) continue;
      final matching = _sheikhLines.where(
        (line) => line.first == first && line.last == last,
      );
      if (matching.isNotEmpty) {
        _claimedSheikhLines[matching.first.join('-')] = ownerId;
      }
    }

    final message = state['message'];
    final winnerMessage = message is String &&
            message.startsWith('فاز ') &&
            message.trim().length > 4
        ? message.trim()
        : null;
    setState(() {
      if (synchronizedRoster != null) _guestRoster = synchronizedRoster;
      _turnIndex = (state['turnIndex'] as num?)?.toInt() ?? 0;
      _scores
        ..clear()
        ..addAll(parsedScores);
      _synchronizedPlayerNames
        ..clear()
        ..addAll(parsedNames);
      // Older hosts send a turn label even at the end. Prefer the
      // authoritative score/roster and only use a genuine outcome fallback.
      _authoritativeResultMessage =
          fromKnownHost && state['finished'] == true && _isBoardFull
              ? winnerMessage
              : null;
    });
    if (state['finished'] == true) {
      _playResultSound();
    } else {
      final int nextTotal =
          parsedScores.values.fold(0, (int sum, int score) => sum + score);
      if (nextTotal > previousTotal) {
        GameFeedback.capture(_audioTheme);
      } else {
        GameFeedback.move(_audioTheme);
      }
    }
  }

  void _handleTap(TapUpDetails details, BoxConstraints constraints) {
    if (_isBoardFull || _turnId != _myId) return;

    final side = math.min(constraints.maxWidth, constraints.maxHeight);
    if (side <= 0) return;
    final scale = side / 700;
    final point = details.localPosition / scale;

    if (widget.kind == LineGameKind.sheikhBeard) {
      var bestIndex = -1;
      var bestDistance = double.infinity;
      for (var index = 0; index < _points.length; index++) {
        if (_pointOwners[index] >= 0) continue;
        final distance = (_points[index] - point).distanceSquared;
        if (distance < bestDistance) {
          bestDistance = distance;
          bestIndex = index;
        }
      }
      if (bestDistance < 1000) _requestMove(bestIndex);
      return;
    }

    var bestIndex = -1;
    var bestDistance = double.infinity;
    for (var index = 0; index < _edges.length; index++) {
      if (_edgeOwners[index] != null) continue;
      final start = _points[_edges[index][0]];
      final end = _points[_edges[index][1]];
      final vector = end - start;
      final denominator = vector.distanceSquared;
      if (denominator == 0) continue;
      final rawT =
          ((point - start).dx * vector.dx + (point - start).dy * vector.dy) /
              denominator;
      final t = rawT.clamp(0.0, 1.0).toDouble();
      final nearest = start + vector * t;
      final distance = (point - nearest).distanceSquared;
      if (distance < bestDistance) {
        bestDistance = distance;
        bestIndex = index;
      }
    }
    if (bestDistance < 650) _requestMove(bestIndex);
  }

  @override
  void dispose() {
    _botMoveTimer?.cancel();
    _networkSubscription?.cancel();
    _webPlayersSubscription?.cancel();
    _webEventsSubscription?.cancel();
    _bridge?.dispose();
    super.dispose();
  }

  Future<void> _showBrowserQr() async {
    if (!_webUrl.startsWith('http')) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('اللعب عبر QR'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            QrImageView(
              data: _webUrl,
              size: (MediaQuery.sizeOf(dialogContext).shortestSide * .58)
                  .clamp(120.0, 320.0)
                  .toDouble(),
              backgroundColor: Colors.white,
            ),
            const SizedBox(height: 8),
            SelectableText(_webUrl, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            const Text('افتح الرابط من iPhone أو Android على نفس الشبكة.'),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title =
        widget.kind == LineGameKind.sheikhBeard ? 'لعبة اللحية' : 'المربعات';
    final players = _players;

    if (!_isOffline && _isHost && _showNetworkQrLobby) {
      return PregameQrLobby(
        title: '$title • دعوة لاعب',
        url: _webUrl,
        connectedPlayers: (widget.networkCore?.state.players
                    .where((player) => !player.isHost)
                    .length ??
                0) +
            _webPlayers.length,
        accent: widget.kind == LineGameKind.sheikhBeard
            ? const Color(0xFF2563EB)
            : const Color(0xFF14B8A6),
        onStart: () {
          GameFeedback.tap(_audioTheme);
          setState(() => _showNetworkQrLobby = false);
          _broadcastState();
        },
      );
    }

    if (widget.kind == LineGameKind.sheikhBeard) {
      return Scaffold(
        backgroundColor: const Color(0xFF10272F),
        appBar: AppBar(
          title: Text(title),
          backgroundColor: const Color(0xFF10272F),
          foregroundColor: const Color(0xFFE5F5F6),
          actions: <Widget>[
            if (_isHost && _webUrl.startsWith('http'))
              IconButton(
                tooltip: 'QR للمتصفح',
                onPressed: _showBrowserQr,
                icon: const Icon(Icons.qr_code_2_rounded),
              ),
          ],
        ),
        body: SheikhBeardMatch(
          players: players,
          colors: _colors,
          scores: _scores,
          points: _points,
          owners: _pointOwners,
          guides: _sheikhLines,
          claimed: _claimedSheikhLines,
          turnId: _turnId,
          myId: _myId,
          result: _isBoardFull ? _resultMessage(players) : null,
          botLevel: _isOffline ? settings.botDifficultyTextFor(_gameId) : null,
          onMove: _requestMove,
        ),
      );
    }

    if (widget.kind == LineGameKind.dotsBoxes) {
      final turnName = players
          .where((player) => player['id'] == _turnId)
          .map((player) => player['name'])
          .firstOrNull;
      return DotsBoxesMatch(
        players: players,
        scores: _scores,
        turnId: _turnId,
        points: _points,
        edges: _edges,
        edgeOwners: _edgeOwners,
        boxes: _boxes,
        boxOwners: _boxOwners,
        status: _isBoardFull
            ? _resultMessage(players)
            : players.length < 2
                ? 'بانتظار لاعب آخر'
                : _turnId == _myId
                    ? 'دورك · اختر خطًا'
                    : 'الدور: ${turnName ?? ''}',
        canPlay: !_isBoardFull && _turnId == _myId,
        onMove: _requestMove,
        difficulty: _isOffline ? settings.botDifficultyTextFor(_gameId) : null,
        onQr: _isHost && _webUrl.startsWith('http') ? _showBrowserQr : null,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: <Widget>[
          if (_isHost && _webUrl.startsWith('http'))
            IconButton(
                tooltip: 'QR للمتصفح',
                onPressed: _showBrowserQr,
                icon: const Icon(Icons.qr_code_2_rounded)),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: <Widget>[
                if (_isOffline)
                  Chip(
                    avatar: const Icon(Icons.smart_toy_rounded, size: 18),
                    label: Text(
                      'المستوى: ${settings.botDifficultyTextFor(_gameId)}',
                    ),
                  ),
                for (var index = 0; index < players.length; index++)
                  Chip(
                    avatar: CircleAvatar(
                      backgroundColor: _colors[index % _colors.length],
                    ),
                    label: Text(
                      '${players[index]['name']}: '
                      '${_scores[players[index]['id']] ?? 0}',
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final side =
                    math.min(constraints.maxWidth, constraints.maxHeight);
                return Center(
                  child: GestureDetector(
                    onTapUp: (details) => _handleTap(details, constraints),
                    child: CustomPaint(
                      size: Size.square(side),
                      painter: _LinePainter(
                        points: _points,
                        pointOwners: _pointOwners,
                        edges: _edges,
                        edgeOwners: _edgeOwners,
                        boxes: _boxes,
                        boxOwners: _boxOwners,
                        sheikhLines: _claimedSheikhLines,
                        players: players,
                        colors: _colors,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Builder(
              builder: (context) {
                if (_isBoardFull) {
                  return Text(
                    _resultMessage(players),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                    ),
                  );
                }
                if (players.length < 2) {
                  return const Text(
                    'بانتظار لاعب آخر',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  );
                }
                final turnPlayerIndex = players.indexWhere(
                  (player) => player['id'] == _turnId,
                );
                final turnPlayerName = turnPlayerIndex >= 0
                    ? players[turnPlayerIndex]['name'] ?? ''
                    : '';
                final turnColor = turnPlayerIndex >= 0
                    ? _colors[turnPlayerIndex % _colors.length]
                    : Theme.of(context).colorScheme.primary;
                return RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: DefaultTextStyle.of(context).style.copyWith(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                    children: <InlineSpan>[
                      const TextSpan(text: 'الدور: '),
                      TextSpan(
                        text: turnPlayerName,
                        style: TextStyle(
                          color: turnColor,
                          fontSize: 23,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      if (_turnId == _myId)
                        const TextSpan(
                          text: '  • دورك',
                          style: TextStyle(fontSize: 16),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter({
    required this.points,
    required this.pointOwners,
    required this.edges,
    required this.edgeOwners,
    required this.boxes,
    required this.boxOwners,
    required this.sheikhLines,
    required this.players,
    required this.colors,
  });

  final List<Offset> points;
  final List<int> pointOwners;
  final List<List<int>> edges;
  final List<String?> edgeOwners;
  final List<List<int>> boxes;
  final List<String?> boxOwners;
  final Map<String, String> sheikhLines;
  final List<Map<String, String>> players;
  final List<Color> colors;

  Color? _playerColor(String? playerId) {
    if (playerId == null) return null;
    final index = players.indexWhere((player) => player['id'] == playerId);
    if (index < 0) return null;
    return colors[index % colors.length];
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final scale = size.width / 700;
    canvas.scale(scale);

    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (var index = 0; index < boxes.length; index++) {
      final ownerColor = _playerColor(boxOwners[index]);
      if (ownerColor == null) continue;
      final box = boxes[index];
      final topLeft = points[box[0]];
      final bottomRight = points[box[3]];
      paint
        ..style = PaintingStyle.fill
        ..color = ownerColor.withOpacity(0.22);
      canvas.drawRect(
        Rect.fromLTRB(
          topLeft.dx + 8,
          topLeft.dy + 8,
          bottomRight.dx - 8,
          bottomRight.dy - 8,
        ),
        paint,
      );
    }

    for (var index = 0; index < edges.length; index++) {
      final ownerColor = _playerColor(edgeOwners[index]);
      paint
        ..style = PaintingStyle.stroke
        ..color = ownerColor ?? Colors.black12
        ..strokeWidth = ownerColor == null ? 3 : 9;
      canvas.drawLine(
        points[edges[index][0]],
        points[edges[index][1]],
        paint,
      );
    }

    sheikhLines.forEach((key, ownerId) {
      final indexes = key.split('-').map(int.parse).toList();
      final ownerColor = _playerColor(ownerId);
      if (ownerColor == null || indexes.length < 2) return;
      paint
        ..style = PaintingStyle.stroke
        ..color = ownerColor
        ..strokeWidth = 10;
      canvas.drawLine(
        points[indexes.first],
        points[indexes.last],
        paint,
      );
    });

    for (var index = 0; index < points.length; index++) {
      final ownerIndex = pointOwners[index];
      paint
        ..style = PaintingStyle.fill
        ..color = ownerIndex >= 0 && ownerIndex < players.length
            ? colors[ownerIndex % colors.length]
            : Colors.white;
      canvas.drawCircle(points[index], 14, paint);

      paint
        ..style = PaintingStyle.stroke
        ..color = Colors.black54
        ..strokeWidth = 3;
      canvas.drawCircle(points[index], 14, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _LinePainter oldDelegate) => true;
}
