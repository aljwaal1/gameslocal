import 'arcade_browser_games.dart';

String arcadeBrowserPage(ArcadeBrowserGame game) => '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#0c1428"><title>${game.title} | لوكال جيم</title>
<style>
:root{color-scheme:dark;font-family:system-ui,-apple-system,sans-serif;background:#0c1428;color:#edf7ff}
*{box-sizing:border-box} body{margin:0;min-height:100vh;min-height:100svh;background:radial-gradient(ellipse at top,#203960,#0c1428 60%);padding: max(10px,env(safe-area-inset-top)) max(12px,env(safe-area-inset-right)) max(12px,env(safe-area-inset-bottom)) max(12px,env(safe-area-inset-left))}
main{max-width:540px;margin:auto;display:grid;gap:8px}h1{font-size:clamp(1.35rem,6vw,1.8rem);line-height:1.2;margin:.15rem 0}p{margin:.35rem 0;line-height:1.45}.quiet{font-size:.86rem;color:#c5dbed}
.panel{background:#12233de8;border:1px solid #4b638488;border-radius:16px;padding:12px}header{display:flex;align-items:center;justify-content:space-between;gap:10px}
.badge{font-size:.75rem;color:#83f8d8;border:1px solid #3b8e86;border-radius:99px;padding:4px 9px;white-space:nowrap}
button,input{font:inherit}button{min-height:44px;background:#69e7cb;color:#072729;border:0;border-radius:12px;font-weight:800;padding:8px 15px;cursor:pointer}
button:disabled{opacity:.55;cursor:wait}button:focus-visible,input:focus-visible{outline:2px solid #fdd887;outline-offset:2px}
input:not([type=range]){width:100%;min-height:46px;padding:8px 10px;background:#080f20;color:#fff;border-radius:10px;border:1px solid #627d9f;font-size:16px}
#join form{display:grid;gap:8px} #play{display:grid;gap:6px} #controls{display:grid;gap:5px}
#arena{display:block;touch-action:none;max-width:100%;margin:auto} #sound{font-size:.8rem;background:#264163;color:#effaff;white-space:nowrap;padding:5px 9px}
main[data-plane-live] > #connection,main[data-plane-live] > p:last-child,main[data-plane-live] .badge{position:absolute;width:1px;height:1px;clip-path:inset(50%);overflow:hidden;white-space:nowrap}
main[data-plane-live] #play{grid-template-areas:'hud' 'arena' 'controls' 'status';gap:5px}
main[data-plane-live] #hud{grid-area:hud}main[data-plane-live] #arena{grid-area:arena}main[data-plane-live] #controls{grid-area:controls}main[data-plane-live] #status{grid-area:status;margin:0;text-align:center}
@media (orientation:landscape) and (max-height:540px){main[data-plane-live]{max-width:720px}main[data-plane-live] #play{grid-template-columns:minmax(140px,1fr) minmax(210px,1fr);grid-template-rows:auto auto 1fr;grid-template-areas:'arena hud' 'arena controls' 'arena status';align-items:start}}
[hidden]{display:none!important}
</style></head><body>
<main><header><div><span class="badge">شبكة محلية</span><h1>${game.title}</h1></div>
<button id="sound" type="button" aria-pressed="false">كتم الصوت</button></header>
<p id="connection" class="quiet" role="status">اكتب اسمك للانضمام إلى غرفة أندرويد.</p>
<section id="join" class="panel"><form id="joinForm"><label for="name">اسم اللاعب</label>
<input id="name" required maxlength="32" autocomplete="off" placeholder="اكتب اسمك">
<button id="joinButton" type="submit">انضم إلى الغرفة</button></form></section>
<section id="play" hidden><div id="hud"></div><p id="status" class="quiet"></p>
<canvas id="arena"></canvas><div id="controls"></div></section>
<p class="quiet">${game.instructions}</p></main>
<script>${game.script}</script><script>$_clientScript</script></body></html>''';

const _clientScript = r'''
'use strict';
const byId = id => document.getElementById(id);
const form = byId('joinForm'), nameField = byId('name'), joinButton = byId('joinButton');
const join = byId('join'), play = byId('play'), info = byId('connection');
const sound = byId('sound');
let socket = null, joined = false, started = false, muted = false, audio = null;
let timeout = null, resume = '';
const storageKey = 'gameslocal:'+location.pathname;
try {
  const saved = JSON.parse(sessionStorage.getItem(storageKey) || '{}');
  nameField.value = typeof saved.name === 'string' ? saved.name : '';
  resume = typeof saved.resume === 'string' ? saved.resume : '';
} catch (_) {}

function unlockAudio() {
  if (muted) return;
  try {
    const Audio = window.AudioContext || window.webkitAudioContext;
    if (Audio && (!audio || audio.state === 'closed')) audio = new Audio();
    if (audio && audio.state !== 'running') audio.resume().catch(() => {});
  } catch (_) {}
}

function tone(freq, seconds, amount, wave) {
  if (muted || document.hidden || !audio || audio.state !== 'running' ||
      !Number.isFinite(freq) || !Number.isFinite(seconds) || !Number.isFinite(amount)) return;
  const now = audio.currentTime;
  const osc = audio.createOscillator(), gain = audio.createGain();
  const duration = Math.max(.02, Math.min(seconds, 1.2));
  osc.type = ['sine','square','triangle','sawtooth'].includes(wave) ? wave : 'sine';
  osc.frequency.value = Math.max(40, Math.min(3200, freq));
  gain.gain.setValueAtTime(.001, now);
  gain.gain.linearRampToValueAtTime(Math.max(.001, Math.min(.12, amount)), now + .012);
  gain.gain.exponentialRampToValueAtTime(.001, now + duration);
  osc.connect(gain).connect(audio.destination);
  osc.onended = () => { osc.disconnect(); gain.disconnect(); };
  osc.start(now); osc.stop(now + duration+.01);
}
sound.addEventListener('click', () => {
  muted = !muted;
  sound.setAttribute('aria-pressed', String(muted));
  sound.textContent = muted ? 'تشغيل الصوت' : 'كتم الصوت';
  if (muted && audio) audio.suspend().catch(() => {}); else unlockAudio();
});
document.addEventListener('pointerdown', unlockAudio, {passive:true});

const game = window.mountArcade({
  canvas:byId('arena'), hud:byId('hud'), controls:byId('controls'), status:byId('status'), tone,
  send(data) {
    if (!started || document.hidden || !socket || socket.readyState !== WebSocket.OPEN ||
        socket.bufferedAmount > 8192) return false;
    socket.send(JSON.stringify({type:'move',data}));
    return true;
  }
});

function reset(ws, message) {
  if (socket !== ws) return;
  clearTimeout(timeout);
  socket = null;
  joined = started = false;
  game.connection(false,false);
  play.hidden = true;
  join.hidden = false;
  joinButton.disabled = false;
  joinButton.textContent = 'حاول الانضمام مجددًا';
  info.textContent = message;
}

form.addEventListener('submit', event => {
  event.preventDefault();
  const name = nameField.value.trim();
  if (!name || socket) return;
  unlockAudio();
  info.textContent = 'جارٍ الاتصال بغرفة أندرويد…';
  joinButton.disabled = true;
  const ws = new WebSocket('ws://'+location.host+location.pathname+'/ws');
  socket = ws;
  timeout = setTimeout(() => {
    reset(ws, 'تعذّر الاتصال. تأكد أن الجهازين على نفس الـWi-Fi وأن الغرفة مفتوحة.');
    ws.close();
  }, 6500);
  ws.onopen = () => ws.send(JSON.stringify({type:'join',name,resume}));
  ws.onmessage = e => {
    if (socket !== ws) return;
    let packet;
    try { packet = JSON.parse(e.data); } catch (_) { return; }
    if (!packet || typeof packet !== 'object') return;
    if (packet.type === 'error') {
      reset(ws, String(packet.message || 'تعذر الانضمام.'));
      ws.close();
    } else if (packet.type === 'joined') {
      clearTimeout(timeout);
      joined = true; started = packet.started === true;
      resume = typeof packet.resume === 'string' ? packet.resume : '';
      try { sessionStorage.setItem(storageKey, JSON.stringify({name,resume})); } catch (_) {}
      join.hidden = true; play.hidden = false;
      info.textContent = started ? 'متصل بغرفة أندرويد' : 'تم الانضمام. بانتظار بدء المضيف.';
      game.connection(true, started);
    } else if (joined && packet.type === 'start') {
      started = true;
      info.textContent = 'متصل بغرفة أندرويد';
      game.connection(true,true);
    } else if (started && packet.type === 'state' && packet.data) {
      game.state(packet.data);
    }
  };
  ws.onclose = () => reset(ws, joined
    ? 'انقطع الاتصال. جرّب إعادة الانضمام أو اطلب رابطًا جديدًا.'
    : 'تعذر الدخول. تأكد أن الغرفة مفتوحة ومقعد الضيف متاح.');
  ws.onerror = () => {
    reset(ws,'تعذّر الاتصال. تحقق من الـWi-Fi والغرفة.');
    ws.close();
  };
});
window.addEventListener('pagehide', () => {
  if (socket) socket.close();
  game.connection(false,false);
});
''';
