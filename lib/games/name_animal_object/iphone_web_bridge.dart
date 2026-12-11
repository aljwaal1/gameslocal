import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/network/legacy_lan_invite.dart';
import '../../core/network/local_lan_address.dart';

class IphoneWebPlayer {
  const IphoneWebPlayer({required this.id, required this.name});
  final String id;
  final String name;
}

class IphoneWebEvent {
  const IphoneWebEvent({
    required this.playerId,
    required this.playerName,
    required this.type,
    required this.data,
  });
  final String playerId;
  final String playerName;
  final String type;
  final Map<String, dynamic> data;
}

class IphoneWebBridge {
  HttpServer? _server;
  final Map<String, WebSocket> _sockets = <String, WebSocket>{};
  final Map<String, IphoneWebPlayer> _players = <String, IphoneWebPlayer>{};
  final _playersController =
      StreamController<List<IphoneWebPlayer>>.broadcast();
  final _eventsController = StreamController<IphoneWebEvent>.broadcast();

  Stream<List<IphoneWebPlayer>> get players => _playersController.stream;
  Stream<IphoneWebEvent> get events => _eventsController.stream;

  Future<String> start() async {
    await stop();
    final address = await LocalLanAddress.require();
    _server = await HttpServer.bind(address, 0);
    final invite = LegacyLanInvite(address, _server!.port);
    _server!.listen(
      (request) => invite.handle(
        request,
        html: () => _html,
        onSocket: _attachSocket,
        manifest: () => <String, Object>{
          'name': 'اسم حيوان جماد',
          'short_name': 'حيوان جماد',
          'start_url': './',
          'scope': './',
          'display': 'standalone',
          'background_color': '#f6f3ff',
          'theme_color': '#6f2dbd',
          'lang': 'ar',
          'dir': 'rtl',
        },
      ),
    );
    return invite.url.toString();
  }

