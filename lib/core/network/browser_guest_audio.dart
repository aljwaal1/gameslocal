/// Shared offline sound control for the Android-hosted Safari invitations.
const browserGuestAudioControl = '''<div id="guestAudio">
<button id="sound" type="button" aria-describedby="soundStatus">تفعيل الصوت</button>
<span id="soundStatus" role="status" aria-live="polite"></span></div>''';

const browserGuestAudioStyle = '''<style>
#guestAudio{display:flex;align-items:center;gap:4px;max-width:100%;min-width:0}
#guestAudio #sound{width:auto;min-height:44px;font:inherit;font-size:.82rem;font-weight:800;white-space:nowrap;margin:0;padding:5px 9px;border:1px solid #718aab;border-radius:10px;background:#264163;color:#effaff;cursor:pointer}
#guestAudio #sound:focus-visible{outline:2px solid #fdd887;outline-offset:2px}
#guestAudio #sound:disabled{opacity:.65;cursor:default}
#soundStatus{position:absolute;width:1px;height:1px;padding:0;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
</style>''';

const browserGuestAudioScript = r'''
(() => {
  'use strict';
  const sound = document.getElementById('sound');
  const status = document.getElementById('soundStatus');
  const Audio = window.AudioContext || window.webkitAudioContext;
  let context = null, mode = Audio ? 'idle' : 'unsupported';
  let request = 0, pending = null;
  const playing = new Set();
  const ui = {
    idle: ['تفعيل الصوت', 'اضغط للاستماع إلى نغمة اختبار.'],
    pending: ['جارٍ تفعيل الصوت…', 'جارٍ تفعيل أصوات اللعبة.'],
    ready: ['كتم الصوت', 'صوت اللعبة مفعّل. إذا لم تسمع النغمة، تحقق من مستوى الصوت والوضع الصامت.'],
    muted: ['تشغيل الصوت', 'أصوات اللعبة مكتومة.'],
    retry: ['إعادة تفعيل الصوت', 'توقّف صوت اللعبة. اضغط لتجربة تشغيله مجددًا.'],
    unsupported: ['الصوت غير متاح', 'هذا المتصفح لا يدعم أصوات اللعبة.']
  };
  function update(next) {
    mode = next;
    sound.textContent = ui[next][0];
    status.textContent = ui[next][1];
    sound.disabled = next === 'unsupported' || next === 'pending';
  }
  function stopEffects() {
    for (const stop of playing) stop();
    playing.clear();
  }
  function abandon(next) {
    request++;
    clearTimeout(pending);
    stopEffects();
    const old = context;
    context = null;
    if (old && old.state !== 'closed') {
      try { old.close().catch(() => {}); } catch (_) {}
    }
    update(next);
  }
  function tone(freq, seconds, amount, wave) {
    const ctx = context;
    if (mode !== 'ready' || document.hidden || !ctx || ctx.state !== 'running' ||
        ![freq, seconds, amount].every(Number.isFinite)) return;
    let osc, gain, dispose;
    try {
      const now = ctx.currentTime;
      const duration = Math.max(.02, Math.min(seconds, 1.2));
      osc = ctx.createOscillator();
      gain = ctx.createGain();
      osc.type = ['sine','square','triangle','sawtooth'].includes(wave) ? wave : 'sine';
      osc.frequency.value = Math.max(40, Math.min(3200, freq));
      gain.gain.setValueAtTime(.001, now);
      gain.gain.linearRampToValueAtTime(Math.max(.001, Math.min(.12, amount)), now + .012);
      gain.gain.exponentialRampToValueAtTime(.001, now + duration);
      osc.connect(gain); gain.connect(ctx.destination);
      dispose = () => {
        playing.delete(dispose);
        try { osc.disconnect(); } catch (_) {}
        try { gain.disconnect(); } catch (_) {}
      };
      playing.add(dispose);
      osc.onended = dispose;
      osc.start(now); osc.stop(now + duration + .01);
    } catch (_) {
      if (dispose) dispose();
      abandon('retry');
    }
  }
  function enable(preview) {
    if (!Audio || document.hidden || mode === 'pending') return;
    const token = ++request;
    update('pending');
    try {
      const ctx = new Audio();
      context = ctx;
      ctx.addEventListener('statechange', () => {
        if (context === ctx && mode === 'ready' && ctx.state !== 'running') abandon('retry');
      });
      // Call resume in the originating click/submit stack, not a WebSocket callback.
      const start = ctx.state === 'running' ? undefined : ctx.resume();
      pending = setTimeout(() => { if (token === request && mode === 'pending') abandon('retry'); }, 1800);
      Promise.resolve(start).then(() => {
        if (token !== request || context !== ctx || document.hidden) return;
        clearTimeout(pending);
        if (ctx.state !== 'running') { abandon('retry'); return; }
        update('ready');
        if (preview) tone(660, .16, .085, 'triangle');
      }, () => { if (token === request) abandon('retry'); });
    } catch (_) { abandon('retry'); }
  }
  sound.addEventListener('click', () => {
    if (mode === 'ready' || mode === 'pending') abandon('muted');
    else enable(true);
  });
  function interrupt() {
    if (mode === 'ready' || mode === 'pending') abandon('retry');
  }
  document.addEventListener('visibilitychange', () => { if (document.hidden) interrupt(); });
  window.addEventListener('pagehide', interrupt);
  window.gamesLocalAudio = {
    tone,
    joinGesture() { if (mode === 'idle') enable(true); },
    place(container) { if (container) container.appendChild(document.getElementById('guestAudio')); }
  };
  update(mode);
})();
''';
