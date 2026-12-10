// The browser is only a controller and presentation. Android resolves every
// shot using the same rules as native play, including misses and saves.
const String penaltyBrowserScript = r'''
window.mountArcade = ({canvas,hud,controls,status,send,tone}) => {
  const ctx=canvas.getContext('2d'), clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
  let connected=false, started=false, view=null, received=0;
  let drag=null, waitingUntil=0, frame=0, kicked=false;
  const text={goal:'⚽ هدف!',save:'🧤 تصدٍ!',post:'💥 في القائم!',miss:'خارج المرمى'};
  status.setAttribute('aria-live','polite');
  canvas.setAttribute('aria-label','ملعب ركلات الترجيح');
  controls.style.gridTemplateColumns='repeat(3,minmax(0,1fr))';
  controls.setAttribute('dir','ltr');
  const buttons=[['يسار',.12],['وسط',.5],['يمين',.88]].map(([label,x])=>{
    const b=document.createElement('button');
    b.type='button'; b.textContent=label; b.dir='rtl';
    b.setAttribute('aria-label','سدد نحو '+label);
    b.addEventListener('click',()=>shoot({x,y:.36,power:.8,curve:0}));
    controls.appendChild(b);
    return b;
  });
  const canShoot=()=>connected && started && view && view.phase==='ready' &&
      view.turn%2===1 && performance.now()>=waitingUntil;
  function statusText() {
    if (!connected || !started) return 'بانتظار بدء المضيف';
    if (!view) return 'تجهيز الملعب على جهاز المضيف…';
    if (view.phase==='paused') return 'المباراة متوقفة مؤقتًا على أندرويد';
    if (view.phase==='finished') return view.rightGoals>view.leftGoals ?
      '🏆 فزت بالمباراة' : '🏆 فاز المضيف';
    if (view.phase==='result') return text[view.outcome] || '';
    if (view.phase==='flying') return view.turn%2===1 ? 'التسديدة تنطلق…' : 'المضيف يسدد…';
    if (view.turn%2===0) return 'دور المضيف في التسديد';
    if (performance.now()<waitingUntil) return 'بانتظار تأكيد التسديدة…';
    return 'دورك: اسحب من الكرة نحو المرمى أو اختر جهة التسديد.';
  }
  function labels() {
    const score=view ? 'أنت '+view.rightGoals+' من '+view.rightShots+
      '  •  المضيف '+view.leftGoals+' من '+view.leftShots : '';
    if (hud.textContent!==score) hud.textContent=score;
    const next=statusText();
    if (status.textContent!==next) status.textContent=next;
    const disabled=!canShoot();
    buttons.forEach(b=>{if(b.disabled!==disabled) b.disabled=disabled;});
  }
  function shoot(fields) {
    if (!canShoot()) return;
    if (send({action:'browser_penalty_shot',round:view.round,turn:view.turn,...fields})) {
      waitingUntil=performance.now()+2500;
      labels();
    }
  }
  const geom=(w,h)=>{
    const gw=Math.min(w*.59,h*.86), gh=gw/2.65;
    return {gx:(w-gw)/2,gy:h*.44-gh,gw,gh,bx:w*.5,by:h*.83};
  };
  function box() {
    const r=canvas.getBoundingClientRect();
    return {...geom(r.width,r.height),r};
  }
  function swipe(start,end) {
    const {gx,gy,gw,gh,r}=box(), dx=end.x-start.x,dy=end.y-start.y;
    return {x:clamp((end.x-gx)/gw,.02,.98), y:clamp((end.y-gy)/gh,.03,.97),
      power:.52+.48*clamp(Math.hypot(dx,dy)/(r.height*.88),0,1),
      curve:clamp(dx/r.width*1.65,-.45,.45)};
  }
  const eventPoint=(e,r)=>({x:e.clientX-r.left,y:e.clientY-r.top});
  canvas.addEventListener('pointerdown',e=>{
    if (drag || !canShoot() || (e.pointerType==='mouse' && e.button!==0)) return;
    const {r,bx,by}=box(), start=eventPoint(e,r);
    if (Math.hypot(start.x-bx,start.y-by)>Math.max(27,r.width*.11)) return;
    drag={id:e.pointerId,start,end:start};
    try {canvas.setPointerCapture(e.pointerId);} catch(_) {}
  });
  canvas.addEventListener('pointermove',e=>{
    if (drag && e.pointerId===drag.id) drag.end=eventPoint(e,box().r);
  });
  canvas.addEventListener('pointerup',e=>{
    if (!drag || e.pointerId!==drag.id) return;
    const {start}=drag, end=eventPoint(e,box().r);
    drag=null;
    if (end.y<=start.y-14 && Math.hypot(end.x-start.x,end.y-start.y)>=24)
      shoot(swipe(start,end));
  });
  ['pointercancel','lostpointercapture'].forEach(type=>canvas.addEventListener(type,e=>{
    if (drag && e.pointerId===drag.id) drag=null;
  }));
  document.addEventListener('visibilitychange',()=>{if (document.hidden) drag=null;});

  function draw(now) {
    frame=0;
    if (!connected) return;
    let w=Math.min(480,canvas.parentElement.clientWidth || 320);
    let h=Math.round(w*.86), dpr=Math.min(window.devicePixelRatio||1,2);
    let px=Math.round(w*dpr), py=Math.round(h*dpr);
    canvas.style.width=w+'px'; canvas.style.height=h+'px';
    if (canvas.width!==px || canvas.height!==py) {canvas.width=px;canvas.height=py;}
    ctx.setTransform(px/w,0,0,py/h,0,0);
    const {gx,gy,gw,gh,bx,by}=geom(w,h), ground=gy+gh;
    const line=(x,y,a,b)=>{ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(a,b);ctx.stroke();};
    const disk=(x,y,r,c)=>{ctx.fillStyle=c;ctx.beginPath();ctx.arc(x,y,r,0,Math.PI*2);ctx.fill();};
    const sky=ctx.createLinearGradient(0,0,0,h);
    sky.addColorStop(0,'#07112d');sky.addColorStop(.40,'#345977');
    sky.addColorStop(.44,'#16745e');sky.addColorStop(1,'#0b3d37');
    ctx.fillStyle=sky;ctx.fillRect(0,0,w,h);
    ctx.fillStyle='#a8d8ff26';ctx.fillRect(w*.04,h*.10,w*.21,h*.10);
    ctx.fillRect(w*.75,h*.10,w*.21,h*.10);
    for (let i=1;i<=5;i++) {
      ctx.fillStyle=i%2?'#6ae38312':'#08332a24';
      ctx.fillRect(0,ground+(h-ground)*(i-1)/5,w,(h-ground)/5);
    }
    ctx.lineWidth=1.5;ctx.strokeStyle='#b2f9d085';
    line(gx*.7,ground,0,h);line(w-gx*.7,ground,w,h);
    line(w*.16,h*.59,w*.84,h*.59);
    ctx.fillStyle='#112b3a9b';ctx.fillRect(gx,gy,gw,gh);
    ctx.strokeStyle='#e3fbff50';ctx.lineWidth=1;
    for(let i=1;i<12;i++) line(gx+gw*i/12,gy,gx+gw*i/12,ground);
    for(let i=1;i<5;i++) line(gx,gy+gh*i/5,gx+gw,gy+gh*i/5);
    ctx.lineWidth=5;ctx.strokeStyle='#f3fcff';
    ctx.beginPath();ctx.moveTo(gx,ground);ctx.lineTo(gx,gy);
    ctx.lineTo(gx+gw,gy);ctx.lineTo(gx+gw,ground);ctx.stroke();

    const flying=view && view.phase==='flying', result=view && view.phase==='result';
    const t=flying?clamp(view.progress+(now-received)/1650,0,.86):result?.86:0;
    const f=clamp((t-.38)/.48,0,1), dive=clamp((t-.28)/.52,0,1);
    let kx=w*.5, ky=ground-gh*.22, x=bx,y=by;
    if (flying || result) {
      let targetX=gx+gw*view.tx,targetY=gy+gh*view.ty;
      if (result && view.outcome==='save') {targetX=gx+gw*view.kx;targetY=gy+gh*view.ky;}
      if (result && view.outcome==='post') {
        if (view.ty<.12) targetY=gy;
        else targetX=view.tx<.5?gx:gx+gw;
      }
      if (result && view.outcome==='miss') targetX=view.tx<.5?gx*.6:gx+gw+gx*.4;
      x=bx+(targetX-bx)*f+view.curve*Math.sin(f*Math.PI)*gw*.14;
      y=by+(targetY-by)*f-Math.sin(f*Math.PI)*gh*.42;
      kx+=(gx+gw*view.kx-kx)*dive;
      ky+=(gy+gh*view.ky-ky)*dive;
      if (flying && t>=.34 && !kicked) {kicked=true;tone(115,.08,.055,'triangle');}
    }
    ctx.save();ctx.translate(kx,ky);ctx.rotate((kx-w*.5)/gw*2.1);
    ctx.lineCap='round';ctx.strokeStyle='#ffbe54';ctx.lineWidth=Math.max(6,w*.028);
    line(0,0,0,-h*.065);
    ctx.lineWidth=Math.max(3,w*.014);
    line(0,-h*.053,-w*.036,-h*.075);line(0,-h*.053,w*.036,-h*.075);
    ctx.strokeStyle='#e9ecff';line(0,0,-w*.02,h*.034);line(0,0,w*.02,h*.034);
    disk(0,-h*.086,w*.014,'#f8cf9f');ctx.restore();
    if (drag && canShoot()) {
      const aim=swipe(drag.start,drag.end),ax=gx+aim.x*gw,ay=gy+aim.y*gh;
      ctx.strokeStyle=aim.power>.92?'#ff9278':'#84ffdc';ctx.lineWidth=2;
      ctx.setLineDash([5,5]);line(bx,by,ax,ay);ctx.setLineDash([]);
      ctx.beginPath();ctx.arc(ax,ay,8,0,Math.PI*2);ctx.stroke();
      ctx.fillStyle='#0d2132';ctx.fillRect(w*.32,h*.94,w*.36,5);
      ctx.fillStyle='#84ffdc';ctx.fillRect(w*.32,h*.94,w*.36*aim.power,5);
    }
    const ballSize=Math.max(4,w*(.032-.020*f));
    disk(x,y,ballSize,'#f5fbff');disk(x,y,ballSize*.38,'#253c52');
    labels();
    if (connected) frame=requestAnimationFrame(draw);
  }
  return {
    state(data) {
      if (data.action!=='browser_penalty_state') return;
      const isNew=!view || data.round!==view.round || data.turn!==view.turn ||
        data.phase!==view.phase;
      if (isNew) {waitingUntil=0;drag=null;}
      if (isNew && data.phase==='flying' && data.progress<.34) kicked=false;
      if (view && isNew && data.phase==='result') {
        if(data.outcome==='goal') tone(523,.23,.045,'sine');
        else if(data.outcome==='post') tone(760,.15,.035,'triangle');
        else tone(220,.12,.03,'sine');
      }
      view=data;received=performance.now();labels();
    },
    connection(isConnected,isStarted) {
      connected=isConnected;started=isStarted;
      if (!connected) {
        drag=null;view=null;waitingUntil=0;
        if(frame) cancelAnimationFrame(frame);
        frame=0;
      } else if (!frame) frame=requestAnimationFrame(draw);
      labels();
    }
  };
};
''';