  void _attachSocket(WebSocket socket) {
    String? playerId;
    socket.listen(
      (dynamic raw) {
        try {
          final dynamic decoded = jsonDecode(raw.toString());
          if (decoded is! Map) return;
          final Map<String, dynamic> msg = decoded.map(
            (dynamic k, dynamic v) => MapEntry(k.toString(), v),
          );
          final String type = (msg['type'] ?? '').toString();
          if (type == 'join') {
            if (playerId != null) return;
            final String name = (msg['name'] ?? '').toString().trim();
            playerId = 'web-${DateTime.now().microsecondsSinceEpoch}';
            final player = IphoneWebPlayer(
              id: playerId!,
              name: name.isEmpty ? 'لاعب آيفون' : name,
            );
            _players[player.id] = player;
            _sockets[player.id] = socket;
            socket.add(
              jsonEncode({
                'type': 'joined',
                'playerId': player.id,
                'name': player.name,
              }),
            );
            _emitPlayers();
            return;
          }
          if (playerId == null) return;
          _eventsController.add(
            IphoneWebEvent(
              playerId: playerId!,
              playerName: _players[playerId]?.name ?? 'لاعب آيفون',
              type: type,
              data: msg,
            ),
          );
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
    _emitPlayers();
  }

  void _emitPlayers() => _playersController.add(
        List<IphoneWebPlayer>.unmodifiable(_players.values),
      );

  void broadcast(Map<String, dynamic> message) {
    final String encoded = jsonEncode(message);
    for (final WebSocket socket in List<WebSocket>.from(_sockets.values)) {
      try {
        socket.add(encoded);
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    for (final socket in _sockets.values) {
      await socket.close();
    }
    _sockets.clear();
    _players.clear();
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> dispose() async {
    await stop();
    await _playersController.close();
    await _eventsController.close();
  }

  static const String _html =
      r'''<!doctype html><html lang="ar" dir="rtl"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes"><meta name="theme-color" content="#6f2dbd"><link rel="manifest" href="manifest.json">
<title>اسم حيوان جماد</title><style>
:root{color-scheme:light;font-family:system-ui,-apple-system,sans-serif;background:#faf4fc;color:#1d1b20;--accent:#65518a;--surface:#ebe4ed}
*{box-sizing:border-box}body{margin:0;padding:env(safe-area-inset-top) max(10px,env(safe-area-inset-right)) max(12px,env(safe-area-inset-bottom)) max(10px,env(safe-area-inset-left));min-height:100vh;min-height:100dvh}
main{max-width:540px;margin:auto}header{min-height:58px;display:flex;align-items:center}h1{font-size:clamp(22px,7vw,30px);font-weight:600;margin:0}h2,h3,p{margin:0}button,input{font:inherit}button{width:100%;min-height:44px;border:0;border-radius:999px;padding:8px 18px;font-weight:750;background:var(--accent);color:white}button:disabled{opacity:.6}button:focus-visible{outline:2px solid var(--accent);outline-offset:3px}
.hidden{display:none!important}.card{margin:6px 0;padding:14px;border-radius:16px;background:#f7f0f9}.hero{text-align:center}.muted{color:#494351;text-align:center;margin:12px 0}#join,#wait{border-radius:22px}#join h2,#wait h2{margin:2px 0 7px}#wait{background:linear-gradient(135deg,#6d28d9,#075985);color:white}#wait .muted{color:#fff}#joinStatus{min-height:1.3em;margin:8px 0 0}
.row{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:6px}.pill{padding:12px 5px;border-radius:16px;display:grid;gap:4px;background:var(--surface);text-align:center;font-size:18px}.pill strong{font-size:34px;line-height:1.2}
progress{display:block;width:100%;height:4px;margin:5px 0 9px;border:0;border-radius:99px;overflow:hidden;appearance:none;background:#ddd4e2;color:var(--accent)}progress::-webkit-progress-bar{background:#ddd4e2}progress::-webkit-progress-value{background:var(--accent)}progress::-moz-progress-bar{background:var(--accent)}progress.urgent::-webkit-progress-value{background:#a32c2c}progress.urgent::-moz-progress-bar{background:#a32c2c}
.field{position:relative;margin:3px 0 7px;padding-top:16px}.field input,#name{width:100%;min-height:44px;font-size:20px;color:inherit;background:transparent;border:0;border-bottom:1px solid #7b7482;outline:none;padding:3px 2px 8px;border-radius:0}.field input:focus,#name:focus{border-bottom:2px solid var(--accent);padding-bottom:7px}.field input::placeholder{color:transparent}.field input:focus::placeholder{color:#62586b}.field label{position:absolute;inset-inline-start:1px;top:24px;color:#494351;font-size:20px;pointer-events:none}.field:focus-within label,.field:has(input:not(:placeholder-shown)) label{top:0;color:var(--accent);font-size:14px;font-weight:650}#name{margin:10px 0 14px}.field input:disabled{opacity:.7}#submit{margin:8px 0}
.results-title{background:#eadcfa;color:#4b3a70;text-align:center;padding:15px}#resultsList{display:grid;gap:6px}.player{background:#f7f0f9;border:1px solid #39333d;border-radius:14px;padding:12px;overflow-wrap:anywhere}.player h3{font-weight:850;font-size:18px}.stats,.answers{display:flex;column-gap:12px;row-gap:5px;flex-wrap:wrap;margin-top:8px}.answers{padding-top:8px;border-top:1px solid #cdc4d1}.answers span{max-width:100%}
#proposal:not(.hidden){position:fixed;inset:auto max(10px,env(safe-area-inset-right)) max(10px,env(safe-area-inset-bottom)) max(10px,env(safe-area-inset-left));z-index:2;max-width:540px;margin-inline:auto;border:1px solid var(--accent);box-shadow:0 10px 28px #25173442}.vote{display:flex;gap:8px;margin-top:8px}.vote button{flex:1}.ok{background:#1d6d58}.danger{background:#a32c2c}
@media(max-height:680px){header{min-height:48px}.pill{padding:7px 4px}.pill strong{font-size:28px}.field{margin-bottom:2px}}
</style></head><body><main>
<header><h1>اسم • حيوان • جماد</h1></header>
<section id="join" class="card hero"><h2>دخول اللعبة</h2><p>اكتب اسمك ثم ادخل الغرفة</p><input id="name" aria-label="اسم اللاعب" placeholder="اسم اللاعب"><button id="joinButton" onclick="join()">دخول اللعبة</button><p id="joinStatus" role="status"></p></section>
<section id="wait" class="card hero hidden"><h2>تم الاتصال</h2><p class="muted">بانتظار بدء اللعبة...</p></section>
<section id="play" class="hidden"><div class="row"><div class="pill">الجولة <strong id="round">0</strong></div><div class="pill">الحرف <strong id="letter">؟</strong></div><div class="pill">الوقت <strong id="time">60</strong></div></div><progress id="timeBar" aria-label="الوقت المتبقي" max="60" value="60"></progress><div id="fields"></div><button id="submit" onclick="submitAnswers()">إنهاء الجولة للجميع</button></section>
<section id="results" class="hidden"><div class="card results-title"><h2 id="resultTitle">النتائج</h2></div><div id="resultsList"></div><p class="muted">بانتظار الحرف التالي...</p></section>
</main>
<div id="proposal" class="card hidden"><h3>طلب تعديل نقاط</h3><p id="proposalText"></p><div class="vote"><button class="ok" onclick="vote(true)">موافقة</button><button class="danger" onclick="vote(false)">رفض</button></div></div>
<script>
const cats=['اسم','حيوان','جماد','نبات','بلاد'];let ws,playerId,currentRound=0,timer,currentProposal='',playing=false,ac=null;function audio(){try{ac=ac||new(window.AudioContext||window.webkitAudioContext)();if(ac.state==='suspended')ac.resume();return ac}catch(e){return null}}const beep=(f=650,d=.12,gain=.07)=>{const a=audio();if(!a)return;const o=a.createOscillator(),g=a.createGain();o.frequency.value=f;o.connect(g);g.connect(a.destination);g.gain.setValueAtTime(gain,a.currentTime);g.gain.exponentialRampToValueAtTime(.001,a.currentTime+d);o.start();o.stop(a.currentTime+d)};document.addEventListener('pointerdown',audio,{once:true});
function show(id){['join','wait','play','results'].forEach(x=>document.getElementById(x).classList.toggle('hidden',x!==id))}
const byId=id=>document.getElementById(id);
function join(){
  const name=byId('name').value.trim(), button=byId('joinButton');
  if(!name||button.disabled)return;
  button.disabled=true;
  byId('joinStatus').textContent='جارٍ الاتصال...';
  audio();beep(520,.05,.035);
  ws=new WebSocket(`ws://${location.host}${location.pathname}ws`);
  ws.onopen=()=>ws.send(JSON.stringify({type:'join',name}));
  ws.onmessage=e=>handle(JSON.parse(e.data));
  ws.onclose=()=>{
    clearInterval(timer);
    currentRound=0;currentProposal='';playing=false;
    byId('proposal').classList.add('hidden');
    byId('joinStatus').textContent='انقطع الاتصال. يمكنك المحاولة مجددًا.';
    button.disabled=false;
    show('join');
  };
}
function handle(m){
  if(m.type==='joined'){playerId=m.playerId;beep(800);show('wait')}
  if(m.type==='round_start'&&Number.isInteger(m.round)&&m.round>currentRound){
    currentRound=m.round;playing=true;
    currentProposal='';byId('proposal').classList.add('hidden');
    byId('round').textContent=m.round;byId('letter').textContent=m.letter;
    const fields=byId('fields');fields.replaceChildren();
    cats.forEach((c,i)=>{
      const input=document.createElement('input'), label=document.createElement('label');
      input.id='answer-'+i;input.dataset.cat=c;input.placeholder=c+' يبدأ بحرف '+m.letter;
      input.enterKeyHint=i===cats.length-1?'done':'next';
      label.htmlFor=input.id;label.textContent=c;
      const field=document.createElement('div');field.className='field';field.append(label,input);fields.append(field);
    });
    fields.scrollTop=0;
    byId('submit').disabled=false;byId('submit').textContent='إنهاء الجولة للجميع';
    startTimer(m.seconds||60);beep(900,.2);show('play');
  }
  if(m.type==='round_stop'&&(m.round==null||m.round===currentRound))submitAnswers(false);
  if(m.type==='results'&&m.round===currentRound&&playing){
    clearInterval(timer);playing=false;beep(1100,.25);renderResults(m);
  }
  if(m.type==='score_proposal'&&!playing&&(m.round==null||m.round===currentRound)){
    currentProposal=m.proposalId;
    byId('proposalText').textContent=`تعديل نقاط ${m.playerName} من ${m.oldPoints} إلى ${m.newPoints}`;
    byId('proposal').classList.remove('hidden');beep(500,.2);
  }
  if(m.type==='score_applied'&&!playing&&m.round===currentRound){
    byId('proposal').classList.add('hidden');renderResults(m);beep(1000,.2);
  }
}
function renderResults(m){
  byId('resultTitle').textContent=`نتائج حرف ${m.letter}`;
  const names=m.names||{},answers=m.answers||{},points=m.points||{},scores=m.scores||{};
  const list=byId('resultsList');list.replaceChildren();
  const ids=[...new Set([...Object.keys(scores),...Object.keys(points)])];
  const chip=(content)=>{const span=document.createElement('span');span.textContent=content;return span};
  ids.sort((a,b)=>(scores[b]||0)-(scores[a]||0)).forEach(id=>{
    const card=document.createElement('article');card.className='player';
    const name=document.createElement('h3');name.textContent=names[id]||'لاعب';
    const stats=document.createElement('div');stats.className='stats';
    stats.append(chip(`الجولة: ${points[id]||0}`),chip(`المجموع: ${scores[id]||0}`));
    const cells=document.createElement('div');cells.className='answers';
    cats.forEach(c=>cells.append(chip(`${c}: ${(answers[id]||{})[c]||'—'}`)));
    card.append(name,stats,cells);list.append(card);
  });
  show('results');
}
function startTimer(seconds){
  clearInterval(timer);
  const endsAt=Date.now()+seconds*1000;
  const timeBar=byId('timeBar');timeBar.max=seconds;timeBar.value=seconds;timeBar.classList.toggle('urgent',seconds<=10);
  byId('time').textContent=seconds;
  timer=setInterval(()=>{
    const remaining=Math.max(0,Math.ceil((endsAt-Date.now())/1000));
    byId('time').textContent=remaining;timeBar.value=remaining;timeBar.classList.toggle('urgent',remaining<=10);
    if(!remaining){clearInterval(timer);submitAnswers(true)}
  },250);
}
function submitAnswers(endAll=true){
  if(!playing||!ws||ws.readyState!==1||byId('submit').disabled)return;
  const answers={};
  document.querySelectorAll('[data-cat]').forEach(i=>{answers[i.dataset.cat]=i.value.trim();i.disabled=true});
  ws.send(JSON.stringify({type:'submit',round:currentRound,answers,endAll}));
  clearInterval(timer);
  byId('submit').disabled=true;
  byId('submit').textContent='تم التسليم';
  beep(720);
}
function vote(approve){
  if(currentProposal&&ws&&ws.readyState===1)ws.send(JSON.stringify({type:'score_vote',proposalId:currentProposal,approve}));
  currentProposal='';byId('proposal').classList.add('hidden');
}
</script></body></html>''';
}
