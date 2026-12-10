/// Guest-only renderer for the native Fuel Plane LAN simulation.
const String fuelPlaneBrowserScript = r'''
'use strict';
window.mountArcade = function({canvas, hud, controls, status, send, tone}) {
  const width = 400, height = 540;
  const ctx = canvas.getContext('2d');
  canvas.width = width;
  canvas.height = height;
  Object.assign(canvas.style, {
    display: 'block', width: '100%', maxWidth: 'min(400px, 50vh)',
    height: 'auto', marginInline: 'auto', touchAction: 'none',
    userSelect: 'none', webkitTouchCallout: 'none', borderRadius: '16px',
  });
  if (typeof CSS !== 'undefined' && CSS.supports('height', '1svh')) {
    canvas.style.maxWidth = 'min(400px, 50svh)';
  }
  canvas.setAttribute('aria-label', 'ميدان طائرة الوقود');
  hud.dir = controls.dir = status.dir = 'rtl';

  const metrics = document.createElement('div');
  metrics.style.cssText = 'font-weight:700;line-height:1.45;color:#ecfeff';
  const fuelGauge = document.createElement('progress');
  fuelGauge.max = 100;
  fuelGauge.setAttribute('aria-label', 'وقود طائرتك');
  fuelGauge.style.cssText = 'width:100%;height:9px;accent-color:#22d3ee;display:block';
  hud.replaceChildren(metrics, fuelGauge);

  const startButton = document.createElement('button');
  startButton.type = 'button';
  const steering = document.createElement('input');
  steering.type = 'range';
  steering.dir = 'ltr';
  steering.min = '.08';
  steering.max = '.92';
  steering.step = '.001';
  steering.value = '.5';
  steering.setAttribute('aria-label', 'اتجاه الطائرة');
  steering.style.cssText = 'width:100%;min-height:44px;accent-color:#22d3ee;touch-action:pan-y';
  controls.replaceChildren(startButton, steering);

  let online = false, ready = false, snapshot = null, requested = false;
  let pointer = null, pending = null, sendTimer = null;
  let lastMove = -Infinity, lastValue = null, startTimer = null, alarm = null;
  const interval = 1000 / 30;
  const clip = (n, min, max) => Math.min(max, Math.max(min, n));
  const valid = n => typeof n === 'number' && Number.isFinite(n);
  const number = (n, fallback) => valid(n) ? n : fallback;
  const canSteer = () => online && ready && !document.hidden &&
    !!snapshot && snapshot.running && snapshot.guestAlive;

  function mute() {
    if (alarm !== null) clearInterval(alarm);
    alarm = null;
  }

  function warn() {
    // Brief pulses so a disconnected or hidden client cannot leave a tone on.
    if (!canSteer() || snapshot.guestFuel > 8) return mute();
    tone(970, .095, .045, 'triangle');
  }

  function syncAlarm() {
    if (!canSteer() || snapshot.guestFuel > 8) return mute();
    if (alarm !== null) return;
    warn();
    alarm = setInterval(warn, 550);
  }

  function release() {
    if (pointer !== null && canvas.hasPointerCapture(pointer)) {
      canvas.releasePointerCapture(pointer);
    }
    pointer = null;
  }

  function clearInput(resetClock) {
    release();
    if (sendTimer !== null) clearTimeout(sendTimer);
    sendTimer = null;
    pending = null;
    if (resetClock) { lastMove = -Infinity; lastValue = null; }
  }

  function clearRequest() {
    if (startTimer !== null) clearTimeout(startTimer);
    startTimer = null;
    requested = false;
  }

  function flush() {
    sendTimer = null;
    if (!canSteer() || pending === null) {
      pending = null;
      return;
    }
    const now = performance.now();
    if (now - lastMove < interval) {
      sendTimer = setTimeout(flush, Math.ceil(interval - now + lastMove));
      return;
    }
    const x = pending;
    pending = null;
    if (x === lastValue) return;
    lastMove = now;
    lastValue = x;
    send({action: 'plane_control', x});
  }

  function aim(x) {
    if (!canSteer() || !valid(x)) return;
    pending = clip(x, .08, .92);
    steering.value = String(pending);
    if (sendTimer === null) flush();
  }

  function aimFromTouch(event) {
    const bounds = canvas.getBoundingClientRect();
    if (bounds.width > 0) aim((event.clientX - bounds.left) / bounds.width);
  }
  canvas.addEventListener('pointerdown', event => {
    if (!canSteer() || pointer !== null || event.button !== 0) return;
    pointer = event.pointerId;
    canvas.setPointerCapture(pointer);
    aimFromTouch(event);
  });
  canvas.addEventListener('pointermove', event => {
    if (event.pointerId === pointer) aimFromTouch(event);
  });
  canvas.addEventListener('pointerup', event => {
    if (event.pointerId !== pointer) return;
    aimFromTouch(event);
    release();
  });
  canvas.addEventListener('pointercancel', event => {
    if (event.pointerId === pointer) clearInput(false);
  });
  canvas.addEventListener('lostpointercapture', event => {
    if (event.pointerId === pointer) pointer = null;
  });
  steering.addEventListener('input', () => aim(Number(steering.value)));
  startButton.addEventListener('click', () => {
    if (!online || !ready || document.hidden || requested ||
        (snapshot && snapshot.running)) return;
    requested = true;
    send({action: 'plane_start_request'});
    startTimer = setTimeout(() => { clearRequest(); ui(); }, 2800);
    ui();
  });

  function result(s) {
    if (s.coop) return 'انتهت المهمة التعاونية • مجموع النقاط ' +
      (s.guestScore + s.hostScore);
    if (!s.guestAlive && !s.hostAlive) return 'تعادل';
    if (!s.hostAlive) return 'فزت بالمواجهة';
    if (!s.guestAlive) return 'فاز اللاعب الآخر';
    return 'انتهت الجولة';
  }
  function ui() {
    const s = snapshot;
    const fuel = s ? Math.ceil(s.guestFuel) : 0;
    const low = !!s && s.running && s.guestAlive && s.guestFuel <= 8;
    metrics.textContent = s ?
      'وقودك ' + fuel + '% | نقاطك ' + s.guestScore +
      ' | حياتك ' + (s.guestAlive ? 1 : 0) + ' | المرحلة ' + s.level :
      'وقودك — | نقاطك — | حياتك —';
    fuelGauge.value = s ? s.guestFuel : 0;
    fuelGauge.style.accentColor = low ? '#fb7185' : '#22d3ee';
    startButton.hidden = !!s && s.running;
    startButton.disabled = !online || !ready || requested || document.hidden;
    startButton.textContent = requested ? 'بانتظار الجولة…' :
      s && s.gameOver ? 'إعادة الجولة' : 'ابدأ الجولة';
    steering.hidden = !s || !s.running;
    steering.disabled = !canSteer();
    if (!online) status.textContent = 'بانتظار الاتصال بالمضيف';
    else if (!ready) status.textContent = 'متصل • بانتظار فتح اللعبة على جهاز المضيف';
    else if (requested) status.textContent = 'أُرسل طلب بدء الجولة';
    else if (s && s.gameOver) status.textContent = result(s);
    else if (s && s.running) status.textContent = !s.guestAlive ? 'تحطمت طائرتك • شاهد بقية المهمة' :
      low ? 'وقود حرج • التقط عبوة الوقود البرتقالية' : 'اسحب يمينًا ويسارًا • إطلاق النار تلقائي';
    else status.textContent = 'جاهز للطيران مع المضيف';
  }

  const sea = ctx.createLinearGradient(0, 0, 0, height);
  sea.addColorStop(0, '#0e6587');
  sea.addColorStop(.58, '#0a4a6a');
  sea.addColorStop(1, '#082e4c');

  function path(points) {
    ctx.beginPath();
    points.forEach(([x, y], i) => i ? ctx.lineTo(x, y) : ctx.moveTo(x, y));
    ctx.closePath();
  }
  function backdrop(distance) {
    ctx.fillStyle = sea;
    ctx.fillRect(0, 0, width, height);
    for (let i = 0; i < 42; ++i) {
      const x = (i * 93.23) % width;
      const y = (i * 113.29 + distance * 2.15) % (height + 26) - 13;
      ctx.strokeStyle = i % 5 === 0 ? '#5eead45e' : '#7dd3fc34';
      ctx.lineWidth = i % 5 === 0 ? 1.5 : 1;
      ctx.beginPath();
      ctx.moveTo(x, y);
      ctx.quadraticCurveTo(x + 7, y - 4, x + 15 + i % 6, y);
      ctx.stroke();
    }
    ctx.fillStyle = '#2dd4bf35';
    ctx.fillRect(0, 0, 2, height);
    ctx.fillRect(width - 2, 0, 2, height);
  }

  function aircraft(x, y, span, color, shade, tag) {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(span, span * 1.13);
    ctx.shadowColor = '#021627';
    ctx.shadowBlur = 7;
    ctx.shadowOffsetY = 4;
    path([[0,-.52],[.13,-.19],[.47,.15],[.45,.27],[.13,.17],[.2,.39],
      [.16,.47],[0,.38],[-.16,.47],[-.2,.39],[-.13,.17],
      [-.45,.27],[-.47,.15],[-.13,-.19]]);
    ctx.fillStyle = color;
    ctx.fill();
    ctx.shadowBlur = ctx.shadowOffsetY = 0;
    path([[0,-.49],[.13,-.19],[.47,.15],[.45,.27],[.13,.17],[.2,.39],
      [.16,.47],[0,.38]]);
    ctx.fillStyle = shade;
    ctx.fill();
    ctx.fillStyle = '#f0faff';
    ctx.beginPath();
    ctx.ellipse(0, -.13, .073, .14, 0, 0, 2 * Math.PI);
    ctx.fill();
    ctx.restore();
    if (tag) {
      ctx.fillStyle = '#ecfeff';
      ctx.font = '700 13px system-ui';
      ctx.textAlign = 'center';
      ctx.fillText(tag, x, y + span * .81);
    }
  }

  function object(o) {
    const x = o.x * width, y = o.y * height;
    const scale = .66 + .34 * clip(o.y, -.08, 1.12) / .82;
    const r = clip(o.size, .015, .12) * width * .74 * scale;
    if (o.type === 2 || o.type === 3) {
      aircraft(x, y, r * 2.2, '#fb7185', '#be123c');
      return;
    }
    ctx.save();
    ctx.translate(x, y);
    if (o.type === 0) {
      ctx.shadowColor = '#f59e0b';
      ctx.shadowBlur = 9;
      ctx.fillStyle = '#f59e0b';
      ctx.fillRect(-r * .7, -r * .75, r * 1.4, r * 1.5);
      ctx.shadowBlur = 0;
      ctx.strokeStyle = '#fef3c7';
      ctx.lineWidth = 2;
      ctx.strokeRect(-r * .7, -r * .75, r * 1.4, r * 1.5);
      ctx.fillStyle = '#fff7dc';
      ctx.fillRect(-r * .29, -r * .95, r * .58, r * .23);
      ctx.fillRect(-r * .42, -r * .09, r * .84, r * .18);
      ctx.fillRect(-r * .09, -r * .43, r * .18, r * .84);
    } else {
      path([[0,-r*1.23],[r*.64,-r*.58],[r*.63,r*.8],[0,r*1.1],
        [-r*.63,r*.8],[-r*.64,-r*.58]]);
      ctx.fillStyle = '#4338ca';
      ctx.strokeStyle = '#c7d2fe';
      ctx.lineWidth = 2;
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = '#dbeafe';
      ctx.fillRect(-r * .28, -r * .4, r * .56, r * .75);
    }
    ctx.restore();
  }

  function draw() {
    const s = snapshot;
    backdrop(s ? s.distance : 0);
    if (!s) return;
    s.objects.forEach(object);
    for (const b of s.bullets) {
      const x = b.x * width, y = b.y * height;
      ctx.fillStyle = b.remote ? '#67e8f9' : '#e9d5ff';
      ctx.fillRect(x - 2, y - 6, 4, 12);
    }
    const span = Math.min(width * .147, height * .205);
    if (s.hostAlive) aircraft(s.hostX * width, height * .82, span, '#c084fc', '#7e22ce',
      Math.abs(s.hostX - s.guestX) < .08 && s.guestAlive ? '' : 'المضيف');
    if (s.guestAlive) aircraft(s.guestX * width, height * .82, span, '#22d3ee', '#0369a1', 'أنت');
    if (s.running && s.guestAlive && s.guestFuel <= 8) {
      ctx.strokeStyle = '#fb7185';
      ctx.lineWidth = 5;
      ctx.strokeRect(2.5, 2.5, width - 5, height - 5);
    }
  }
  function state(data) {
    if (!online || !ready || !data ||
        (data.action !== 'plane_start' && data.action !== 'plane_state')) return;
    const newRound = data.action === 'plane_start' ||
      (data.running === true && (!snapshot || !snapshot.running));
    if (newRound) { clearInput(false); lastValue = null; clearRequest(); mute(); }
    const coord = val => clip(number(val, .5), .08, .92);
    const list = val => Array.isArray(val) ?
      val.slice(0, 256).filter(item => item && valid(item.x) && valid(item.y)) : [];
    snapshot = {
      running: data.running === true, gameOver: data.gameOver === true,
      coop: data.mode === 1, guestAlive: data.remoteAlive === true, hostAlive: data.alive === true,
      guestX: coord(data.remoteX), hostX: coord(data.planeX),
      guestFuel: clip(number(data.remoteFuel, 0), 0, 100),
      guestScore: Math.max(0, number(data.remoteScore, 0)),
      hostScore: Math.max(0, number(data.score, 0)),
      distance: Math.max(0, number(data.distance, 0)),
      level: Math.max(1, number(data.level, 1)),
      objects: list(data.objects).filter(o => [0, 1, 2, 3].includes(o.type) && valid(o.size)),
      bullets: list(data.bullets),
    };
    if (!canSteer()) clearInput(false);
    if (pointer === null && pending === null &&
        (newRound || document.activeElement !== steering)) {
      steering.value = String(snapshot.guestX);
    }
    draw();
    ui();
    syncAlarm();
  }
  function connection(connected, started) {
    const wasReady = ready;
    online = connected === true;
    ready = online && started === true;
    if (!ready || !wasReady) {
      clearInput(true);
      clearRequest();
      mute();
      snapshot = null;
      steering.value = '.5';
    }
    draw();
    ui();
  }

  document.addEventListener('visibilitychange', () => {
    if (document.hidden) { clearInput(false); mute(); }
    ui();
    syncAlarm();
  });
  window.addEventListener('pagehide', () => { clearInput(false); mute(); });
  draw();
  ui();
  return {state, connection};
};
''';
