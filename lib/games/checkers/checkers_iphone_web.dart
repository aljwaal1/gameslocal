const String checkersIphoneHtml = r'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>الضامة</title><style>
*{box-sizing:border-box}
html,body{height:100%;overflow:hidden}
body{margin:0;padding:max(8px,env(safe-area-inset-top)) max(8px,env(safe-area-inset-right)) max(8px,env(safe-area-inset-bottom)) max(8px,env(safe-area-inset-left));background:radial-gradient(ellipse at 30% -10%,#254953,#101c33 75%);color:#fbfaf5;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;display:grid;place-items:center}
.card{background:#172a3a;border:1px solid #536f78;border-radius:17px;padding:10px;box-shadow:0 8px 24px #050b14a8}
#join,#game{width:min(94vw,540px)}
h1{text-align:center;margin:3px 0 10px}
input,#joinBtn{width:100%;min-height:44px;padding:8px;border-radius:11px;font:inherit;margin-top:6px}
input{border:1px solid #647981;background:#0f2232;color:#fff}
#joinBtn{border:0;background:#ffd575;color:#252128;font-weight:900}
#game{display:grid;gap:8px}
.hidden,#game.hidden{display:none}
.board{display:grid;grid-template-columns:repeat(8,minmax(0,1fr));width:min(74vh,100%,500px);width:min(74dvh,100%,500px);aspect-ratio:1;border:5px solid #f5cb74;border-radius:15px;overflow:hidden;margin:auto;box-shadow:0 12px 25px #0009}
.sq{margin:0;padding:0;border:0;display:grid;place-items:center;position:relative;touch-action:manipulation;-webkit-tap-highlight-color:transparent}
.sq:focus-visible{outline:2px solid #a6fff0;outline-offset:-3px;z-index:1}
.light{background:#eadcbc}.dark{background:linear-gradient(150deg,#466875,#354f60)}
.piece{width:79%;height:79%;border-radius:50%;box-shadow:inset 0 0 0 2px #ffffff45,inset 0 0 0 4px #10182650,0 2px 3px #0008;display:grid;place-items:center}
.red{background:radial-gradient(circle at 35% 22%,#ffa185,#cc3643 72%);border:2px solid #ffad90}
.black{background:radial-gradient(circle at 35% 22%,#7890a8,#17263e 72%);border:2px solid #b5c6dc}
.king:after{content:'♛';font-size:clamp(11px,4.2vw,31px);line-height:1;color:#ffe18a;text-shadow:0 1px #382d27}
.selected{outline:3px solid #ffd166;outline-offset:-3px}
.target:before{content:'';width:34%;height:34%;border-radius:50%;background:#78f4cf;box-shadow:0 0 6px #051e2b}
.status{text-align:center;font-size:1rem;font-weight:900;margin-bottom:6px}
.counts{display:flex;gap:7px}
.pill{flex:1;text-align:center;background:#233c50;border-radius:10px;padding:5px;font-weight:700}
@media (orientation:landscape) and (max-height:510px){
#game{width:min(96vw,680px);grid-template-columns:minmax(140px,1fr) auto;align-items:center}
.board{width:min(89vh,58vw);width:min(89dvh,58vw)}
.king:after{font-size:clamp(9px,5dvh,29px)}
}
</style></head><body>
<section id="join" class="card"><h1>الضامة</h1><input id="name" placeholder="اسم اللاعب"><button id="joinBtn">دخول كلاعب الأسود</button></section>
<section id="game" class="hidden"><div class="card"><div id="status" class="status" role="status">بانتظار بدء اللعبة...</div><div class="counts"><div id="red" class="pill"></div><div id="black" class="pill"></div></div></div><div id="board" class="board" aria-label="لوحة الضامة"></div></section>
<script>
let ws,id,state={},prevFinished=false,prevCount=32,ac=null;const board=document.getElementById('board');function audio(){try{ac=ac||new(window.AudioContext||window.webkitAudioContext)();if(ac.state==='suspended')ac.resume();return ac}catch(e){return null}}function tone(f=600,d=.06,g=.05){const a=audio();if(!a)return;const o=a.createOscillator(),v=a.createGain();o.frequency.value=f;v.gain.setValueAtTime(g,a.currentTime);v.gain.exponentialRampToValueAtTime(.001,a.currentTime+d);o.connect(v).connect(a.destination);o.start();o.stop(a.currentTime+d)}function sfx(k){if(k==='win'){tone(720,.08,.06);setTimeout(()=>tone(980,.14,.07),70)}else if(k==='capture'){tone(340,.08,.07);setTimeout(()=>tone(520,.08,.05),55)}else tone(620,.05,.04)}document.addEventListener('pointerdown',audio,{once:true});
document.getElementById('joinBtn').onclick=()=>{audio();tone(500,.05,.035);const name=document.getElementById('name').value.trim();if(!name)return;ws=new WebSocket(`ws://${location.host}/ws`);ws.onopen=()=>ws.send(JSON.stringify({type:'join',name}));ws.onmessage=e=>{const m=JSON.parse(e.data);if(m.type==='joined'){id=m.id;document.getElementById('join').classList.add('hidden');document.getElementById('game').classList.remove('hidden')}else if(m.type==='state'){state=m;draw()}}};
function draw(){const count=(state.redCount||0)+(state.blackCount||0);if(count<prevCount)sfx('capture');if(state.finished&&!prevFinished)sfx('win');prevCount=count;prevFinished=!!state.finished;document.getElementById('status').textContent=state.message||'';document.getElementById('red').textContent='الأحمر: '+(state.redCount||0);document.getElementById('black').textContent='الأسود: '+(state.blackCount||0);board.innerHTML='';const targets=new Set(state.targets||[]);(state.board||[]).forEach((row,r)=>row.forEach((p,c)=>{const s=document.createElement('button');const dark=(r+c)%2===1;s.className='sq '+(dark?'dark':'light');s.disabled=!dark||!state.canPlay||state.finished;s.setAttribute('aria-label','الصف '+(r+1)+'، العمود '+(c+1)+(p==='empty'?'، فارغة':(p.startsWith('red')?'، أحمر':'، أسود')+(p.endsWith('King')?'، ملك':'')));if(state.selected===`${r},${c}`)s.classList.add('selected');if(targets.has(`${r},${c}`))s.classList.add('target');if(p!=='empty'){const d=document.createElement('div');d.className='piece '+(p.startsWith('red')?'red':'black')+(p.endsWith('King')?' king':'');s.appendChild(d)}s.onclick=()=>{if(dark&&state.canPlay&&!state.finished){sfx('move');ws.send(JSON.stringify({type:'tap',row:r,col:c}))}};board.appendChild(s)}))}
</script></body></html>''';
