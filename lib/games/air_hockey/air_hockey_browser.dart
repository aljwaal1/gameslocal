/// Canvas guest for the host-authoritative native LAN Air Hockey game.
const String airHockeyBrowserScript = r'''
'use strict';
window.mountArcade = function ({canvas, hud, controls, send, tone}) {
  const W = 640, H = 920;
  const HOME = '#4ff4d7', AWAY = '#ff91bc';
  const clamp = (n, min, max) => Math.max(min, Math.min(max, n));
  const startPose = () => ({guest:[.5,.84],host:[.5,.16],puck:[.5,.5]});
  let target = startPose(), displayed = startPose();
  let connected = false, started = false, ready = false, playing = false;
  let own = 0, opponent = 0, pointer = null, pending = null, preview = null;
  let frameQueued = false, lastSent = -Infinity, lastFrame = 0;
  let goalUntil = 0, goalOwn = false;

  canvas.width = W;
  canvas.height = H;
  Object.assign(canvas.style, {
    display:'block', width:'100%', maxWidth:'min(390px, 45vh)', height:'auto',
    marginInline:'auto', touchAction:'none', userSelect:'none',
    webkitUserSelect:'none', webkitTouchCallout:'none', borderRadius:'16px'
  });
  if (typeof CSS !== 'undefined' && CSS.supports('height', '1svh')) {
    canvas.style.maxWidth = 'min(390px, 45svh)';
  }
  canvas.setAttribute('aria-label', 'ملعب الهوكي الهوائي. اسحب المضرب في النصف السفلي.');

  const scores = document.createElement('div');
  const ownCard = document.createElement('span'), awayCard = document.createElement('span');
  Object.assign(scores.style, {
    display:'grid', gridTemplateColumns:'1fr 1fr', gap:'8px', width:'100%',
    maxWidth:'390px', marginInline:'auto'
  });
  for (const [card, color] of [[ownCard, HOME], [awayCard, AWAY]]) {
    Object.assign(card.style, {
      border:'1px solid ' + color, borderRadius:'10px', color,
      background:'#0d2031', textAlign:'center', padding:'5px 8px',
      fontWeight:'700', fontVariantNumeric:'tabular-nums'
    });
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
    const ownText = 'أنت ' + own, awayText = 'الخصم ' + opponent;
    if (ownCard.textContent !== ownText) ownCard.textContent = ownText;
    if (awayCard.textContent !== awayText) awayCard.textContent = awayText;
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
    if (id !== null && canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id);
  }

  const canMove = () => connected && started && ready && playing;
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
    canvas.setPointerCapture(pointer);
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
    pointer = null;
    preview = null;
    if (canvas.hasPointerCapture(e.pointerId)) canvas.releasePointerCapture(e.pointerId);
    schedule();
  });
  for (const event of ['pointercancel', 'lostpointercapture']) {
    canvas.addEventListener(event, e => { if (pointer === e.pointerId) clearPointer(); });
  }
  window.addEventListener('blur', clearPointer);

  const ctx = canvas.getContext('2d');
  // Paint the static field once. Only the discs and score flash change per frame.
  const surface = document.createElement('canvas');
  surface.width = W; surface.height = H;
  const ice = surface.getContext('2d');
  const rink = ice.createLinearGradient(0, 0, 0, H);
  rink.addColorStop(0, '#42233d');
  rink.addColorStop(.48, '#142b45');
  rink.addColorStop(.52, '#12364b');
  rink.addColorStop(1, '#0c4747');
  ice.fillStyle = rink;
  ice.fillRect(0,0,W,H);
  ice.fillStyle = '#dbf7ff21';
  for (let x = 26; x < W - 12; x += 21) {
    for (let y = 20; y < H - 8; y += 21) ice.fillRect(x,y,1.8,1.8);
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
  const rails = ice.createLinearGradient(0, 0, 0, H);
  rails.addColorStop(0, AWAY);
  rails.addColorStop(.5, '#769cbb');
  rails.addColorStop(1, HOME);
  ice.strokeStyle = rails;
  ice.lineWidth = 9;
  // Keep a goal-width gap in each end rail: same goal geometry as native.
  for (const x of [6,W-6]) line(ice,x,0,x,H);
  for (const y of [6,H-6]) {
    line(ice,6,y,.31*W,y);
    line(ice,.69*W,y,W-6,y);
  }
  ice.lineWidth = 2;
  ice.strokeStyle = '#accde4a0';
  line(ice,8,H/2,W-8,H/2);
  circle(ice,W/2,H/2,W*.15); ice.stroke();
  circle(ice,W/2,H/2,6); ice.fillStyle = '#b6d5e1'; ice.fill();
  for (const [atTop,color] of [[true,AWAY],[false,HOME]]) {
    const y = (atTop ? .035 : .965) * H;
    ice.fillStyle = color + '33';
    ice.fillRect(.31*W,atTop ? 0 : y,.38*W,.035*H);
    ice.strokeStyle = color + 'aa';
    ice.beginPath();
    ice.arc(W/2,y,W*.28,atTop ? 0 : Math.PI,atTop ? Math.PI : Math.PI*2);
    ice.stroke();
    for (const fraction of [.31,.69]) {
      circle(ice,fraction*W,y,6);
      ice.fillStyle = color;
      ice.fill();
    }
  }

  function disc(pose, r, tint, paddle) {
    const x = pose[0]*W, y = pose[1]*H;
    ctx.save();
    ctx.shadowColor = tint;
    ctx.shadowBlur = paddle ? 22 : 14;
    circle(ctx,x,y,r);
    ctx.fillStyle = tint; ctx.fill();
    ctx.shadowBlur = 0;
    const shade = ctx.createRadialGradient(x-r*.24,y-r*.32,0,x,y,r);
    shade.addColorStop(0,'#ffffffbf');
    shade.addColorStop(.42,'#ffffff0d');
    shade.addColorStop(1,'#071323ab');
    ctx.fillStyle = shade; ctx.fill();
    ctx.strokeStyle = tint; ctx.lineWidth = 3; ctx.stroke();
    if (paddle) {
      circle(ctx,x,y,r*.55);
      ctx.fillStyle = '#0a152eac'; ctx.fill();
      ctx.strokeStyle = '#ffffff69'; ctx.lineWidth = 2; ctx.stroke();
      circle(ctx,x,y,r*.34);
      ctx.fillStyle = tint + '95'; ctx.fill();
    }
    ctx.restore();
  }

  function draw(stamp) {
    frameQueued = false;
    if (canMove() && pending && stamp - lastSent >= 34) {
      const [x,y] = pending;
      pending = null;
      lastSent = stamp;
      // The native host mirrors this guest y once on receipt.
      send({action:'hockey_control', x, y});
    }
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
    disc(displayed.host,W*.065,AWAY,true);
    disc(displayed.guest,W*.065,HOME,true);
    disc(displayed.puck,W*.035,'#f5fff4',false);
    if (goalUntil > stamp) {
      const time = clamp((goalUntil-stamp)/530,0,1);
      ctx.strokeStyle = goalOwn ? HOME : AWAY;
      ctx.lineWidth = 10;
      ctx.globalAlpha = time * .7;
      ctx.strokeRect(9,9,W-18,H-18);
      ctx.globalAlpha = 1;
    } else if (goalUntil) {
      goalUntil = 0;
      updateLabels();
    }
    if (settling || pending || goalUntil) schedule();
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
    target = {
      puck:[clamp(puckX,0,1),clamp(1-puckY,0,1)],
      guest:[clamp(topX,.10,.90),clamp(1-topY,.51,.92)],
      host:[clamp(bottomX,.10,.90),clamp(1-bottomY,.08,.49)]
    };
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
