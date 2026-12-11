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
    ['#53b9db', '#d3f4ec'], ['#674d91', '#ffbc78'], ['#111f36', '#42536d'],
    ['#a9bec6', '#d8e1df'], ['#adc8d9', '#e8f0f2'], ['#566c82', '#99acb3']
  ];
  const hostPaint='#43c7f4', guestPaint='#ffa45d';
  const paint = ['#f25451', '#f7c952', '#57d5a2', '#b694f4', '#f9a96c'];
  const roadNumber = (n) => typeof n === 'number' && Number.isFinite(n);
  const empty = () => ({guest: .5, host: .5, score: 0, day: 1, passed: 0, best: 0,
    travel: 0, weather: 0, running: false, over: false, result: '',
    guestCrashed: false, hostCrashed: false, cars: []});
  let current = empty(), previous = current, received = 0, blendInterval = 60;
  let connected = false, started = false, pointer = null, pending = null;
  let lastSent = -Infinity, flushTimer = null, aimTarget = null;
  let replayRequested = false, replayTimer = null;
  let w = 360, h = 480;
  Object.assign(canvas.style,{
    touchAction:'none', borderRadius:'18px', width:'100%',
    height:'clamp(280px, 62vh, 690px)'
  });
  if (typeof CSS!=='undefined' && CSS.supports('height','1svh')) {
    canvas.style.height='clamp(280px, 62svh, 690px)';
  }
  canvas.setAttribute('aria-label',
    'طريق التحمل. سيارتك برتقالية وسيارة المضيف زرقاء. اسحب يمينًا أو يسارًا لتوجيه سيارتك.');
  const scene=document.createElement('div');
  scene.style.position='relative';
  canvas.before(scene); scene.append(canvas);
  scene.append(controls);
  Object.assign(controls.style,{
    position:'absolute',inset:'0',placeContent:'center',padding:'12px',
    pointerEvents:'none'
  });
  Object.assign(hud.style,{
    background:'#f1f5f5',color:'#243d4a',borderRadius:'12px',padding:'6px 12px',
    fontWeight:'700', fontSize:'12px'
  });
  const stats=document.createElement('div');
  Object.assign(stats.style,{display:'flex',justifyContent:'space-between',gap:'8px'});
  const values=['النقاط','اليوم','الأفضل'].map(label=>{
    const wrap=document.createElement('span'), value=document.createElement('b');
    wrap.append(label+': ',value); stats.append(wrap); return value;
  });
  const track=document.createElement('div'), bar=document.createElement('progress');
  const weatherLabel=document.createElement('span');
  Object.assign(track.style,{display:'flex',alignItems:'center',gap:'10px',marginTop:'4px'});
  Object.assign(bar.style,{flex:'1',height:'4px',accentColor:'#398d96'});
  Object.assign(weatherLabel.style,{fontSize:'11px',color:'#496470'});
  bar.max=40; bar.setAttribute('aria-label','عدد السيارات التي تجاوزتها');
  const seats=document.createElement('div');
  Object.assign(seats.style,{display:'flex',justifyContent:'center',gap:'9px',marginTop:'4px'});
  for (const [label,color] of [['أنت',guestPaint],['المضيف',hostPaint]]) {
    const key=document.createElement('span'), marker=document.createElement('span');
    Object.assign(marker.style,{display:'inline-block',width:'10px',height:'10px',borderRadius:'50%',
      border:'1px solid #385264',background:color,marginInlineEnd:'4px'});
    marker.setAttribute('aria-hidden','true');
    key.append(marker,label);seats.append(key);
  }
  track.append(bar,weatherLabel); hud.replaceChildren(stats,track,seats);
  const pedals=document.createElement('div');
  Object.assign(pedals.style,{
    display:'grid',gridTemplateColumns:'1fr 1fr',direction:'ltr',gap:'10px'
  });
  const buttons=[[-1,'← يسار'],[1,'يمين →']].map(([dir,label])=>{
    const button=document.createElement('button');
    button.type='button'; button.textContent=label;
    Object.assign(button.style,{background:'#285d69',color:'#fff'});
    button.onclick=()=>{
      if (steerable()) queueAim(clamp((aimTarget ?? current.guest)+dir*.034*
        (current.weather===4 ? 1.45 : current.weather===5 ? 1.22 : 1),.16,.84));
    };
    pedals.append(button);
    return button;
  });
  scene.after(pedals);

  function resetInput() {
    const id = pointer;
    pointer = null;
    if (id !== null) {
      try { if (canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id); } catch (_) {}
    }
    pending = aimTarget = null;
    if (flushTimer !== null) clearTimeout(flushTimer);
    flushTimer = null;
    lastSent = -Infinity;
  }
  function cancelGesture() {
    const previousSend = lastSent;
    resetInput();
    lastSent = previousSend; // Dropping a gesture must not bypass the send limit.
  }
  function resetReplay() {
    replayRequested = false;
    if (replayTimer !== null) clearTimeout(replayTimer);
    replayTimer = null;
  }
  function steerable() {
    return connected && started && !document.hidden && current.running && !current.guestCrashed;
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
    send({action: 'road_control', x});
  }
  function aim(e) {
    const box = canvas.getBoundingClientRect();
    if (!steerable() || box.width <= 0 || !Number.isFinite(e.clientX)) return;
    // At y=.82 the native projection has zero bend and unit scale:
    // screen fraction = world X, regardless of phone aspect ratio.
    const x = clamp((e.clientX - box.left) / box.width, .16, .84);
    queueAim(x);
  }
  function queueAim(x) {
    pending = x;
    aimTarget = x;
    if (flushTimer === null) flush();
  }
  canvas.addEventListener('pointerdown', (e) => {
    if (!steerable() || pointer !== null || e.button !== 0) return;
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
      if (e.pointerId === pointer) cancelGesture();
    });
  }
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) cancelGesture();
  });
  window.addEventListener('blur', cancelGesture);
  window.addEventListener('pagehide', cancelGesture);

  let actionKey = null;
  function updateHud() {
    const canRequest = connected && started && !current.running;
    const action = canRequest ? (replayRequested ? 'بانتظار المضيف…' :
      (current.over ? 'إعادة السباق' : 'ابدأ السباق')) : '';
    const key = action + '|' + current.result;
    if (actionKey !== key) {
      actionKey = key;
      controls.replaceChildren();
      if (action) {
        const card = document.createElement('div');
        Object.assign(card.style,{
          pointerEvents:'auto',background:'#f5f8f6f0',color:'#243d4a',
          borderRadius:'18px',padding:'12px 20px',maxWidth:'340px',
          boxShadow:'0 4px 20px #0c253126',textAlign:'center'
        });
        const title=document.createElement('strong'), detail=document.createElement('p');
        title.textContent=current.over ? 'انتهى السباق' : 'جاهز للطريق؟';
        title.style.fontSize='21px';
        detail.textContent=current.over ? current.result :
          'سباق مباشر: تجنّب السيارات وابقَ آخر سيارة';
        Object.assign(detail.style,{color:'#4f6671',fontSize:'12px'});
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
        card.append(title,detail,button);
        controls.append(card);
      }
    }
    [current.score,current.day,current.best].forEach((n,i)=>{
      if (values[i].textContent!==String(n)) values[i].textContent=n;
    });
    if (bar.value!==current.passed) bar.value=clamp(current.passed,0,40);
    if (weatherLabel.textContent!==weatherNames[current.weather]) {
      weatherLabel.textContent=weatherNames[current.weather];
    }
    for (const button of buttons) button.disabled=!steerable();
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
      best: Math.max(current.best,Math.trunc(data.score ?? base.score)),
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
  function strip(left, right, near, far, travel, color, height=0) {
    const point=(x,y)=> {
      const p=project(x,y,travel);
      p[1]-=height*depth(y);
      return p;
    };
    const n = Math.max(1, Math.ceil((far - near) * 24)), points = [];
    for (let i = 0; i <= n; i++) points.push(point(left,lerp(near,far,i/n)));
    for (let i = n; i >= 0; i--) points.push(point(right,lerp(near,far,i/n)));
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
  // Canvas counterpart of RoadScenePainter: same ground projection, six
  // light/weather palettes, layered roadside, and a pitched solid car mesh.
  function mix(a,b,t) {
    return 'rgb(' + [1,3,5].map(i => Math.round(lerp(
      parseInt(a.slice(i,i+2),16),parseInt(b.slice(i,i+2),16),t))).join(',') + ')';
  }
  function stroke(x,y,tx,ty,color,width) {
    ctx.beginPath(); ctx.moveTo(x,y); ctx.lineTo(tx,ty);
    ctx.strokeStyle=color; ctx.lineWidth=width; ctx.stroke();
  }
  function landscape(travel) {
    const weather = current.weather, dark = weather === 2, wet = weather === 5;
    const [a,b] = skies[weather];
    ctx.fillStyle = gradient(0,h*.3,a,b);
    ctx.fillRect(0,0,w,h);
    if (weather < 3) {
      const x=w*.77, y=h*.065, r=Math.min(w*.044,h*.043);
      const halo=ctx.createRadialGradient(x,y,0,x,y,r*2.5);
      halo.addColorStop(0,'#ffe3af40'); halo.addColorStop(1,'#ffe3af00');
      circle(x,y,r*2.5,halo);
      circle(x,y,r,dark ? '#dce6ee' : '#ffe7af');
    }
    ctx.beginPath();
    ctx.moveTo(0,h*.15);
    ctx.bezierCurveTo(w*.1,h*.02,w*.2,h*.06,w*.34,h*.13);
    ctx.bezierCurveTo(w*.53,h*.02,w*.64,h*.10,w*.76,h*.115);
    ctx.quadraticCurveTo(w*.9,h*.035,w,h*.13);
    ctx.lineTo(w,h*.25); ctx.lineTo(0,h*.25); ctx.closePath();
    ctx.fillStyle=dark ? '#344d58' : '#6f938d99'; ctx.fill();
    const ground=weather===4 ? '#d8e4e7' : dark ? '#263d39' : '#508d61';
    ctx.fillStyle=gradient(0,h,mix(ground,b,.35),ground);
    ctx.fillRect(0,h*horizon,w,h);
    for (const side of [-1,1]) {
      const edge=side<0 ? 0 : w, verge=[[edge,h*horizon]];
      for (let i=0;i<=16;i++) {
        const y=i/16, p=project(side<0 ? -.02 : 1.02,y,travel);
        p[0]+=side*Math.sin(i*2.3)*8*depth(y); verge.push(p);
      }
      verge.push([edge,h]);
      polygon(verge,weather===4 ? '#52785d1f' : dark ? '#1b322e59' : '#52785d59');
    }

    strip(.072,.928,0,1.4,travel,weather===4 ? '#f0f3ef' : '#8e8878');
    strip(.1,.9,0,1.4,travel,gradient(0,h,dark ? '#495568' : '#596270',dark ? '#171f2a' : '#272f39'));
    for (const lane of [.28,.40,.52,.64,.76]) {
      for (const offset of [-.026,.026]) {
        strip(lane+offset-.011,lane+offset+.011,0,1.4,travel,'#11182016');
      }
    }
    // Batch grain into two paths; avoid hundreds of separate canvas fills.
    for (let parity=0;parity<2;parity++) {
      ctx.beginPath();
      for (let i=parity;i<420;i+=2) {
        const y=(i*.2173+travel*.0025)%1.4, x=.1+(i*.7317)% .8;
        const [px,py]=project(x,y,travel), r=(.5+(i%3)*.19)*depth(y);
        if (py>h || px<0 || px>w) continue;
        ctx.moveTo(px+r,py); ctx.arc(px,py,r,0,Math.PI*2);
      }
      ctx.fillStyle=parity ? '#00000020' : '#ffffff18'; ctx.fill();
    }
    if (wet) {
      for (let i=0;i<7;i++) strip(.2+i*.1,.215+i*.1,.1,1.3,travel,'#cadbe50f');
    }
    for (const edge of [.106,.894]) strip(edge-.003,edge+.003,0,1.4,travel,'#fff7dc');
    for (const lane of [.34,.46,.58,.70]) {
      for (let i=0;i<8;i++) {
        const y=(i*.17+travel*.003)%1.36-.1;
        if (y+.072>=0) strip(lane-.0024,lane+.0024,Math.max(0,y),y+.072,travel,'#e7ecf2db');
      }
    }
    const rail=Math.min(w,h)*.034;
    for (const edge of [.062,.938]) {
      for (let i=0;i<10;i++) {
        const y=(i*.14+travel*.003)%1.4, [x,py]=project(edge,y,travel), scale=depth(y);
        stroke(x,py,x,py-rail*scale,'#5c6771',3*scale);
      }
      strip(edge-.012,edge+.012,0,1.4,travel,'#232c3357');
      strip(edge-.006,edge+.006,0,1.4,travel,'#81909a',rail);
      strip(edge-.003,edge+.003,0,1.4,travel,'#d7e0e3',rail+1.2);
    }
    if (weather===3) {
      ctx.fillStyle=gradient(h*.12,h*.52,'#e0e8e89e','#e0e8e800');
      ctx.fillRect(0,h*.12,w,h*.40);
    }
    const trees=Array.from({length:22},(_,i)=>({i,y:(i*.064+travel*.0025)%1.4})).sort((a,b)=>a.y-b.y);
    for (const {i,y} of trees) {
      const [px,py]=project(.5+(i%2 ? 1 : -1)*(.52+(i%5)*.035),y,travel);
      const scale=depth(y), height=Math.min(w,h)*(.12+(i%3)*.031)*scale, spread=height*.24;
      if (px < -spread || px>w+spread) continue;
      const foliage=mix(dark ? '#172e30' : '#244a39','#89a69f',(1-clamp(scale,0,1))*.68);
      ctx.beginPath(); ctx.ellipse(px,py,height*.425,height*.08,0,0,Math.PI*2);
      ctx.fillStyle='#30413455'; ctx.fill();
      stroke(px,py,px,py-height*.52,'#554536',Math.max(.6,height*.045));
      for (let tier=0;tier<3;tier++) {
        const top=py-height*(1-tier*.18), wide=spread*(.65+tier*.22);
        ctx.beginPath(); ctx.moveTo(px,top);
        ctx.lineTo(px-wide,top+height*.51);
        ctx.quadraticCurveTo(px,top+height*.57,px+wide,top+height*.51);
        ctx.closePath(); ctx.fillStyle=foliage; ctx.fill();
      }
    }
  }

  function headlights(x,travel) {
    const [px,py]=project(x,playerY,travel), [tx,ty]=project(x,.35,travel);
    const width=Math.min(w*.088,h*.15);
    ctx.beginPath(); ctx.moveTo(px-width*.38,py-width*.6);
    ctx.lineTo(tx-width*1.8,ty);
    ctx.quadraticCurveTo(tx,ty-width*.3,tx+width*1.8,ty);
    ctx.lineTo(px+width*.38,py-width*.6); ctx.closePath();
    ctx.fillStyle=gradient(ty,py-width*.6,'#fff0cb04','#fff0cb33'); ctx.fill();
  }

  function car(x,y,travel,body,remote=false,lean=0) {
    const [px,py]=project(x,y,travel);
    const width=Math.min(w*.088,h*.15)*depth(y);
    const yaw=clamp((.5-x)*.46+lean*2.8,-.36,.36), roll=lean*1.35;
    const cosYaw=Math.cos(yaw),sinYaw=Math.sin(yaw),cosRoll=Math.cos(roll),sinRoll=Math.sin(roll);
    function camera([across,z,height],ground=false) {
      const bankX=ground ? across : across*cosRoll-height*sinRoll;
      const bankY=ground ? height : height*cosRoll+across*sinRoll;
      const side=bankX*cosYaw+z*sinYaw, depthZ=z*cosYaw-bankX*sinYaw;
      const scale=width*4.65/(4.65+depthZ*.8290375726-bankY*.5591929035);
      return [px+side*scale,py+(-depthZ*.5591929035-bankY*.8290375726)*scale];
    }
    const shade=t=>mix(body,'#000000',t), light=t=>mix(body,'#ffffff',t);
    const seam='#0c1a2866';
    function face(vertices,color,lighting,edge) {
      const points=vertices.map(v=>camera(v));
      if (lighting) {
        const xs=points.map(p=>p[0]), ys=points.map(p=>p[1]);
        const left=Math.min(...xs), right=Math.max(...xs), top=Math.min(...ys), bottom=Math.max(...ys);
        if (left<right && top<bottom) {
          color=ctx.createLinearGradient(left,top,right,bottom);
          lighting.forEach((tone,i)=>color.addColorStop(i/(lighting.length-1),tone));
        }
      }
      polygon(points,color);
      if (edge) {
        ctx.strokeStyle=edge; ctx.lineWidth=Math.max(.28,width*.018);
        ctx.lineJoin='round'; ctx.stroke();
      }
    }
    polygon(Array.from({length:16},(_,i)=>camera([
      .62*Math.cos(i*Math.PI/8)+.075,1.38*Math.sin(i*Math.PI/8)-.07,0],true)),'#09121b73');
    const far=yaw>0 ? -1 : 1;
    for (const side of [far,-far]) for (const z of [.74,-.79]) {
      const tire=(edge,r)=>Array.from({length:14},(_,i)=>[
        side*edge,z+r*Math.cos(i*Math.PI/7),.19+r*Math.sin(i*Math.PI/7)]);
      face(tire(.435,.189),'#0b151d');
      face(tire(.553,.189),'#172531',['#364552','#080d14']);
      face(tire(.557,.104),'#667782',['#a8bbc7','#2c3946']);
      face(tire(.559,.041),'#b8ccd7');
    }
    const ring=(side,corner,height)=>[
      [-corner,1.13,height],[corner,1.13,height],[side,.81,height],[side,-.96,height],
      [corner,-1.17,height],[-corner,-1.17,height],[-side,-.96,height],[-side,.81,height]
    ];
    const lower=ring(.52,.41,.11), deck=ring(.49,.36,.43);
    for (const edge of [0,1,2,3,5,6,7]) {
      const next=(edge+1)%8;
      face([lower[edge],lower[next],deck[next],deck[edge]],shade(edge<=2 ? .39 : .26),null,seam);
    }
    face(deck,body,[light(.23),body,shade(.09)],seam);
    face([lower[4],lower[5],deck[5],deck[4]],shade(.28),[body,shade(.53)],seam);
    const cabin=[[-.39,.87,.437],[.39,.87,.437],[.39,-.47,.437],[-.39,-.47,.437]];
    const roof=[[-.285,.48,.82],[.285,.48,.82],[.31,.035,.82],[-.31,.035,.82]];
    for (const edge of [1,3,0,2]) {
      const next=(edge+1)%4;
      face([cabin[edge],cabin[next],roof[next],roof[edge]],'#213c52',
        edge===0 ? ['#b7dceb','#18354c'] : ['#5c8496','#152a3e'],light(.16));
    }
    face(roof,body,[light(.42),shade(.04)],seam);
    face([[-.22,.39,.823],[.15,.39,.823],[.11,.33,.823],[-.19,.33,.823]],'#ecfaff68');
    face([[-.333,-1.174,.37],[.333,-1.174,.37],[.384,-1.174,.20],[-.384,-1.174,.20]],'#182933');
    for (const s of [-1,1]) {
      face([[s*.105,-1.177,.356],[s*.328,-1.177,.356],[s*.351,-1.177,.262],[s*.12,-1.177,.262]],
        '#ff5354',['#ffa18d','#c62643']);
      face([[s*.12,1.134,.37],[s*.32,1.134,.37],[s*.35,1.134,.29],[s*.12,1.134,.29]],
        current.weather===2 ? '#ffedb1' : '#f9e6c6');
    }
    face([[-.25,-1.178,.18],[.25,-1.178,.18],[.22,-1.178,.135],[-.22,-1.178,.135]],'#8194a0');
    if (remote) circle(...camera([0,.22,.824]),width*.064,'#ffeccf');
  }
  function atmosphere(travel) {
    const wet=current.weather===5;
    if (!wet && current.weather!==4) return;
    for (let i=0;i<65;i++) {
      const x=(i*67.39+travel*(wet ? .6 : .17))%w;
      const y=(i*43.71+travel*(wet ? 2.2 : .55))%h;
      if (wet) stroke(x,y,x-2,y+8+i%6,'#d7e6ec52',.7);
      else circle(x,y,.7+i%3*.35,'#ffffffb3');
    }
  }
  function draw(now) {
    if (!ctx) return;
    if (!connected || !started || document.hidden) { requestAnimationFrame(draw); return; }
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
      if (c.y >= -.02 && c.y <= 1.25) car(c.x,c.y,travel,paint[c.lane]);
    }
    const ownX = lerp(previous.guest,current.guest,t);
    if (aimTarget !== null && steerable() && Math.abs(aimTarget-ownX) > .025) {
      const [x,y] = project(aimTarget,playerY,travel);
      const dotY = y + Math.min(w*.088,h*.15)*.44;
      ctx.beginPath();
      ctx.ellipse(x,dotY,11.5,4.5,0,0,Math.PI*2);
      ctx.fillStyle = '#111c29e6'; ctx.fill();
      ctx.strokeStyle = '#f4fafc'; ctx.lineWidth = 1.5; ctx.stroke();
      circle(x,dotY,2,guestPaint);
    }
    if ([2,3,5].includes(current.weather)) headlights(ownX,travel);
    car(lerp(previous.host,current.host,t),playerY,travel,hostPaint,true);
    const lean=clamp((ownX-previous.guest)*1.5*(1-t),-.065,.065);
    car(ownX,playerY,travel,guestPaint,false,lean);
    atmosphere(travel);
    requestAnimationFrame(draw);
  }
  updateHud();
  requestAnimationFrame(draw);
  return {state, connection};
};
''';
