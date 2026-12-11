import 'plane_aircraft_art.dart';

/// Guest-only renderer for the native Fuel Plane LAN simulation.
const String fuelPlaneBrowserScript =
    'const planeVector = $planeAircraftArtJson;\n' + _flightRenderer;

const String _flightRenderer = r'''
'use strict';
window.mountArcade = function({canvas, hud, controls, status, send, tone}) {
  const width = 400, height = 660;
  const ctx = canvas.getContext('2d');
  canvas.width = width;
  canvas.height = height;
  Object.assign(canvas.style, {
    display: 'block', width: '100%', maxWidth: 'min(400px, max(176px, calc(60.6vh - 105px)))',
    height: 'auto', marginInline: 'auto', touchAction: 'none',
    userSelect: 'none', webkitTouchCallout: 'none', borderRadius: '16px',
  });
  if (typeof CSS !== 'undefined' && CSS.supports('height', '1svh')) {
    canvas.style.maxWidth = 'min(400px, max(176px, calc(60.6svh - 105px)))';
  }
  canvas.setAttribute('aria-label', 'ميدان طائرة الوقود');
  hud.dir = controls.dir = status.dir = 'rtl';
  status.setAttribute('role', 'status');
  status.setAttribute('aria-atomic', 'true');

  const fuelCard = document.createElement('div');
  const fuelValue = document.createElement('strong');
  fuelCard.style.cssText = 'display:grid;gap:3px;background:#0d3554;border:1px solid #337aa0;border-radius:12px;padding:5px 10px;color:#81efff';
  fuelValue.setAttribute('dir','ltr');
  const metrics = document.createElement('div');
  metrics.style.cssText = 'display:flex;justify-content:space-between;gap:6px;flex-wrap:wrap;font-weight:700;line-height:1.35;color:#ecfeff;background:#0e395b;border:1px solid #337aa0;border-radius:12px;padding:6px 9px;margin-top:4px';
  const stageValue = document.createElement('span');
  const otherValue = document.createElement('span');
  const scoreValue = document.createElement('span');
  otherValue.style.color='#81efff';
  scoreValue.style.color='#fff1c7';
  for(const metric of [stageValue,otherValue,scoreValue]) metric.style.unicodeBidi='plaintext';
  metrics.replaceChildren(stageValue,otherValue,scoreValue);
  const fuelGauge = document.createElement('progress');
  fuelGauge.max = 100;
  fuelGauge.setAttribute('aria-label', 'وقود طائرتك');
  fuelGauge.style.cssText = 'width:100%;height:9px;accent-color:#22d3ee;display:block';
  fuelCard.replaceChildren(fuelValue, fuelGauge);
  hud.replaceChildren(fuelCard, metrics);

  const main = canvas.closest?.('main');
  let flowActive = false;
  function sizeFlightField() {
    if (!flowActive) return;
    const viewportHeight = window.visualViewport?.height || window.innerHeight;
    if (!valid(viewportHeight)) return;
    const landscape = window.matchMedia?.('(orientation:landscape) and (max-height:540px)').matches;
    const top = canvas.getBoundingClientRect().top + (window.scrollY || 0);
    // Reserve the 44px steering control and bottom clearance in portrait.
    const fit = Math.max(156, Math.min(width, Math.floor((viewportHeight-top-(landscape?16:60))*width/height)));
    canvas.style.maxWidth = fit + 'px';
  }
  window.addEventListener('resize', sizeFlightField);
  window.visualViewport?.addEventListener('resize', sizeFlightField);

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
  const previewGrace = 180; // bridge short LAN echo only; never alters game state
  let predicted = null, paintQueued = false;
  function paintInput() {
    if (paintQueued) return;
    if (typeof window.requestAnimationFrame !== 'function') { draw(); return; }
    paintQueued = true;
    window.requestAnimationFrame(() => { paintQueued = false; draw(); });
  }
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
    const id = pointer;
    pointer = null;
    try { if (id !== null && canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id); } catch (_) {}
  }

  function clearInput(resetClock) {
    release();
    if (sendTimer !== null) clearTimeout(sendTimer);
    sendTimer = null;
    pending = null;
    if (predicted !== null) { predicted = null; paintInput(); }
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
    if (predicted?.x === x) predicted.until = now + previewGrace;
    send({action: 'plane_control', x});
  }

  function aim(x) {
    if (!canSteer() || !valid(x)) return;
    pending = clip(x, .08, .92);
    steering.value = String(pending);
    predicted = { x: pending, until: performance.now() + previewGrace };
    if (sendTimer === null) flush();
    paintInput();
  }

  function aimFromTouch(event) {
    const bounds = canvas.getBoundingClientRect();
    if (bounds.width > 0) aim((event.clientX - bounds.left) / bounds.width);
  }
  canvas.addEventListener('pointerdown', event => {
    if (!canSteer() || pointer !== null || event.button !== 0) return;
    pointer = event.pointerId;
    try { canvas.setPointerCapture(pointer); } catch (_) {}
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
    if (event.pointerId === pointer) clearInput(false);
  });
  window.addEventListener('blur', () => clearInput(false));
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
    fuelValue.textContent = s ? '⛽ ' + fuel + '%' : '⛽ —';
    fuelValue.style.color = low ? '#fb7185' : '#fff1c7';
    stageValue.textContent = s ? 'المرحلة ' + s.level : 'المرحلة —';
    otherValue.textContent = s ? 'المضيف: ' + s.hostScore : 'الآخر: —';
    scoreValue.textContent = s ? 'نقاطك: ' + s.guestScore : 'نقاطك: —';
    fuelGauge.value = s ? s.guestFuel : 0;
    fuelGauge.style.accentColor = low ? '#fb7185' : '#22d3ee';
    startButton.hidden = !!s && s.running;
    startButton.disabled = !online || !ready || requested || document.hidden;
    startButton.textContent = requested ? 'بانتظار الجولة…' :
      s && s.gameOver ? 'إعادة الجولة' : 'ابدأ الجولة';
    steering.hidden = !s || !s.running;
    steering.disabled = !canSteer();
    if (!!s?.running !== flowActive) {
      flowActive = !!s?.running;
      main?.toggleAttribute('data-plane-live',flowActive);
      if (flowActive) window.requestAnimationFrame?.(sizeFlightField);
      else canvas.style.maxWidth = 'min(400px, 52vh)';
    }
    let message;
    if (!online) message = 'بانتظار الاتصال بالمضيف';
    else if (!ready) message = 'متصل • بانتظار فتح اللعبة على جهاز المضيف';
    else if (requested) message = 'أُرسل طلب بدء الجولة';
    else if (s && s.gameOver) message = result(s);
    else if (s && s.running) message = !s.guestAlive ? 'تحطمت طائرتك • شاهد بقية المهمة' :
      low ? 'وقود حرج • التقط عبوة الوقود الخضراء' : s.objects.some(o=>o.type===1 && o.dodgeOnly===true) ? 'تفادَ العائق البرتقالي • لا تكسره النيران' : 'اسحب يمينًا ويسارًا • إطلاق النار تلقائي';
    else message = 'جاهز للطيران مع المضيف';
    if (status.textContent !== message) status.textContent = message;
  }

  // Match PlaneStageScenery and PlaneScenePainter. This view paints host
  // snapshots; it does not advance the simulation or change collision bounds.
  const scenery = [
    ['#164a65', '#176681', '#103b57'], ['#6d482e', '#412e2b'],
    ['#088c9c', '#124764'], ['#477d9a', '#254b67'], ['#183048', '#091728'],
  ];
  const aircraftColors = planeVector.palettes;
  function trace(path) {
    ctx.beginPath();
    for (const [op,...xy] of planeVector.paths[path]) {
      switch (op) {
        case 'M': ctx.moveTo(...xy); break;
        case 'L': ctx.lineTo(...xy); break;
        case 'Q': ctx.quadraticCurveTo(...xy); break;
        case 'C': ctx.bezierCurveTo(...xy); break;
        case 'Z': ctx.closePath(); break;
      }
    }
  }
  function gradient(x1, y1, x2, y2, colors, stops) {
    const g = ctx.createLinearGradient(x1, y1, x2, y2);
    colors.forEach((c,i)=>g.addColorStop(stops ? stops[i] : i/(colors.length-1),c));
    return g;
  }
  function rect(x,y,w,h,color) { ctx.fillStyle=color; ctx.fillRect(x,y,w,h); }
  function fill(color) { ctx.fillStyle=color; ctx.fill(); }
  function polygon(points, color) {
    ctx.beginPath();
    points.forEach(([x,y],i)=>i ? ctx.lineTo(x,y) : ctx.moveTo(x,y));
    ctx.closePath(); fill(color);
  }
  function ellipse(x,y,rx,ry,color) {
    ctx.beginPath(); ctx.ellipse(x,y,rx,ry,0,0,Math.PI*2); fill(color);
  }
  function roundRect(x,y,w,h,r,color) {
    ctx.beginPath(); ctx.moveTo(x+r,y); ctx.lineTo(x+w-r,y);
    ctx.quadraticCurveTo(x+w,y,x+w,y+r);ctx.lineTo(x+w,y+h-r);
    ctx.quadraticCurveTo(x+w,y+h,x+w-r,y+h);ctx.lineTo(x+r,y+h);
    ctx.quadraticCurveTo(x,y+h,x,y+h-r);ctx.lineTo(x,y+r);
    ctx.quadraticCurveTo(x,y,x+r,y);ctx.closePath();fill(color);
  }
  function stroke(x,y,ex,ey,color,lineWidth) {
    ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(ex,ey);
    ctx.strokeStyle=color;ctx.lineWidth=lineWidth;ctx.stroke();
  }
  function backdrop(stage, distance) {
    const p = scenery[stage];
    rect(0,0,width,height,gradient(0,0,width,height,p));
    const travel = distance * .006;
    if (stage === 0) {
      for (const right of [false,true]) {
        const edge = right ? width : 0;
        for (const [offset,color] of [[.074,'#287b87'],[.044,'#38888a'],[.016,'#78b7a0'],
          [.007,'#a0ad78'],[0,'#406b4a'],[-.035,'#345c43'],[-.082,'#2b503f']]) {
          const shore = y => {
            const phase = (y-travel)*2.5+(right?1.8:.6);
            const v=.14 + Math.sin(phase)*.062 + Math.sin(phase*2+.4)*.025 + Math.sin(phase*4)*.012 + offset + (right?.015:0);
            return width*(right?1-v:v);
          };
          ctx.beginPath();ctx.moveTo(edge,0);ctx.lineTo(shore(0),0);
          for(let i=1;i<=20;i++){
            const mid=(i-.5)/20,y=i/20;
            ctx.quadraticCurveTo(shore(mid),mid*height,shore(y),y*height);
          }
          ctx.lineTo(edge,height);ctx.closePath();fill(color);
        }
      }
      for(let i=0;i<5;i++){
        const x=width*[.3,.72,.35,.75,.27][i],y=height*(((i*.326+travel*.77)%1.63)-.27);
        const r=width*[.102,.061,.036,.115,.05][i];
        ctx.save();ctx.translate(x,y);ctx.rotate(i*.7-.8);
        for (const [k,c] of [[1.65,'#3ec3b655'],[1.29,'#62ab9c'],[1.11,'#b8b680'],[1,'#4b7852'],[.65,'#345e46']]) {
          ctx.save();ctx.scale(r*k,r*k);ctx.beginPath();ctx.moveTo(-.88,-.27);
          ctx.bezierCurveTo(-.8,-.69,-.28,-.55,.02,-.78);
          ctx.bezierCurveTo(.47,-.95,.4,-.23,.7,-.25);
          ctx.bezierCurveTo(1.07,-.2,.86,.21,.48,.36);
          ctx.bezierCurveTo(.23,.72,-.15,.8,-.37,.58);
          ctx.bezierCurveTo(-.48,.34,-1.12,.27,-.88,-.27);
          ctx.closePath();fill(c);ctx.restore();
        }
        ctx.restore();
      }
      for(let i=0;i<42;i++){
        const x=width*(.24+((i*37)%59)/100), y=height*(((i*.061+travel*.49)%1.12)-.06);
        const len=width*(.025+(i%7)*.011);
        ctx.beginPath();ctx.moveTo(x,y);ctx.quadraticCurveTo(x+len*.52,y-3,x+len,y-1);
        ctx.strokeStyle='#7ac6d338';ctx.lineWidth=1;ctx.stroke();
      }
      for (let i=0;i<6;i++) {
        const x=width*(.12+((i*29)%85)/100), y=height*(((i*.268+travel*1.32)%1.6)-.3);
        const rx=width*(.46+(i%3)*.14)/2, ry=width*(.19+(i%2)*.13)/2;
        for (let j=0;j<3;j++) {
          ctx.save();ctx.translate(x+width*.12*j,y-width*.024*j);ctx.scale(rx,ry);
          const cloud=ctx.createRadialGradient(0,0,0,0,0,1);
          cloud.addColorStop(0,'#dcf5f765');cloud.addColorStop(.68,'#dcf5f70e');cloud.addColorStop(1,'#dcf5f700');
          ellipse(0,0,1,1,cloud);ctx.restore();
        }
      }
      rect(0,0,width,height,gradient(0,0,0,height,['#b7d9e558','#b7d9e500','#082b461a'],[0,.3,1]));
    } else if (stage === 1) {
      for (const right of [false,true]) {
        const x = right ? width : 0, sign = right ? -1 : 1;
        for (const [inset,color] of [[.23,'#372927'],[.20,'#95603c'],[.15,'#b87e4c'],[.10,'#754934']]) {
          const points=[[x,0]], shift=travel%.12;
          for(let i=-1;i<12;i++){
            const y=i*.12+shift;
            const v=inset + .034*Math.sin((y-travel)*13+(right?2:0)) + (i%2===0?.03:-.018);
            points.push([x+sign*width*v,y*height]);
          }
          points.push([x,height*1.4]);polygon(points,color);
        }
      }
    } else if (stage === 2) {
      for (let i=0;i<10;i++) {
        const y=height*(((i*.173+travel)%1.7)-.32), rx=width*.145, ry=width*(.24+(i%3)*.079)/2;
        ctx.save();ctx.translate(width*(i%2===0?.13:.86),y);ctx.rotate(i%2===0?.42:-.38);
        ellipse(0,0,rx,ry,'#32bdb0');ellipse(0,0,rx-width*.021,ry-width*.021,'#e5c793');
        ellipse(0,0,rx-width*.045,ry-width*.045,'#436d45');
        ellipse(width*.024,-width*.036,width*.041,width*.041,'#315643');ctx.restore();
      }
    } else if (stage === 3) {
      for (let i=0;i<13;i++) {
        const x=width*(i%4<2?.12+(i%3)*.074:.83), y=height*(((i*.131+travel*.83)%1.7)-.34),r=width*(.046+(i%4)*.025);
        const ice=[[-1,-.28],[-.25,-.84],[.57,-.61],[1,.15],[.32,.75],[-.54,.6]];
        polygon(ice.map(([a,b])=>[x+a*r,y+(b+.18)*r]),'#609eb7');
        polygon(ice.map(([a,b])=>[x+a*r,y+b*r]),'#c9e9ed');
        stroke(x-r*.53,y+r*.17,x+r*.44,y-r*.31,'#94bdca',r*.06);
      }
    } else {
      for (const right of [false,true]) for(let i=0;i<7;i++) {
        const y=height*(((i*.242+travel)%1.7)-.32), len=width*(.13+(i%3)*.055);
        const x=right?width-len:0, h=width*.066;
        rect(x,y+width*.015,len,h,'#071625');rect(x,y,len,h,'#516375');
        for(let j=1;j<=3;j++){
          const at=x+len*j/4;
          ellipse(at,y+h/2,width*.017,width*.017,'#f6bd7444');
          ellipse(at,y+h/2,width*.005,width*.005,'#ffd18c');
          stroke(at,y+h/2+width*.046,at,y+h/2+width*.086,'#d6ab7077',width*.004);
        }
      }
    }
  }
  const depth = y => .66 + .34 * clip(y,-.08,1.12)/.82;
  const worldPoint = o => [clip(o.x,-1,2)*width,clip(o.y,-.35,1.35)*height];
  const aircraftSpan = y => Math.min(width*.147,height*.205)*depth(y);
  function aircraft(x, y, span, role, rotation = 0) {
    const [glow,base,trim] = aircraftColors[role];
    const hostile = role === 'enemy';
    ctx.save();ctx.translate(x,y);ctx.rotate(rotation);ctx.scale(span/100,span*1.13/100);
    const wings = hostile ? 'enemyWings' : 'wings';
    ctx.save();ctx.translate(4,9);
    ctx.shadowColor='#06212d75';ctx.shadowBlur=3;
    for (const path of [wings,'body','tail']) {trace(path);fill('#06212d75');}
    ctx.restore();
    trace(wings);fill(gradient(0,-22,0,25,[trim,glow,base],[0,.47,1]));
    trace('tail');fill(glow);
    for (const side of [-1,1]) {
      const pod=side*18, exhaust=59+((snapshot?.distance||0)%4)*1.3;
      ctx.beginPath();ctx.moveTo(side*14,29);
      ctx.quadraticCurveTo(side*12,41,pod,exhaust);ctx.quadraticCurveTo(side*23,43,side*22,29);
      ctx.closePath();fill(gradient(0,29,0,exhaust,[trim,glow+'aa',glow+'00']));
      roundRect(pod-5.5,-7,11,40,5.5,base);roundRect(pod-4,-4,6,30,3,glow);
      ellipse(pod,30,4,2.5,trim);stroke(side*32,8,side*44,13,trim,3);
    }
    trace('body');fill(gradient(-12,0,12,0,[base,trim,glow,base],[0,.33,.65,1]));
    trace('cockpit');fill(gradient(-8,-33,8,-7,['#d7f6ff','#3c82a0','#0e324e']));
    stroke(-2,0,-1,27,trim,2);
    ctx.restore();
  }
  function object(o, stage) {
    const [x,y]=worldPoint(o);
    const span=aircraftSpan(o.y)*clip(o.size/.066,.65,1.3);
    if (o.type===2 || o.type===3) {
      aircraft(x,y,span*(o.type===2?.83:.87),'enemy',o.type===2?Math.PI:(o.heading===1?1:-1)*Math.PI/2);
      return;
    }
    ctx.save();ctx.translate(x,y);const scale=span / 30;
    if (o.type===0) {
      ctx.scale(scale*.70,scale*.70);
      ellipse(1,2,18,14.5,'#0a302666');
      ctx.beginPath();ctx.arc(0,0,18,0,2*Math.PI);ctx.strokeStyle='#9bfbb59e';ctx.lineWidth=1.15;ctx.stroke();
      roundRect(-10,-11,20,24,4,gradient(-10,-11,10,13,['#c6ffd0','#61ef94','#21a969']));
      roundRect(-7,-16,14,6,2,'#145943');roundRect(-4,-14,8,3,1,'#b8f9c8');
      ctx.beginPath();ctx.moveTo(0,-6);ctx.bezierCurveTo(-3,-1,-6,1,-5,5);
      ctx.bezierCurveTo(-4,9,4,9,5,5);ctx.bezierCurveTo(6,1,3,-1,0,-6);ctx.closePath();fill('#145943');
    } else if (stage===1 || o.dodgeOnly===true) {
      ctx.scale(scale*.92,scale*.92);ellipse(1,6,17,13,'#1e151988');
      polygon([[-15,2],[-11,-10],[-3,-16],[10,-13],[17,-6],[15,9],[8,15],[-8,14]],
        gradient(-14,-13,14,13,['#c7b5a4','#897f76','#493d3d']));
      polygon([[-11,-10],[-3,-16],[10,-13],[9,-3],[-7,1]],'#b5a597');
      polygon([[-7,1],[9,-3],[17,-6],[15,9],[8,15],[3,5]],'#93867c');
      stroke(-7,1,3,5,'#51403a',1.8);stroke(-11,-10,2,-13,'#edc894',1.4);
    } else {
      ctx.scale(scale*.78,scale*.78);ellipse(0,8,13,17,'#05243360');
      polygon([[0,-22],[10,-9],[10,13],[6,20],[-6,20],[-10,13],[-10,-9]],
        gradient(-10,-16,10,14,['#263e56','#a2bec9','#426077']));
      roundRect(-6,-13,12,25,3,'#d0d9cb');roundRect(-6,-1,12,7,1.5,'#ffad55');
      roundRect(-6,-9,12,7,2,'#264859');stroke(-4,-7,4,-7,'#9ee6f2',1.7);
      ellipse(0,12,4,4,'#647f90');stroke(0,12,0,20,'#e4eeee',2);
    }
    ctx.restore();
    if (o.type===1 && o.dodgeOnly===true) {
      const r=span*.59;
      for (const [color, width] of [['#392017',4],['#ffb654',2]]) {
        ctx.beginPath();ctx.moveTo(x,y-r);ctx.lineTo(x+r,y);ctx.lineTo(x,y+r);
        ctx.lineTo(x-r,y);ctx.closePath();ctx.strokeStyle=color;ctx.lineWidth=width;
        ctx.stroke();
      }
      // A light exclamation on a dark backing is legible independently of hue.
      ellipse(x,y,r*.32,r*.54,'#291a17');
      ctx.beginPath();ctx.moveTo(x,y-r*.29);ctx.lineTo(x,y+r*.08);
      ctx.strokeStyle='#fff4d1';ctx.lineWidth=Math.max(1.5,r*.12);
      ctx.lineCap='round';ctx.stroke();
      ellipse(x,y+r*.26,Math.max(.9,r*.067),Math.max(.9,r*.067),'#fff4d1');
    }
  }
  function draw() {
    const s=snapshot, stage=s ? (s.level-1)%scenery.length : 0;
    backdrop(stage,s?s.distance:0);
    if (!s) return;
    for (const o of s.objects) object(o,stage);
    for (const b of s.bullets) {
      const [x,y]=worldPoint(b), r=clip(aircraftSpan(b.y)*.055,1.3,3.4);
      const c=b.remote===true?'#ffc475':'#a4f5ff';
      const halo=ctx.createRadialGradient(x,y,0,x,y,r*3.5);
      halo.addColorStop(0,c+'87');halo.addColorStop(1,c+'00');
      ellipse(x,y,r*3.5,r*4.5,halo);roundRect(x-r*.725,y-r*2.45,r*1.45,r*4.9,r*.7,c);
      ellipse(x,y-r,r*.55,r*.55,'#ffffff');
    }
    const span=aircraftSpan(.82), y=height*.82;
    const guestX = (predicted && canSteer() && performance.now()<predicted.until)
      ? predicted.x : s.guestX;
    if (s.hostAlive) {
      const x=s.hostX*width;
      if (s.guestAlive && Math.abs(s.hostX-guestX)*width<span*.55) {
        ctx.strokeStyle=aircraftColors.host[0];ctx.lineWidth=1.6;
        for (const a of [.2,Math.PI+.2]) {ctx.beginPath();ctx.ellipse(x,y,span*.58,span*.65,0,a,a+.85);ctx.stroke();}
      }
      aircraft(x,y,span,'host');
    }
    if (s.guestAlive) aircraft(guestX*width,y,span,'guest');
    if (s.running && s.guestAlive && s.guestFuel<=8) {
      ctx.strokeStyle='#fb7185';ctx.lineWidth=5;ctx.strokeRect(2.5,2.5,width-5,height-5);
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
      level: Math.max(1, Math.trunc(number(data.level, 1))),
      objects: list(data.objects).filter(o => [0, 1, 2, 3].includes(o.type) && valid(o.size)),
      bullets: list(data.bullets),
    };
    if (!canSteer()) clearInput(false);
    if (predicted && (performance.now()>=predicted.until ||
        Math.abs(snapshot.guestX-predicted.x)<.005)) predicted = null;
    if (pointer === null && pending === null && predicted === null &&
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
