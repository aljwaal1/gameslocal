/// Retro Road renderer/input for the LAN web guest. The Android host owns the
/// simulation, including timing, crash detection, score and replay state.
const String retroRoadBrowserScript = r'''
window.mountArcade = function({canvas, hud, controls, send, tone}) {
  const ctx = canvas.getContext('2d');
  const playerY = .82, horizon = .20, interval = 1000 / 30;
  const clamp = (x, lo, hi) => Math.min(hi, Math.max(lo, x));
  const lerp = (a, b, t) => a + (b - a) * t;
  const weatherNames = ['نهار', 'غروب', 'ليل', 'ضباب', 'ثلج', 'مطر'];
  const skies = [
    ['#2099d3', '#c5f1ef'], ['#503e97', '#ffad79'], ['#0a132e', '#435776'],
    ['#7f9aa4', '#d5e6e5'], ['#749fc0', '#e9f6fa'], ['#2b475f', '#8ab0c0']
  ];
  const paint = ['#fe5464', '#ffc542', '#60e7a7', '#c193ff', '#ff9864'];
  const roadNumber = (n) => typeof n === 'number' && Number.isFinite(n);
  const empty = () => ({guest: .5, host: .5, score: 0, day: 1, passed: 0,
    travel: 0, weather: 0, running: false, over: false, result: '',
    guestCrashed: false, hostCrashed: false, cars: []});
  let current = empty(), previous = current, received = 0, blendInterval = 60;
  let connected = false, started = false, pointer = null, pending = null;
  let lastSent = -Infinity, flushTimer = null, predicted = null;
  let replayRequested = false, replayTimer = null;
  let w = 360, h = 480;
  canvas.style.touchAction = 'none';
  canvas.setAttribute?.('aria-label', 'طريق التحمل. اسحب يمينًا أو يسارًا لتوجيه سيارتك.');

  function resetInput() {
    if (pointer !== null) {
      try { canvas.releasePointerCapture(pointer); } catch (_) {}
    }
    pointer = null;
    pending = predicted = null;
    if (flushTimer !== null) clearTimeout(flushTimer);
    flushTimer = null;
    lastSent = -Infinity;
  }
  function resetReplay() {
    replayRequested = false;
    if (replayTimer !== null) clearTimeout(replayTimer);
    replayTimer = null;
  }
  function steerable() {
    return connected && started && current.running && !current.guestCrashed;
  }
  function flush() {
    flushTimer = null;
    if (!steerable() || pending === null) return;
    const now = performance.now(), delay = interval - (now - lastSent);
    if (delay > .0001) {
      flushTimer = setTimeout(flush, Math.ceil(delay));
      return;
    }
    const x = pending;
    pending = null;
    lastSent = now;
    if (predicted?.x === x) predicted.until = now + 200;
    send({action: 'road_control', x});
  }
  function aim(e) {
    const box = canvas.getBoundingClientRect();
    if (!steerable() || box.width <= 0 || !Number.isFinite(e.clientX)) return;
    // At y=.82 the native projection has zero bend and unit scale:
    // screen fraction = world X, regardless of phone aspect ratio.
    const x = clamp((e.clientX - box.left) / box.width, .16, .84);
    pending = x;
    predicted = {x, until: performance.now() + 200};
    if (flushTimer === null) flush();
  }
  canvas.addEventListener('pointerdown', (e) => {
    if (!steerable() || pointer !== null) return;
    e.preventDefault();
    pointer = e.pointerId;
    try { canvas.setPointerCapture(pointer); } catch (_) {}
    aim(e);
  });
  canvas.addEventListener('pointermove', (e) => {
    if (e.pointerId !== pointer || !steerable()) return;
    e.preventDefault();
    aim(e);
  });
  canvas.addEventListener('pointerup', (e) => {
    if (e.pointerId !== pointer) return;
    aim(e); // retain the final drag coordinate even inside a send window
    pointer = null;
  });
  for (const event of ['pointercancel', 'lostpointercapture']) {
    canvas.addEventListener(event, (e) => {
      if (e.pointerId === pointer) pointer = null;
    });
  }
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      // Preserve the rate limiter while discarding the old gesture.
      const previousSend = lastSent;
      resetInput();
      lastSent = previousSend;
    }
  });

  let hasAction = null;
  function updateHud() {
    const canRequest = connected && started && !current.running;
    const action = canRequest ? (replayRequested ? 'بانتظار المضيف…' :
      (current.over ? 'إعادة السباق' : 'ابدأ السباق')) : '';
    if (hasAction !== action) {
      hasAction = action;
      controls.replaceChildren();
      if (action) {
        const button = document.createElement('button');
        button.type = 'button';
        button.textContent = action;
        button.disabled = replayRequested;
        button.onclick = () => {
          if (replayRequested || !connected || !started || current.running) return;
          replayRequested = true;
          updateHud();
          send({action: 'road_start_request'});
          replayTimer = setTimeout(() => {
            resetReplay();
            updateHud();
          }, 2200);
        };
        controls.replaceChildren(button);
      }
    }
    hud.textContent = current.over ? current.result :
      'النقاط ' + current.score + '  ·  اليوم ' + current.day + '  ·  ' +
      weatherNames[current.weather] + '  ·  ' + current.passed + '/40';
  }

  function state(data) {
    if (!data || !connected || !started ||
        (data.action !== 'road_state' && data.action !== 'road_start')) return;
    for (const key of ['remoteX', 'playerX', 'score', 'distance', 'day', 'passed', 'weather']) {
      if (data[key] != null && !roadNumber(data[key])) return;
    }
    const rawCars = data.cars ?? [];
    if (!Array.isArray(rawCars)) return;
    const cars = [];
    for (const car of rawCars) {
      if (!car || !roadNumber(car.x) || !roadNumber(car.y) ||
          !Number.isInteger(car.lane) || car.lane < 0 || car.lane > 4 ||
          !roadNumber(car.factor) || car.factor <= 0) return;
      cars.push({x: car.x, y: car.y, lane: car.lane,
        key: car.lane + ':' + car.x + ':' + car.factor});
    }
    const fresh = data.action === 'road_start';
    const base = fresh ? empty() : current;
    let result = typeof data.resultText === 'string' ? data.resultText : '';
    if (result === 'فزت بالسباق') result = 'فاز اللاعب الآخر';
    else if (result === 'فاز اللاعب الآخر') result = 'فزت بالسباق';
    const next = {
      guest: clamp(data.remoteX ?? base.guest, .16, .84),
      host: clamp(data.playerX ?? base.host, .16, .84),
      score: Math.trunc(data.score ?? base.score),
      day: Math.trunc(data.day ?? base.day),
      passed: Math.trunc(data.passed ?? base.passed),
      travel: data.distance ?? base.travel,
      weather: clamp(Math.trunc(data.weather ?? base.weather), 0, 5),
      running: data.running === true,
      over: data.gameOver === true,
      guestCrashed: data.remoteCrashed === true,
      hostCrashed: data.localCrashed === true,
      result, cars
    };
    if (next.over && !result) {
      next.result = next.guestCrashed && next.hostCrashed ? 'تعادل' :
        next.guestCrashed ? 'فاز اللاعب الآخر' :
        next.hostCrashed ? 'فزت بالسباق' : 'انتهى السباق';
    }
    const now = performance.now();
    if (fresh || next.over || !next.running) resetInput();
    else if (predicted && Math.abs(next.guest - predicted.x) < .00001) predicted = null;
    if (fresh || next.running) resetReplay();
    blendInterval = fresh ? 60 : clamp(now - received, 35, 120);
    previous = fresh || !current.running || !next.running ? next : current;
    if (!current.over && next.over && tone) {
      tone(next.result === 'فزت بالسباق' ? 740 : 160, .25, .055, 'triangle');
    } else if (next.running && tone && next.day > base.day) {
      tone(620, .12, .04, 'sine');
    }
    current = next;
    received = now;
    updateHud();
  }
  function connection(on, ready) {
    on = !!on; ready = !!ready;
    if (!on || !ready || on !== connected || ready !== started) {
      resetInput();
      resetReplay();
      current = empty();
      previous = current;
      received = 0;
    }
    connected = on;
    started = ready;
    updateHud();
  }

  // Mirrors RoadSceneGeometry. Travel moves the projected bend, lane markings
  // and roadside only; it never changes controls or collision calculations.
  const depth = (y) => .035 + .965 * Math.pow(clamp(y, 0, 1.4) / playerY, 1.28);
  function project(x, y, travel) {
    const p = clamp(y, -.3, 1.4) / playerY;
    const forward = clamp(1 - p, 0, 1);
    const bend = .24 * forward * forward * Math.cos(travel * .00165 + forward * 1.45);
    const vertical = p < 0 ? p * .32 : Math.pow(p, 1.28);
    return [w * (.5 + bend + (clamp(x, -1, 2) - .5) * depth(y)),
      h * (horizon + vertical * (playerY - horizon))];
  }
  function polygon(points, color) {
    ctx.beginPath();
    ctx.moveTo(points[0][0], points[0][1]);
    for (let i = 1; i < points.length; i++) ctx.lineTo(points[i][0], points[i][1]);
    ctx.closePath();
    ctx.fillStyle = color;
    ctx.fill();
  }
  function strip(left, right, near, far, travel, color) {
    const n = Math.max(1, Math.ceil((far - near) * 24)), points = [];
    for (let i = 0; i <= n; i++) points.push(project(left, lerp(near, far, i/n), travel));
    for (let i = n; i >= 0; i--) points.push(project(right, lerp(near, far, i/n), travel));
    polygon(points, color);
  }
  function gradient(y1, y2, a, b) {
    const g = ctx.createLinearGradient(0, y1, 0, y2);
    g.addColorStop(0, a); g.addColorStop(1, b);
    return g;
  }
  function circle(x, y, r, color) {
    ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fillStyle = color; ctx.fill();
  }
  function landscape(travel) {
    const weather = current.weather, dark = weather === 2 || weather === 5;
    const [a,b] = skies[weather];
    ctx.fillStyle = gradient(0, h * .28, a, b);
    ctx.fillRect(0, 0, w, h);
    if (weather < 3) {
      const r = Math.min(w, h) * .037;
      circle(w * .78, h * .088, r * 1.6, '#fff1b443');
      circle(w * .78, h * .088, r, weather === 2 ? '#deeaff' : '#ffebb0');
    }
    polygon([[0,h*.19],[w*.14,h*.106],[w*.27,h*.165],[w*.44,h*.085],
      [w*.61,h*.168],[w*.76,h*.131],[w*.92,h*.184],[w,h*.146],[w,h*.32],[0,h*.32]],
      dark ? '#344c61' : weather === 4 ? '#a1c4d1' : '#679a9a');
    ctx.fillStyle = gradient(h * horizon, h, dark ? '#34585b' : '#75af87',
      weather === 4 ? '#dfeff7' : dark ? '#173333' : '#2e7953');
    ctx.fillRect(0, h * horizon, w, h);
    strip(.07,.93,0,1.4,travel, dark ? '#5e6878' : '#baa582');
    strip(.1,.9,0,1.4,travel,gradient(h * horizon,h,'#596777','#202833'));
    for (const edge of [.106,.894]) strip(edge-.004,edge+.004,0,1.4,travel,'#fff4d3');
    for (let i = 0; i < 9; i++) {
      const y = ((i * .17 + travel * .003) % 1.36) - .1;
      if (y < 0) continue;
      for (const lane of [.34,.46,.58,.70]) {
        strip(lane-.003,lane+.003,y,y+.050,travel,'#eff6ffcf');
      }
    }
    const trees = Array.from({length: 18}, (_,i) => ({
      i, y: (i * .166 + travel * .0028) % 1.4
    })).sort((x, y) => x.y - y.y);
    for (const tree of trees) {
      const x = .5 + (tree.i % 2 ? -1 : 1) * (.51 + (tree.i % 5) * .04);
      const [px, py] = project(x, tree.y, travel);
      if (py > h * 1.3) continue;
      const height = Math.min(w,h) * (.13 + (tree.i % 3) * .03) * depth(tree.y);
      ctx.fillStyle = '#604441';
      ctx.fillRect(px-height*.045,py-height*.3,height*.09,height*.30);
      for (let i = 0; i < 3; i++) {
        const top = py - height * (1 - i * .2), spread = height * (.14 + i * .06);
        polygon([[px, top],[px+spread,top+height*.42],[px-spread,top+height*.42]],
          weather === 4 && i === 0 ? '#cdeaf0' : dark ? '#1f4945' : '#2b6551');
      }
    }
  }
  function car(x, y, travel, color, label, crashed, remote) {
    const [px, py] = project(x, y, travel);
    const width = Math.min(w * .088, h * .15) * depth(y);
    const a = width / 2, b = width * 1.9;
    ctx.save();
    ctx.translate(px, py);
    ctx.globalAlpha = remote ? .88 : 1;
    ctx.fillStyle = '#10182195';
    ctx.beginPath(); ctx.ellipse(0, -b*.1, a*1.2, b*.22, 0, 0, Math.PI*2); ctx.fill();
    if (crashed) ctx.rotate(remote ? -.17 : .17);
    ctx.fillStyle = '#111b26';
    for (const left of [-a,a*.63]) {
      ctx.fillRect(left, -b*.36, a*.36, b*.29);
      ctx.fillRect(left, -b*.82, a*.36, b*.22);
    }
    polygon([[-a,-b*.14],[-a*.90,-b*.54],[-a*.67,-b*.85],[-a*.41,-b*.97],
      [a*.41,-b*.97],[a*.67,-b*.85],[a*.9,-b*.54],[a,-b*.14],[a*.77,0],[-a*.77,0]], color);
    polygon([[-a*.65,-b*.56],[-a*.44,-b*.78],[a*.44,-b*.78],[a*.65,-b*.56]], '#20394f');
    polygon([[-a*.43,-b*.52],[-a*.32,-b*.64],[a*.33,-b*.67],[a*.17,-b*.52]], '#8fbdde66');
    ctx.fillStyle = '#1b2739'; ctx.fillRect(-a*.81,-b*.11,a*1.62,b*.10);
    for (const side of [-1,1]) {
      ctx.fillStyle = '#ff385c'; ctx.fillRect(side*a*.64-a*.19,-b*.20,a*.38,b*.08);
    }
    if (crashed) {
      circle(a*.36,-b*.57,a*.33,'#ffbc42');
      circle(-a*.1,-b*.77,a*.34,'#d7dee3b3');
    }
    ctx.restore();
    if (label) {
      // Separating badges horizontally keeps both identifiable when cars overlap.
      const cx = px + (remote ? width*.67 : -width*.67), cy = py - b - (remote ? 12 : 0);
      ctx.font = 'bold 13px system-ui, sans-serif';
      ctx.textAlign = 'center';
      ctx.fillStyle = '#102136ed'; ctx.fillRect(cx-28,cy-16,56,20);
      ctx.fillStyle = color; ctx.fillText(label,cx,cy);
    }
  }
  function draw(now) {
    if (!ctx) return;
    const box = canvas.getBoundingClientRect();
    w = box.width || 360; h = box.height || 480;
    const dpr = clamp(window.devicePixelRatio || 1, 1, 2);
    const pixelsX = Math.round(w * dpr), pixelsY = Math.round(h * dpr);
    if (canvas.width !== pixelsX) canvas.width = pixelsX;
    if (canvas.height !== pixelsY) canvas.height = pixelsY;
    ctx.setTransform(dpr,0,0,dpr,0,0);
    const t = clamp((now - received) / blendInterval, 0, 1);
    const travel = lerp(previous.travel, current.travel, t);
    landscape(travel);
    const oldCars = new Map(previous.cars.map((c) => [c.key, c.y]));
    const renderCars = current.cars.map((c) => ({
      ...c, y: lerp(oldCars.get(c.key) ?? c.y, c.y, t)
    })).sort((a,b) => a.y - b.y);
    for (const c of renderCars) {
      if (c.y >= -.02 && c.y <= 1.25) car(c.x,c.y,travel,paint[c.lane],null,false,false);
    }
    const ownX = predicted && now <= predicted.until && steerable() ?
      predicted.x : lerp(previous.guest,current.guest,t);
    car(lerp(previous.host,current.host,t),playerY,travel,'#ffad60','المضيف',current.hostCrashed,true);
    car(ownX,playerY,travel,'#42dafa','أنت',current.guestCrashed,false);
    if (current.weather === 3) {
      ctx.fillStyle = gradient(0,h * .66,'#e6f0ec54','#e6f0ec00');
      ctx.fillRect(0,0,w,h);
    }
    requestAnimationFrame(draw);
  }
  updateHud();
  requestAnimationFrame(draw);
  return {state, connection};
};
''';
