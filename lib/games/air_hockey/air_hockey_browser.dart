/// Canvas guest for the host-authoritative native LAN Air Hockey game.
const String airHockeyBrowserScript = r'''
'use strict';
window.mountArcade = function ({canvas, hud, controls, send, tone}) {
  const W = 640, H = 920;
  const HOST = '#42f3d4', GUEST = '#ff81ba', INK = '#0b1a2c';
  const releaseGrace = 200; // presentation only; Android owns collisions and scoring
  const clamp = (n, min, max) => Math.max(min, Math.min(max, n));
  const startPose = () => ({guest:[.5,.84],host:[.5,.16],puck:[.5,.5]});
  let target = startPose(), displayed = startPose();
  let connected = false, started = false, ready = false, playing = false;
  let own = 0, opponent = 0, pointer = null, pending = null, preview = null, previewUntil = 0;
  let frameQueued = false, lastSent = -Infinity, lastFrame = 0;
  let goalUntil = 0, goalOwn = false, velocity = [0,0], puckAt = 0;

  canvas.width = W;
  canvas.height = H;
  Object.assign(canvas.style, {
    display:'block', width:'100%', maxWidth:'min(460px, 48vh)', height:'auto',
    marginInline:'auto', touchAction:'none', userSelect:'none',
    webkitUserSelect:'none', webkitTouchCallout:'none', borderRadius:'6.5% / 4.52%'
  });
  if (typeof CSS !== 'undefined' && CSS.supports('height', '1svh')) {
    canvas.style.maxWidth = 'min(460px, 48svh)';
  }
  canvas.setAttribute('aria-label', 'ملعب الهوكي الهوائي. اسحب المضرب في النصف السفلي.');

  const scores = document.createElement('div');
  const ownCard = document.createElement('span'), awayCard = document.createElement('span');
  Object.assign(scores.style, {
    display:'grid', gridTemplateColumns:'1fr 1fr', gap:'8px', width:'100%',
    maxWidth:'460px', marginInline:'auto'
  });
  for (const [card, color] of [[ownCard, GUEST], [awayCard, HOST]]) {
    Object.assign(card.style, {
      border:'1px solid ' + color + '96', borderRadius:'12px', color,
      background:color + '16', display:'flex', alignItems:'center',
      gap:'5px', padding:'5px 7px', fontSize:'13px',
      fontWeight:'700', fontVariantNumeric:'tabular-nums'
    });
    const dot = document.createElement('span');
    dot.setAttribute('aria-hidden','true');
    Object.assign(dot.style, {width:'9px',height:'9px',borderRadius:'100%',background:color});
    const label = document.createElement('span');
    label.textContent = card === ownCard ? 'أنت' : 'المضيف';
    label.style.flex = '1';
    const score = document.createElement('strong');
    Object.assign(score.style,{fontSize:'22px',fontWeight:'900'});
    card.append(dot,label,score);
  }
  scores.append(ownCard, awayCard);
  hud.textContent = '';
  hud.append(scores);
  const hint = document.createElement('p');
  hint.setAttribute('role', 'status');
  Object.assign(hint.style, {
    margin:'4px 0', minHeight:'1.5em', color:'#dbe9f1', textAlign:'center'
  });
  controls.append(hint);

  function updateLabels() {
    for (const [card,value] of [[ownCard,own],[awayCard,opponent]]) {
      if (card.lastChild.textContent !== String(value)) card.lastChild.textContent = value;
    }
    const text = !connected || !started || !ready ? 'بانتظار بدء اللعب…' :
      !playing ? (own > opponent ? 'فزت!' : 'فاز الخصم!') +
        ' يمكن للمضيف بدء مباراة جديدة.' :
      goalUntil > performance.now() ? (goalOwn ? 'هدف لك!' : 'هدف للخصم!') :
      'اسحب مضربك في النصف السفلي. أول من يسجّل 5 أهداف يفوز.';
    if (hint.textContent !== text) hint.textContent = text;
  }

  function clearPointer() {
    const id = pointer;
    pointer = null;
    pending = preview = null;
    previewUntil = 0;
    try { if (id !== null && canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id); } catch (_) {}
  }

  const canMove = () => connected && started && ready && playing && !document.hidden;
  function position(e) {
    const box = canvas.getBoundingClientRect();
    if (!box.width || !box.height) return null;
    const x = (e.clientX - box.left) / box.width, y = (e.clientY - box.top) / box.height;
    return Number.isFinite(x) && Number.isFinite(y) ? [x,y] : null;
  }
  function moveTo(pos) {
    const p = [clamp(pos[0], .10, .90), clamp(pos[1], .51, .92)];
    pending = preview = p;
    schedule();
  }
  canvas.addEventListener('pointerdown', e => {
    if (!canMove() || pointer !== null || e.button !== 0) return;
    const pos = position(e);
    if (!pos || pos[1] < .5) return;
    e.preventDefault();
    pointer = e.pointerId;
    try { canvas.setPointerCapture(pointer); } catch (_) {}
    moveTo(pos);
  });
  canvas.addEventListener('pointermove', e => {
    if (!canMove() || pointer !== e.pointerId) return;
    const pos = position(e);
    if (!pos) return;
    e.preventDefault();
    moveTo(pos);
  });
  canvas.addEventListener('pointerup', e => {
    if (pointer !== e.pointerId) return;
    const pos = position(e);
    if (canMove() && pos) moveTo(pos); // Pointerup can be the only final sample.
    pointer = null;
    previewUntil = performance.now() + releaseGrace;
    try { if (canvas.hasPointerCapture(e.pointerId)) canvas.releasePointerCapture(e.pointerId); } catch (_) {}
    schedule();
  });
  for (const event of ['pointercancel', 'lostpointercapture']) {
    canvas.addEventListener(event, e => { if (pointer === e.pointerId) clearPointer(); });
  }
  window.addEventListener('blur', clearPointer);
  window.addEventListener('pagehide', clearPointer);
  document.addEventListener('visibilitychange', () => { if (document.hidden) clearPointer(); });

  const ctx = canvas.getContext('2d');
  // Paint the static field once. Only the discs and score flash change per frame.
  const surface = document.createElement('canvas');
  surface.width = W; surface.height = H;
  const ice = surface.getContext('2d');
  function rgb(color) { return color.slice(1).match(/../g).map(v => parseInt(v,16)); }
  function mix(a,b,t) {
    const end = rgb(b);
    return 'rgb(' + rgb(a).map((v,i) => Math.round(v + (end[i]-v)*t)).join(',') + ')';
  }
  function gradient(g, x, y, tx, ty, stops) {
    const gr = g.createLinearGradient(x,y,tx,ty);
    stops.forEach(([at,color]) => gr.addColorStop(at,color));
    return gr;
  }
  function circle(g, x, y, r) {
    g.beginPath();
    g.arc(x,y,r,0,Math.PI*2);
  }
  function line(g, x, y, endX, endY) {
    g.beginPath();
    g.moveTo(x,y);
    g.lineTo(endX,endY);
    g.stroke();
  }
  // Same rail, crease and net geometry as _HockeyPainter. Canvas units are
  // scaled so the native 1px markings remain understated on compact phones.
  const rink = gradient(ice,0,0,0,H,[
    [0,'#094443'],[.18,'#162d48'],[.5,'#18334e'],[.82,'#17263c'],[1,'#3c2040']
  ]);
  ice.fillStyle = rink;
  ice.fillRect(0,0,W,H);
  const rim = 9, inset = rim/2, radius = W*.065-inset;
  // Match the native scoring openings: don't paint the rail across a net.
  ice.save();
  ice.beginPath();
  ice.rect(0,0,W,H);
  ice.rect(W*.31,0,W*.38,rim);
  ice.rect(W*.31,H-rim,W*.38,rim);
  ice.clip('evenodd');
  ice.strokeStyle = gradient(ice,0,0,0,H,[[0,HOST],[.5,'#5b749b'],[1,GUEST]]);
  ice.lineWidth = rim;
  ice.beginPath();
  ice.moveTo(inset+radius,inset);
  ice.arcTo(W-inset,inset,W-inset,H-inset,radius);
  ice.arcTo(W-inset,H-inset,inset,H-inset,radius);
  ice.arcTo(inset,H-inset,inset,inset,radius);
  ice.arcTo(inset,inset,W-inset,inset,radius);
  ice.closePath();
  ice.stroke();
  ice.restore();

  for (const [color,edge,inward] of [[HOST,0,1],[GUEST,H,-1]]) {
    ice.lineWidth = 2;
    ice.strokeStyle = color + '30';
    line(ice,W*.042,edge+inward*H*.115,W*.958,edge+inward*H*.115);
    ice.beginPath();
    const start = inward > 0 ? 0 : Math.PI;
    ice.ellipse(W/2,edge+inward*H*.035,W*.285,Math.min(H*.25,W*.46)/2,
      0,start,start+Math.PI);
    ice.stroke();
  }
  ice.strokeStyle = '#7fadc4';
  ice.lineWidth = W*.006;
  line(ice,rim,H/2,W-rim,H/2);
  circle(ice,W/2,H/2,W*.15); ice.stroke();
  circle(ice,W/2,H/2,W*.011); ice.fillStyle = '#b6d5e1'; ice.fill();
  for (const [color,edge,inward] of [[HOST,0,1],[GUEST,H,-1]]) {
    const left = W*.31, right = W*.69;
    const post = edge+inward*H*.035, far = post+(post-edge)*.45;
    ice.fillStyle = color + '23';
    ice.fillRect(left,Math.min(edge,far),right-left,Math.abs(edge-far));
    ice.strokeStyle = color + '6c';
    ice.lineWidth = 2;
    for (let i=1;i<10;i++) {
      const x = left + (right-left)*i/10;
      line(ice,x,edge,x,far);
    }
    for (let i=1;i<4;i++) {
      const y = edge+(far-edge)*i/4;
      line(ice,left,y,right,y);
    }
    ice.strokeStyle = color;
    ice.lineWidth = W*.012;
    ice.lineCap = 'round';
    line(ice,left,edge,left,far);
    line(ice,right,edge,right,far);
    line(ice,left,far,right,far);
    for (const x of [left,right]) {
      circle(ice,x,post,ice.lineWidth*.95);
      ice.fillStyle = '#d7eaf6'; ice.fill();
    }
    ice.lineCap = 'butt';
  }

  function disc(pose, r, tint, paddle) {
    const x = pose[0]*W, y = pose[1]*H;
    circle(ctx,x,y+r*.19,r); ctx.fillStyle = '#04081099'; ctx.fill();
    circle(ctx,x,y,r);
    ctx.fillStyle = gradient(ctx,x-r,y-r,x+r,y+r,
      [[0,'#f5f7fc'],[.5,tint],[1,mix(tint,INK,.52)]]);
    ctx.fill();
    circle(ctx,x,y,r*.79); ctx.fillStyle = mix(tint,INK,.65); ctx.fill();
    circle(ctx,x,y-r*.12,r*(paddle ? .55 : .64));
    ctx.fillStyle = gradient(ctx,0,y-r,0,y+r,[[0,tint],[1,mix(tint,INK,.27)]]);
    ctx.fill();
    if (paddle) {
      circle(ctx,x,y-r*.14,r*.25); ctx.fillStyle = '#ffffffaf'; ctx.fill();
    }
  }

  function trail() {
    const vx = velocity[0]*W, vy = velocity[1]*H;
    const speed = Math.hypot(vx,vy), length = Math.min(speed*.085,W*.32);
    if (length <= 5) return;
    for (let i=5;i>=1;i--) {
      const t = i/6, d = length*t/speed;
      circle(ctx,displayed.puck[0]*W-vx*d,displayed.puck[1]*H-vy*d,W*.035*(1-t*.57));
      ctx.fillStyle = 'rgba(66,243,212,' + 70*(1-t)/255 + ')'; ctx.fill();
    }
  }

  function draw(stamp) {
    frameQueued = false;
    if (canMove() && pending && stamp - lastSent >= 34) {
      const [x,y] = pending;
      pending = null;
      lastSent = stamp;
      if (pointer === null && preview) previewUntil = stamp + releaseGrace;
      // The native host mirrors this guest y once on receipt.
      send({action:'hockey_control', x, y});
    }
    if (pointer === null && preview && stamp >= previewUntil) preview = null;
    const dt = lastFrame ? clamp(stamp-lastFrame, 1, 70) : 16;
    lastFrame = stamp;
    let settling = false;
    for (const key of ['puck','guest','host']) {
      const dest = key === 'guest' && preview ? preview : target[key];
      const ease = 1 - Math.exp(-dt / (key === 'puck' ? 19 : 13));
      for (let i=0; i<2; i++) {
        const delta = dest[i] - displayed[key][i];
        displayed[key][i] = Math.abs(delta) > .0006 ? displayed[key][i]+delta*ease : dest[i];
        if (displayed[key][i] !== dest[i]) settling = true;
      }
    }
    ctx.drawImage(surface,0,0);
    trail();
    disc(displayed.host,W*.065,HOST,true);
    disc(displayed.guest,W*.065,GUEST,true);
    disc(displayed.puck,W*.035,'#f7f9ed',false);
    if (goalUntil > stamp) {
      const time = clamp((goalUntil-stamp)/530,0,1);
      ctx.save();
      ctx.globalAlpha = Math.min(1,time*4);
      ctx.fillStyle = '#0b1a2cf0';
      ctx.strokeStyle = goalOwn ? GUEST : HOST;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(W/2-119,H/2-39);
      ctx.arcTo(W/2+142,H/2-39,W/2+142,H/2+39,24);
      ctx.arcTo(W/2+142,H/2+39,W/2-142,H/2+39,24);
      ctx.arcTo(W/2-142,H/2+39,W/2-142,H/2-39,24);
      ctx.arcTo(W/2-142,H/2-39,W/2+142,H/2-39,24);
      ctx.closePath(); ctx.fill(); ctx.stroke();
      ctx.fillStyle = ctx.strokeStyle;
      ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
      ctx.font = '900 42px system-ui, sans-serif';
      ctx.fillText(goalOwn ? 'هدف لك!' : 'هدف للخصم!',W/2,H/2);
      ctx.restore();
    } else if (goalUntil) {
      goalUntil = 0;
      updateLabels();
    }
    if (settling || pending || goalUntil || (pointer === null && preview)) schedule();
  }

  function schedule() {
    if (!frameQueued) {
      frameQueued = true;
      requestAnimationFrame(draw);
    }
  }

  function state(data) {
    if (!connected || !started || !data || data.action !== 'hockey_state') return;
    const {puckX,puckY,bottomX,bottomY,topX,topY,bottomScore,topScore,playing:next} = data;
    if (![puckX,puckY,bottomX,bottomY,topX,topY].every(Number.isFinite) ||
        ![bottomScore,topScore].every(n => Number.isInteger(n) && n >= 0 && n <= 5) ||
        typeof next !== 'boolean') return;
    const reset = ready && (topScore < own || bottomScore < opponent);
    const goal = ready && !reset && (topScore > own || bottomScore > opponent);
    if (goal) goalOwn = topScore > own;
    own = topScore; opponent = bottomScore; playing = next;
    const position = [clamp(puckX,0,1),clamp(1-puckY,0,1)];
    const now = performance.now(), elapsed = clamp(now-puckAt,16,120)/1000;
    // Rendering only: estimate from accepted snapshots, never modify input or
    // predict the puck. Omit trails on the first snapshot/reset/goal.
    velocity = ready && next && !goal && !reset
      ? position.map((n,i)=>clamp((n-target.puck[i])/elapsed,-20,20)) : [0,0];
    puckAt = now;
    target = {
      puck:position,
      guest:[clamp(topX,.10,.90),clamp(1-topY,.51,.92)],
      host:[clamp(bottomX,.10,.90),clamp(1-bottomY,.08,.49)]
    };
    if (pointer === null && pending === null && preview &&
        Math.hypot(target.guest[0]-preview[0],target.guest[1]-preview[1]) < .02) preview = null;
    if (!ready || reset) {
      displayed = {puck:target.puck.slice(),guest:target.guest.slice(),host:target.host.slice()};
      goalUntil = 0;
    }
    if (reset || !playing) clearPointer();
    if (goal) {
      // Snap the puck to the new serve point, not across the rink after a goal.
      displayed.puck = target.puck.slice();
      goalUntil = performance.now() + 530;
      tone(goalOwn ? 710 : 380, .16, .075, 'triangle');
    }
    ready = true;
    updateLabels();
    schedule();
  }

  function connection(isConnected, isStarted) {
    if (connected === isConnected && started === isStarted) return;
    connected = isConnected;
    started = isStarted;
    ready = playing = false;
    lastSent = -Infinity;
    own = opponent = goalUntil = 0;
    velocity = [0,0];
    puckAt = 0;
    clearPointer();
    target = startPose();
    displayed = startPose();
    updateLabels();
    schedule();
  }
  updateLabels();
  schedule();
  return {state, connection};
};
''';
