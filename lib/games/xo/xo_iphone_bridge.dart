import '../../core/iphone_game_bridge.dart';

IphoneGameBridge createXoIphoneBridge() {
  return IphoneGameBridge(
    port: 40449,
    html: _xoHtml,
  );
}

const String _xoHtml = '''<!doctype html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>إكس أو</title>
<style>
:root{color-scheme:dark;--bg:#0c1323;--panel:#172139;--line:#3b4963;--text:#eaf1ff;--x:#c1a3ff;--o:#ffb468;--mint:#7df4c1}
*{box-sizing:border-box}html,body{height:100%;overflow:hidden}
body{margin:0;min-height:100vh;min-height:100dvh;background:radial-gradient(ellipse at 70% 0,#252445,var(--bg) 72%);color:var(--text);font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;padding:max(10px,env(safe-area-inset-top)) max(10px,env(safe-area-inset-right)) max(10px,env(safe-area-inset-bottom)) max(10px,env(safe-area-inset-left));display:flex;align-items:center;justify-content:center}
.card{background:var(--panel);border:1px solid var(--line);border-radius:20px;padding:10px;box-shadow:0 10px 28px #05081284}
h1{text-align:center;margin:4px 0 10px;font-size:1.35rem}
.hidden,#game.hidden{display:none}
#join,#game{width:min(94vw,500px)}
#game{display:grid;gap:10px}
input,button{width:100%;min-height:44px;font:inherit;padding:9px;border-radius:12px}
input{border:1px solid var(--line);margin-bottom:8px}
button{border:1px solid #ab8df3;background:#362956;color:#f5e9ff;font-weight:800;cursor:pointer}
button:focus-visible,input:focus-visible{outline:2px solid var(--mint);outline-offset:2px}
.board{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:7px;width:min(64vh,100%,410px);width:min(64dvh,100%,410px);margin:auto}
.cell{aspect-ratio:1;min-height:0;padding:0;border:1px solid #617899;border-radius:12px;background:linear-gradient(145deg,#283752,#18243a);color:#91a9cb;font-size:clamp(25px,10vw,58px);line-height:1;box-shadow:0 4px 9px #070b16a0;touch-action:manipulation}
.cell:disabled{opacity:1;cursor:default}
.cell[data-mark="X"],.pill[data-mark="X"]{color:var(--x);border-color:#806bac}
.cell[data-mark="O"],.pill[data-mark="O"]{color:var(--o);border-color:#9e7155}
.cell.win{border:2px solid var(--mint);box-shadow:0 0 11px #7df4c166}
.score{display:flex;gap:6px}
.pill{flex:1;border:1px solid var(--line);background:#111a2d;border-radius:12px;padding:6px;text-align:center}
.status{text-align:center;font-weight:900;font-size:1rem;min-height:1.5em;margin-bottom:7px}
#reset{margin-top:9px}
@media (orientation:landscape) and (max-height:500px){
#game{width:min(96vw,670px);grid-template-columns:minmax(125px,1fr) auto;align-items:center}
.board{width:min(62vh,50vw);width:min(62dvh,50vw);font-size:2rem}
.cell{font-size:clamp(20px,10dvh,45px)}
}
</style>
</head>
<body>
<section id="join" class="card"><h1>إكس أو</h1><input id="name" placeholder="اسم اللاعب" aria-label="اسم اللاعب"><button id="joinBtn">دخول اللعبة</button></section>
<section id="game" class="hidden">
  <div class="card"><div id="status" class="status" role="status">بانتظار بدء اللعبة...</div><div class="score"><div class="pill" data-mark="X">X<br><b id="xScore">0</b></div><div class="pill">تعادل<br><b id="draws">0</b></div><div class="pill" data-mark="O">O<br><b id="oScore">0</b></div></div></div>
  <div class="card"><div id="board" class="board" aria-label="لوحة إكس أو"></div><button id="reset">جولة جديدة</button></div>
</section>
<script>
let ws,id,state={},prevFinished=false,ac=null;const board=document.getElementById('board');function audio(){try{ac=ac||new(window.AudioContext||window.webkitAudioContext)();if(ac.state==='suspended')ac.resume();return ac}catch(e){return null}}function tone(f=680,d=.07,g=.055,t='sine'){const a=audio();if(!a)return;const o=a.createOscillator(),v=a.createGain();o.type=t;o.frequency.value=f;v.gain.setValueAtTime(g,a.currentTime);v.gain.exponentialRampToValueAtTime(.001,a.currentTime+d);o.connect(v).connect(a.destination);o.start();o.stop(a.currentTime+d)}function sfx(k){if(k==='win'){tone(740,.08,.06);setTimeout(()=>tone(980,.13,.07),70)}else if(k==='move')tone(620,.055,.045,'triangle');else tone(440,.04,.03)}document.addEventListener('pointerdown',audio,{once:true});
for(let i=0;i<9;i++){const b=document.createElement('button');b.className='cell';b.dataset.i=i;b.disabled=true;b.onclick=()=>{if(ws&&state.turnId===id&&!state.finished&&!b.textContent){sfx('move');ws.send(JSON.stringify({type:'move',index:i}));}};board.appendChild(b);}
document.getElementById('joinBtn').onclick=()=>{audio();tone(520,.05,.035);const name=document.getElementById('name').value.trim();if(!name)return;ws=new WebSocket(`ws://\${location.host}/ws`);ws.onopen=()=>ws.send(JSON.stringify({type:'join',name}));ws.onmessage=e=>{const m=JSON.parse(e.data);if(m.type==='joined'){id=m.id;document.getElementById('join').classList.add('hidden');document.getElementById('game').classList.remove('hidden');}else if(m.type==='state'){state=m;draw();}};};
document.getElementById('reset').onclick=()=>{if(ws)ws.send(JSON.stringify({type:'reset'}));};
const lines=[[0,1,2],[3,4,5],[6,7,8],[0,3,6],[1,4,7],[2,5,8],[0,4,8],[2,4,6]];
function draw(){
  const cells=Array.isArray(state.cells)?state.cells:[];
  const line=state.finished?lines.find(([a,b,c])=>cells[a]&&cells[a]===cells[b]&&cells[a]===cells[c]):null;
  const winner=line?cells[line[0]]:'';
  const myTurn=state.turnId===id;
  if(state.finished&&!prevFinished){sfx(winner==='O'?'win':'reset');}
  prevFinished=!!state.finished;
  document.getElementById('status').textContent=state.finished?(winner?'فاز '+winner:'تعادل'):(myTurn?'أنت O - دورك':'أنت O - بانتظار دور X');
  document.getElementById('xScore').textContent=state.xWins||0;
  document.getElementById('oScore').textContent=state.oWins||0;
  document.getElementById('draws').textContent=state.draws||0;
  [...board.children].forEach((b,i)=>{
    const mark=cells[i]||'';
    b.textContent=mark;
    b.dataset.mark=mark;
    b.classList.toggle('win',!!line&&line.includes(i));
    b.disabled=!!mark||!myTurn||state.finished;
    b.setAttribute('aria-label','الصف '+(Math.floor(i/3)+1)+'، العمود '+(i%3+1)+'، '+(mark||'فارغة'));
  });
}
</script></body></html>''';
