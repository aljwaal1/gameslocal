const String checkersIphoneHtml = r'''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>الضامة</title><style>
*{box-sizing:border-box}
html,body{height:100%;overflow:hidden}
body{margin:0;padding:max(8px,env(safe-area-inset-top)) max(8px,env(safe-area-inset-right)) max(8px,env(safe-area-inset-bottom)) max(8px,env(safe-area-inset-left));background:radial-gradient(ellipse at 30% -10%,#e4efef,#f4f7fc 75%);color:#0f172a;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;display:grid;place-items:center}
.card{background:linear-gradient(145deg,#fff,#f5faf9);border:1px solid #0f172a1a;border-radius:17px;padding:10px;box-shadow:0 8px 24px #0f172a14}
#join,#game{width:min(94vw,540px)}
h1{text-align:center;margin:3px 0 10px}
input,#joinBtn{width:100%;min-height:44px;padding:8px;border-radius:11px;font:inherit;margin-top:6px}
input{border:1px solid #647981;background:#f4f7fc;color:#0f172a}
#joinBtn{border:0;background:#f5b82e;color:#252128;font-weight:900}
#game{display:grid;gap:8px}
.hidden,#game.hidden{display:none}
.table{width:min(72vh,100%,500px);width:min(72dvh,100%,500px);padding:clamp(6px,2vw,10px);margin:auto;border:3px solid #f5b82e;border-radius:25px;background:linear-gradient(to bottom right,rgb(var(--table-rgb,7 59 58)/.98),rgb(var(--table-rgb,7 59 58)/.72));box-shadow:0 10px 22px #0004,0 0 12px #f5b82e33}
.board{display:grid;grid-template-columns:repeat(8,minmax(0,1fr));grid-template-rows:repeat(8,minmax(0,1fr));aspect-ratio:1;border-radius:14px;overflow:hidden}
.sq{margin:0;padding:0;border:0;display:grid;place-items:center;position:relative;touch-action:manipulation;-webkit-tap-highlight-color:transparent}
.sq:focus-visible{outline:2px solid #a6fff0;outline-offset:-3px;z-index:1}
.light{background:linear-gradient(145deg,#eadfc1,#e7d9b9)}.dark{background:linear-gradient(145deg,#4b6873,#345461)}
.piece{width:83%;height:83%;border-radius:50%;box-shadow:inset 0 0 0 2px #ffffff45,inset 0 0 0 4px #10182650,0 2px 3px #0008;display:grid;place-items:center}
.red{background:radial-gradient(circle at 35% 22%,#ff9571 4%,#e54342 55%,#8d2130);border:2px solid #ffba9c}
.black{background:radial-gradient(circle at 35% 22%,#7d90a8 4%,#293a52 55%,#0a1324);border:2px solid #bacbe2}
.king:after{content:'♛';font-size:clamp(11px,4.2vw,31px);line-height:1;color:#ffe18a;text-shadow:0 1px #382d27}
.selected{box-shadow:inset 0 0 0 2px #ffd99a}
.target{box-shadow:inset 0 0 0 2px #9affdb}
.target:before{content:'';width:36%;height:36%;border-radius:50%;background:#7dffd425;border:1px solid #a4ffe5}
.forced:not(.selected){box-shadow:inset 0 0 0 2px #ff9361}
.forced:after{content:"⚡︎";position:absolute;inset:1px 2px auto auto;color:#ffd09f;font-size:clamp(9px,3vw,17px);text-shadow:0 1px 2px #000}
.capture:before{content:"×";display:grid;place-items:center;width:60%;height:60%;color:#d1fff2;font-weight:800}
.target:focus-visible{outline:2px solid #d1fff2}
.status{text-align:center;font-size:1rem;font-weight:900;margin-bottom:6px}
.counts{display:flex;gap:7px}
.pill{flex:1;text-align:center;background:#edf2f5;border:1px solid transparent;border-radius:10px;padding:6px;font-weight:800}
#red{color:#a32740;background:#fbeaf0}.pill.active{border-color:currentColor}
.identity{display:block;text-align:center;color:#44556a;font-size:.83rem;padding-top:6px}
@media (orientation:landscape) and (max-height:510px){
#game{width:min(96vw,680px);grid-template-columns:minmax(140px,1fr) auto;align-items:center}
.table{width:min(89vh,58vw);width:min(89dvh,58vw)}
.king:after{font-size:clamp(9px,5dvh,29px)}
}
</style></head><body>
<section id="join" class="card"><h1>الضامة</h1><input id="name" placeholder="اسم اللاعب" aria-label="اسم اللاعب"><button id="joinBtn">دخول كلاعب الأسود</button></section>
<section id="game" class="hidden"><div class="card"><div id="status" class="status" role="status">بانتظار بدء اللعبة...</div><div class="counts"><div id="red" class="pill"></div><div id="black" class="pill"></div></div><span id="identity" class="identity">أنت الأسود • اللعب عبر الشبكة</span></div><div class="table"><div id="board" class="board" aria-label="لوحة الضامة"></div></div></section>
<script>
let ws,id,state={},prevFinished=false,prevCount=32,ac=null;const board=document.getElementById('board');function audio(){try{ac=ac||new(window.AudioContext||window.webkitAudioContext)();if(ac.state==='suspended')ac.resume();return ac}catch(e){return null}}function tone(f=600,d=.06,g=.05){const a=audio();if(!a)return;const o=a.createOscillator(),v=a.createGain();o.frequency.value=f;v.gain.setValueAtTime(g,a.currentTime);v.gain.exponentialRampToValueAtTime(.001,a.currentTime+d);o.connect(v).connect(a.destination);o.start();o.stop(a.currentTime+d)}function sfx(k){if(k==='win'){tone(720,.08,.06);setTimeout(()=>tone(980,.14,.07),70)}else if(k==='capture'){tone(340,.08,.07);setTimeout(()=>tone(520,.08,.05),55)}else tone(620,.05,.04)}document.addEventListener('pointerdown',audio,{once:true});
document.getElementById('joinBtn').onclick=()=>{audio();tone(500,.05,.035);const name=document.getElementById('name').value.trim();if(!name)return;ws=new WebSocket(`ws://${location.host}${location.pathname}ws`);ws.onopen=()=>ws.send(JSON.stringify({type:'join',name}));ws.onmessage=e=>{const m=JSON.parse(e.data);if(m.type==='joined'){id=m.id;document.getElementById('join').classList.add('hidden');document.getElementById('game').classList.remove('hidden')}else if(m.type==='state'){state=m;draw()}}};
function draw(){const color=state.tableColor;
  const rgb=typeof color==='string'&&/^#[0-9a-f]{6}$/i.test(color) ? [1,3,5].map(i=>parseInt(color.slice(i,i+2),16)).join(' ') : '7 59 58';
  board.parentElement.style.setProperty('--table-rgb',rgb);
  const count=(state.redCount||0)+(state.blackCount||0);if(count<prevCount)sfx('capture');if(state.finished&&!prevFinished)sfx('win');prevCount=count;prevFinished=!!state.finished;document.getElementById('status').textContent=state.message||'';document.getElementById('red').textContent='الأحمر: '+(state.redCount||0);document.getElementById('black').textContent='الأسود: '+(state.blackCount||0);document.getElementById('red').classList.toggle('active',!state.finished&&state.redTurn===true);document.getElementById('black').classList.toggle('active',!state.finished&&state.redTurn===false);document.getElementById('identity').textContent=state.seat===false?'مشاهدة فقط':'أنت الأسود • اللعب عبر الشبكة';board.innerHTML='';const targets=new Set(state.targets||[]);const sources=new Set(state.sources||[]), forced=new Set(state.forced||[]), captureTargets=new Set(state.captureTargets||[]);(state.board||[]).forEach((row,r)=>row.forEach((p,c)=>{const s=document.createElement('button');const dark=(r+c)%2===1;s.className='sq '+(dark?'dark':'light');const available=dark||sources.has(`${r},${c}`)||targets.has(`${r},${c}`);s.disabled=!available||!state.canPlay||state.finished;s.setAttribute('aria-label','الصف '+(r+1)+'، العمود '+(c+1)+(p==='empty'?'، فارغة':(p.startsWith('red')?'، أحمر':'، أسود')+(p.endsWith('King')?'، ملك':'')));if(state.selected===`${r},${c}`){s.classList.add('selected');s.setAttribute('aria-label',s.getAttribute('aria-label')+'، محدد')}if(forced.has(`${r},${c}`)){s.classList.add('forced');s.setAttribute('aria-label',s.getAttribute('aria-label')+'، أسر إجباري')}
if(targets.has(`${r},${c}`)){const capture=captureTargets.has(`${r},${c}`);
  s.classList.add('target');if(capture)s.classList.add('capture');
  s.setAttribute('aria-label',s.getAttribute('aria-label')+(capture?'، وجهة أسر':'، نقلة متاحة'))}if(p!=='empty'){const d=document.createElement('div');d.className='piece '+(p.startsWith('red')?'red':'black')+(p.endsWith('King')?' king':'');s.appendChild(d)}s.onclick=()=>{if(available&&state.canPlay&&!state.finished){sfx('move');ws.send(JSON.stringify({type:'tap',row:r,col:c}))}};board.appendChild(s)}))}
</script></body></html>''';
