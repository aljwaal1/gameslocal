import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app_settings.dart';
import '../../core/audio_feedback.dart';
import '../../core/pregame_qr_lobby.dart';
import '../../core/network/legacy_lan_invite.dart';
import '../../core/network/local_lan_address.dart';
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

  static const int _maxWebPlayers = 12;
  static const int _maxMessageCharacters = 32768;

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
    final address = await LocalLanAddress.require();
    _server = await HttpServer.bind(address, 0);
    final invite = LegacyLanInvite(address, _server!.port);
    _server!.listen(
      (request) => invite.handle(
        request,
        html: () => _html(kind),
        onSocket: _attachSocket,
      ),
    );
    return invite.url.toString();
  }

  void _attachSocket(WebSocket socket) {
    String? playerId;

    socket.listen(
      (dynamic raw) {
        try {
          if (raw is! String || raw.length > _maxMessageCharacters) return;
          final dynamic decoded = jsonDecode(raw);
          if (decoded is! Map) return;
          final message = decoded.map<String, dynamic>(
            (dynamic key, dynamic value) =>
                MapEntry<String, dynamic>(key.toString(), value),
          );
          final type = (message['type'] ?? '').toString();

          if (type == 'join') {
            if (playerId != null) return;
            if (_players.length >= _maxWebPlayers) {
              socket.add(
                  jsonEncode({'type': 'error', 'message': 'الغرفة ممتلئة'}));
              unawaited(socket.close(WebSocketStatus.policyViolation));
              return;
            }
            final rawName = (message['name'] ?? '').toString().trim();
            final name = String.fromCharCodes(rawName.runes.take(32));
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
    final skin = kind == LineGameKind.sheikhBeard ? 'beard' : 'dots';
    return '''<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>$title</title>
<style>
*{box-sizing:border-box}
html,body{min-height:100%}
body{--bg:#0c1928;--panel:#14283d;--border:#335674;--text:#ecf8ff;--muted:#bfd3e3;--accent:#72ccff;--pill:#1b354b;color-scheme:dark;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;margin:0;min-height:100vh;min-height:100dvh;background:radial-gradient(ellipse at 65% -12%,#203952,var(--bg) 74%);color:var(--text);padding:max(8px,env(safe-area-inset-top)) max(8px,env(safe-area-inset-right)) max(8px,env(safe-area-inset-bottom)) max(8px,env(safe-area-inset-left));display:grid;place-items:center}
body.beard{--bg:#0a1823;--panel:#17353f;--border:#477983;--text:#e5f5f6;--muted:#adccd2;--accent:#ffd47a;--pill:#233944;background:linear-gradient(140deg,#10272f,var(--bg))}
.card{background:var(--panel);border:1px solid var(--border);border-radius:16px;padding:10px;box-shadow:0 8px 24px #07101666}
h1,h2{text-align:center;margin:0 0 6px;font-size:1.12rem}input,button{width:100%;min-height:44px;font:inherit;padding:8px;border-radius:11px;margin:5px 0}
input{border:1px solid var(--border);background:var(--bg);color:var(--text)}button{border:0;background:var(--accent);color:#13283c;font-weight:800}
#join,#game{width:min(100%,510px)}#game{display:grid;gap:5px}#game.hidden,.hidden{display:none}
canvas{display:block;width:min(100%,54vh,510px);width:min(100%,54dvh,510px);height:auto;aspect-ratio:1;touch-action:none;margin:auto;align-self:center;justify-self:center}
.scores{display:flex;gap:5px;flex-wrap:wrap;justify-content:center}.pill{display:flex;align-items:center;gap:4px;min-width:0;max-width:47%;background:var(--pill);border:1px solid var(--border);border-radius:10px;padding:3px 6px;font-size:.78rem}
.pill.active{border-color:var(--accent)}.player-name{font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.tick{width:9px;height:9px;flex:none;border-radius:50%;background:var(--p);border:1px solid #ffffff80}.pill.active .tick{border:0;border-radius:0;clip-path:polygon(20% 0,95% 50%,20% 100%)}
.pill b{color:var(--p-score,var(--text));font-weight:900}
#status{font-size:1rem;color:var(--accent);font-weight:900;text-align:center;margin:3px 0 7px;overflow-wrap:anywhere}.detail{text-align:center;margin:6px 0 0;color:var(--muted);font-size:.75rem}
@media (orientation:landscape) and (max-height:520px){
#game{width:min(100%,760px);grid-template-columns:minmax(140px,1fr) auto;align-items:center;gap:8px}
canvas{width:min(58vw,87vh);width:min(58vw,87dvh)}
}
</style>
</head>
<body class="$skin">
<section id="join" class="card">
<h1>$title</h1>
<input id="name" placeholder="اسم اللاعب" aria-label="اسم اللاعب">
<button id="joinBtn">دخول</button>
<p id="joinStatus" class="detail" role="status"></p>
</section>
<section id="game" class="hidden">
<div class="card">
<h2>$title</h2>
<div id="status" role="status">بانتظار بدء اللعبة...</div>
<div id="scores" class="scores"></div>
<p id="detail" class="detail"></p>
</div>
<canvas id="board" width="700" height="700" role="img" aria-label="$title"></canvas>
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
  ws=new WebSocket(`ws://\${location.host}\${location.pathname}ws`);
  ws.onopen=()=>ws.send(JSON.stringify({type:'join',name}));
  ws.onclose=()=>{
    state.interrupted=true;draw();
    document.getElementById('joinStatus').textContent='انقطع الاتصال بالغرفة.';
    document.getElementById('join').classList.remove('hidden');
    document.getElementById('game').classList.add('hidden');
  };
  ws.onmessage=(event)=>{
    const message=JSON.parse(event.data);
    if(message.type==='joined'){
      id=message.id;
      document.getElementById('join').classList.add('hidden');
      document.getElementById('game').classList.remove('hidden');
    }else if(message.type==='error'){
      document.getElementById('joinStatus').textContent=message.message||'تعذر الدخول';
    }else if(message.type==='state'){
      state=message;
      draw();
    }
  };
});

canvas.addEventListener('click',(event)=>{
  if(!ws||state.finished||state.interrupted||state.turnId!==id)return;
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

const dotsPalette=['#ff8999','#72ccff','#63e1bd','#ffbc76'];
const beard=kind==='sheikhBeard';
function trace(a,b,color,width){
  if(!a||!b)return;
  ctx.strokeStyle=color;ctx.lineWidth=width;ctx.lineCap='round';
  ctx.beginPath();ctx.moveTo(a.x,a.y);ctx.lineTo(b.x,b.y);ctx.stroke();
}
function rounded(x,y,w,h,r){
  ctx.beginPath();ctx.moveTo(x+r,y);
  ctx.arcTo(x+w,y,x+w,y+h,r);ctx.arcTo(x+w,y+h,x,y+h,r);
  ctx.arcTo(x,y+h,x,y,r);ctx.arcTo(x,y,x+w,y,r);ctx.closePath();
}
function dot(p,r,fill,outline,width){
  ctx.beginPath();ctx.arc(p.x,p.y,r,0,Math.PI*2);ctx.fillStyle=fill;ctx.fill();
  if(outline){ctx.strokeStyle=outline;ctx.lineWidth=width;ctx.stroke();}
}
function beardGuides(points){
  // Paint the three axes of the host triangle using its public coordinates.
  const groups=new Map();
  points.forEach(p=>[p.y,p.x*78-p.y*38,p.x*78+p.y*38].forEach((v,axis)=>{
    const key=axis+':'+v;
    if(!groups.has(key))groups.set(key,[]);
    groups.get(key).push(p);
  }));
  return [...groups.values()].filter(points=>points.length>1).map(points=>{
    points.sort((a,b)=>a.y-b.y||a.x-b.x);
    return [points[0],points[points.length-1]];
  });
}
function draw(){
  const players=state.players||[],points=state.points||[],boxes=state.boxes||[];
  const colors=new Map(players.map((p,i)=>[p.id,beard?p.color:dotsPalette[i%dotsPalette.length]]));
  const turnPlayer=players.find(p=>p.id===state.turnId);
  document.getElementById('status').textContent=state.finished||state.interrupted||players.length<2
    ?state.message||'بانتظار بدء اللعبة...'
    :state.turnId===id?(beard?'دورك • ظلّل نقطة':'دورك · اختر خطًا')
    :'الدور: '+(turnPlayer?.name||'لاعب');
  document.getElementById('detail').textContent=beard?'أكمل خطًا مستقيمًا لتحصد نقاطه وتلعب مجددًا'
    :'المربعات المكتملة: '+boxes.filter(box=>box.ownerId).length+' من '+boxes.length;
  const scoreTotal=players.reduce((n,p)=>n+(p.score||0),0);
  if(scoreTotal>lastScoreTotal)beep(1040,.14,.075);
  lastScoreTotal=scoreTotal;
  const scorePills=players.map(p=>{
    const pill=document.createElement('div');
    pill.className='pill';
    pill.classList.toggle('active',!state.finished&&!state.interrupted&&p.id===state.turnId);
    const color=colors.get(p.id)||'#ecf8ff';
    pill.style.setProperty('--p',color);
    if(!beard)pill.style.setProperty('--p-score',color);
    const tick=document.createElement('i');tick.className='tick';tick.setAttribute('aria-hidden','true');
    const name=document.createElement('span');name.className='player-name';name.textContent=p.name||'لاعب';
    const value=document.createElement('b');value.textContent=String(p.score||0);
    pill.append(tick,name,value);
    return pill;
  });
  document.getElementById('scores').replaceChildren(...scorePills);

  ctx.clearRect(0,0,700,700);
  const gradient=ctx.createLinearGradient(4,4,696,696);
  gradient.addColorStop(0,'#203952');gradient.addColorStop(1,'#13283c');
  rounded(4,4,692,692,beard?32:26);
  ctx.fillStyle=beard?'#17353f':gradient;ctx.fill();
  ctx.strokeStyle=beard?'#477983':'#456782';ctx.lineWidth=3;ctx.stroke();

  if(beard){
    beardGuides(points).forEach(([a,b])=>trace(a,b,'#42626a',3));
    (state.lines||[]).forEach(line=>trace(points[line.a],points[line.b],colors.get(line.ownerId)||line.color,11));
    points.forEach(p=>{
      dot({x:p.x,y:p.y+3},18,'#0a242d');
      dot(p,16,colors.get(p.ownerId)||'#f2fbfa',p.ownerId?'#e5f5f6':'#779d9e',p.ownerId?3:2);
    });
    return;
  }

  boxes.forEach(box=>{
    const color=colors.get(box.ownerId);
    const a=points[box.points[0]],b=points[box.points[3]];
    if(!color||!a||!b)return;
    rounded(a.x+9,a.y+9,b.x-a.x-18,b.y-a.y-18,14);
    ctx.fillStyle=color+'45';ctx.fill();
    const x=(a.x+b.x)/2,y=(a.y+b.y)/2;
    ctx.strokeStyle=color;ctx.lineWidth=5;ctx.lineJoin='round';ctx.lineCap='round';
    ctx.beginPath();ctx.moveTo(x-12,y);ctx.lineTo(x-3,y+9);ctx.lineTo(x+14,y-10);ctx.stroke();
  });
  (state.edges||[]).forEach(edge=>trace(points[edge.a],points[edge.b],colors.get(edge.ownerId)||'#708da4',edge.ownerId?12:4));
  points.forEach(p=>dot(p,11,'#dceefa','#0d1d2d',3));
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
  StreamSubscription<LocalNetworkState>? _networkStateSubscription;
  StreamSubscription<List<_WebPlayer>>? _webPlayersSubscription;
  StreamSubscription<_WebEvent>? _webEventsSubscription;
  _LineWebBridge? _bridge;

  String _webUrl = '';
  bool _showNetworkQrLobby = true;
  bool _resultSoundPlayed = false;
  Timer? _botMoveTimer;
  final Map<String, String> _synchronizedPlayerNames = <String, String>{};
  List<Map<String, String>> _guestRoster = const [];
  List<Map<String, String>>? _matchRoster;
  bool _interrupted = false;
  static const _interruptedText = 'توقفت المباراة بسبب انقطاع أحد اللاعبين.';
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
    return _matchRoster ?? _connectedPlayers;
  }

  List<Map<String, String>> get _connectedPlayers {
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
    _networkStateSubscription =
        widget.networkCore?.stateStream.listen(_syncConnectionState);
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
        _checkConnectedSeats();
        if (_matchRoster == null) {
          _turnIndex = _players.isEmpty ? 0 : _turnIndex % _players.length;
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

  void _checkConnectedSeats() {
    final seats = _matchRoster;
    if (seats == null || _interrupted || _isBoardFull) return;
    final connectedIds = _connectedPlayers.map((p) => p['id']).toSet();
    if (seats.any((p) => !connectedIds.contains(p['id']))) {
      _interrupted = true;
    }
  }

  void _syncConnectionState(LocalNetworkState state) {
    if (!mounted || _isOffline) return;
    if (_isHost) {
      final previous = _interrupted;
      _checkConnectedSeats();
      if (previous != _interrupted) {
        setState(() {});
        _broadcastState();
      }
    } else if (state.status == LocalNetworkStatus.disconnected &&
        !_isBoardFull &&
        !_interrupted) {
      setState(() => _interrupted = true);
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
      if (knownHost) _applyState(message.payload, fromKnownHost: true);
    }
  }

  void _requestMove(int index) {
    if (_interrupted ||
        _isBoardFull ||
        _players.length < 2 ||
        _turnId != _myId ||
        index < 0) return;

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
    if (!_isHost ||
        _interrupted ||
        _isBoardFull ||
        playerId != _turnId ||
        index < 0) return;

    var gained = 0;
    final players = _players;
    final playerIndex =
        players.indexWhere((player) => player['id'] == playerId);
    if (playerIndex < 0 || players.length < 2) return;

    if (widget.kind == LineGameKind.sheikhBeard) {
      if (index >= _pointOwners.length || _pointOwners[index] >= 0) return;
      if (!_isOffline) _matchRoster ??= List.unmodifiable(players);
      _pointOwners[index] = playerIndex;
      gained = _claimCompletedSheikhLines(playerIndex, playerId);
    } else {
      if (index >= _edgeOwners.length || _edgeOwners[index] != null) return;
      if (!_isOffline) _matchRoster ??= List.unmodifiable(players);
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
    final ids = _players.map((player) => player['id']!).toList();
    if (ids.isEmpty) return const <String>{};
    final best = ids.map((id) => _scores[id] ?? 0).reduce(math.max);
    return ids.where((id) => (_scores[id] ?? 0) == best).toSet();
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
      'interrupted': _interrupted,
      'message': _isBoardFull
          ? _resultMessage(players)
          : _interrupted
              ? _interruptedText
              : players.length < 2
                  ? 'بانتظار لاعب آخر'
                  : 'الدور: $turnName',
      'players': serializedPlayers,
      'scores': {
        for (final player in players) player['id']!: _scores[player['id']] ?? 0
      },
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
      _interrupted = _interrupted || state['interrupted'] == true;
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
    if (_interrupted || _isBoardFull || _turnId != _myId) return;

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
    _networkStateSubscription?.cancel();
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
          result: _interrupted
              ? _interruptedText
              : _isBoardFull
                  ? _resultMessage(players)
                  : null,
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
        status: _interrupted
            ? _interruptedText
            : _isBoardFull
                ? _resultMessage(players)
                : players.length < 2
                    ? 'بانتظار لاعب آخر'
                    : _turnId == _myId
                        ? 'دورك · اختر خطًا'
                        : 'الدور: ${turnName ?? ''}',
        canPlay: !_interrupted && !_isBoardFull && _turnId == _myId,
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
