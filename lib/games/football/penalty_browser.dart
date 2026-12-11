// The browser is only a controller and presentation. Android resolves every
// shot using the same rules as native play, including misses and saves.
const String penaltyBrowserScript = r'''
window.mountArcade = ({canvas,hud,controls,status,send,tone}) => {
  const ctx=canvas.getContext('2d'), clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
  let connected=false, started=false, view=null, received=0;
  let drag=null, waitingUntil=0, frame=0, kicked=false;
  const text={goal:'⚽ هدف!',save:'🧤 تصدٍ!',post:'💥 في القائم!',miss:'خارج المرمى'};
  status.setAttribute('aria-live','polite');
  const skin=document.createElement('style');
  skin.textContent=`
    :root,body{background:#02070c;color:#f2f8ff}
    main>header{background:#07131d;border-bottom:1px solid #284356;padding:8px;border-radius:12px}
    #hud:not(:empty){display:grid;grid-template-columns:1fr auto 1fr;align-items:center;gap:10px;padding:9px 12px;background:#0a1722;border:1px solid #273a47;border-radius:14px}
    .penalty-side{display:grid;gap:3px;color:#b7cadb;font-size:.78rem}.penalty-side:last-child{text-align:left}
    .penalty-side b{font-size:1.7rem;line-height:1;color:white}.penalty-side small{font-size:.72rem}
    .penalty-center{padding:7px 9px;border-radius:999px;background:#122636;color:#ffd166;font-weight:800;font-size:.74rem}
    #status{min-height:36px;margin:0;padding:8px 10px;text-align:center;background:#0d1b28;border-radius:12px;color:white;font-weight:800}
    #status[data-outcome="goal"]{background:#087053}
    #arena{border-radius:12px;outline:1px solid #264c51;outline-offset:-1px}
    #controls button{padding-inline:5px;background:#19374a;color:#f0f9ff;border:1px solid #3d6175}
  `;
  document.head.appendChild(skin);
  let lastScore='';
  const side=(label,goals,shots)=>{
    const wrap=document.createElement('div');wrap.className='penalty-side';
    const title=document.createElement('span'), value=document.createElement('b'), played=document.createElement('small');
    title.textContent=label;value.textContent=goals;played.textContent=shots+' تسديدات';
    wrap.append(title,value,played);return wrap;
  };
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
    const score=view ? [view.rightGoals,view.rightShots,view.leftGoals,view.leftShots].join(':') : '';
    if (score!==lastScore) {
      lastScore=score;
      if(view) {
        const center=document.createElement('span');center.className='penalty-center';center.textContent='ركلات الترجيح';
        hud.replaceChildren(side('أنت',view.rightGoals,view.rightShots),center,side('المضيف',view.leftGoals,view.leftShots));
      } else hud.replaceChildren();
    }
    const next=statusText(), outcome=view?.phase==='result'?view.outcome:'';
    if (status.textContent!==next) status.textContent=next;
    if (status.dataset.outcome!==outcome) status.dataset.outcome=outcome;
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
    const gw=Math.min(w*.46,h*.86), gh=gw/3;
    return {gx:(w-gw)/2,gy:h*.39-gh,gw,gh,bx:w*.5,by:h*.83};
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

  // The invitation's CSP forbids images. Paint and cache the Android-style
  // night stadium locally, without changing the room or fetching an asset.
  const scenery=document.createElement('canvas');
  function backdrop(w,h,px,py) {
    if (scenery.width===px&&scenery.height===py&&scenery.dataset.ready) return;
    scenery.width=px;scenery.height=py;scenery.dataset.ready='1';
    const c=scenery.getContext('2d');c.setTransform(px/w,0,0,py/h,0,0);
    const {gx,gy,gw,gh}=geom(w,h), bottom=gy+gh, horizon=bottom-gh*.13;
    const path=(points,fill,stroke,width=1)=>{
      c.beginPath();points.forEach(([x,y],i)=>i?c.lineTo(x,y):c.moveTo(x,y));
      if(fill){c.fillStyle=fill;c.fill();}
      if(stroke){c.strokeStyle=stroke;c.lineWidth=width;c.stroke();}
    };
    const sky=c.createLinearGradient(0,0,0,bottom);
    sky.addColorStop(0,'#07131f');sky.addColorStop(.56,'#203b52');sky.addColorStop(1,'#102830');
    c.fillStyle=sky;c.fillRect(0,0,w,horizon);
    for(let i=0;i<12;i++){
      const x=i*w/11;
      path([[w*.5,h*.035],[x,h*.16]],null,'#789eb94d',1);
      path([[x,h*.035],[x,h*.15]],null,'#52788854',1);
    }
    path([[0,h*.07],[w*.24,h*.041],[w*.5,h*.035],[w*.76,h*.041],[w,h*.07]],null,'#48aeeb',1.4);
    let seed=73;
    const noise=()=>((seed=(Math.imul(1664525,seed)+1013904223)>>>0)/4294967296);
    const band=(top,depth)=>{
      c.fillStyle='#101e30';c.fillRect(0,h*top,w,h*depth);
      const colors=['#43627f','#274461','#587593','#8b929a','#30415d','#59698a','#4c465b'];
      for(let i=0;i<850;i++){
        const x=noise()*w,y=h*(top+noise()*depth),r=noise()*1.15+.25;
        if((x/w*8)%1<.09) continue;
        c.fillStyle=colors[Math.floor(noise()*colors.length)];c.fillRect(x,y,r,r);
      }
    };
    band(.15,.096);band(.261,Math.max(.038,horizon/h-.261));
    const leds=c.createLinearGradient(0,0,w,0);
    ['#1695c4','#46cdff','#422b94','#15abe4','#2c357d','#3be4ff','#193a79'].forEach((v,i)=>leds.addColorStop(i/6,v));
    c.fillStyle=leds;c.fillRect(0,h*.245,w,Math.max(3,h*.014));
    for (const x of [w*.052,w*.948]) {
      const halo=c.createRadialGradient(x,h*.025,0,x,h*.025,w*.30);
      halo.addColorStop(0,'#d4edffbb');halo.addColorStop(.27,'#6bbaed55');halo.addColorStop(1,'#5ca5e800');
      c.fillStyle=halo;c.fillRect(0,0,w,horizon);
      c.fillStyle='#eafaff';
      for(let row=0;row<3;row++) for(let col=0;col<5;col++)
        c.fillRect(x-11+col*4,h*.019+row*3,2.2,1.6);
    }
    const grass=c.createLinearGradient(0,horizon,0,h);
    grass.addColorStop(0,'#165940');grass.addColorStop(.6,'#276947');grass.addColorStop(1,'#143e33');
    c.fillStyle=grass;c.fillRect(0,horizon,w,h-horizon);
    for(let i=0;i<9;i++){
      const y=horizon+(h-horizon)*Math.pow(i/9,1.6),next=horizon+(h-horizon)*Math.pow((i+1)/9,1.6);
      c.fillStyle=i%2?'#09291927':'#50b9670f';c.fillRect(0,y,w,next-y);
    }
    for(let i=0;i<460;i++){
      const x=noise()*w,y=horizon+noise()*(h-horizon),r=(y-horizon)/(h-horizon);
      c.fillStyle=i%3?'#8bb87828':'#0e403642';c.fillRect(x,y,.7,r*2+.4);
    }
    path([[0,bottom],[w,bottom]],null,'#e1eed2b5',1);
    path([[0,h*.515],[w,h*.515]],null,'#d2e9c7a2',1.2);
    const backL=gx+gw*.09,backR=gx+gw*.91,backY=gy+gh*.04,backB=horizon;
    path([[gx,gy],[gx+gw,gy],[gx+gw,bottom],[backR,backB],[backL,backB],[gx,bottom],[gx,gy]],'#12332993');
    for(let i=0;i<=24;i++){
      const k=i/24;
      path([[gx+k*gw,gy],[backL+k*(backR-backL),backY],[backL+k*(backR-backL),backB]],null,'#d3eee684',.65);
    }
    for(let i=0;i<=11;i++){
      const k=i/11,y=backY+(backB-backY)*k;
      path([[gx,gy+gh*k],[backL,y],[backR,y],[gx+gw,gy+gh*k]],null,'#e0f5f091',.65);
    }
    path([[gx,bottom],[backL,backB],[backL,backY],[backR,backY],[backR,backB],[gx+gw,bottom]],null,'#c6e6deac',1);
    path([[gx,bottom],[gx,gy],[gx+gw,gy],[gx+gw,bottom]],null,'#c3e1df',Math.max(2,w*.007));
  }
  function actor(x,y,size,shirt,shorts,pose,keeper=false) {
    const poly=(pts,color)=>{ctx.beginPath();pts.forEach(([a,b],i)=>i?ctx.lineTo(a,b):ctx.moveTo(a,b));ctx.closePath();ctx.fillStyle=color;ctx.fill()};
    const stroke=(pts,width,color)=>{
      ctx.beginPath();pts.forEach(([a,b],i)=>i?ctx.lineTo(a,b):ctx.moveTo(a,b));ctx.lineWidth=width;ctx.strokeStyle=color;ctx.stroke();
    };
    ctx.save();ctx.translate(x,y);ctx.scale(size,size);ctx.lineCap='round';ctx.lineJoin='round';
    ctx.fillStyle='#001e236c';ctx.beginPath();ctx.ellipse(0,0,.40,.115,0,0,2*Math.PI);ctx.fill();
    ctx.rotate(keeper?pose*.78:0);
    const bob=keeper?0:Math.abs(pose)*.11;
    stroke([[-.12,-.59-bob],[-.18,-.27+pose*.14],[-.22,-.04]],.11,'#bc8062');
    stroke([[.12,-.59-bob],[.16,-.29-pose*.21],[.18,-.04-pose*.13]],.11,'#bd8463');
    stroke([[-.18,-.24+pose*.14],[-.22,-.05]],.095,shirt);
    stroke([[.16,-.24-pose*.21],[.18,-.04-pose*.13]],.095,shirt);
    stroke([[-.24,-.03],[-.15,-.018]],.07,'#111f31');
    stroke([[.17,-.03-pose*.13],[.25,-.02-pose*.13]],.07,'#111f31');
    poly([[-.21,-.71-bob],[.20,-.71-bob],[.24,-.51-bob],[.02,-.47-bob],[-.03,-.54-bob],[-.21,-.49-bob]],shorts);
    const arms=keeper?(Math.abs(pose)>.2?.72:.36):.31;
    stroke([[-.22,-1.06-bob],[-arms,-.88-bob],[-arms-.04,-.72-bob+pose*.10]],.08,'#aa6f54');
    stroke([[.22,-1.06-bob],[arms,-.88-bob],[arms+.05,-.72-bob+pose*.09]],.08,'#be7a59');
    if (keeper) {
      stroke([[-arms-.02,-.75],[-arms-.06,-.71]],.10,'#dbf1ec');
      stroke([[arms+.02,-.75],[arms+.06,-.71]],.10,'#dbf1ec');
    }
    poly([[-.29,-1.02-bob],[-.16,-1.15-bob],[.13,-1.15-bob],[.29,-1.02-bob],[.23,-.88-bob],[.19,-.95-bob],[.19,-.70-bob],[-.19,-.70-bob],[-.19,-.95-bob],[-.23,-.88-bob]],shirt);
    poly([[.07,-1.13-bob],[.19,-1.05-bob],[.19,-.72-bob],[.04,-.73-bob]],'#00131130');
    stroke([[0,-1.16-bob],[0,-1.25-bob]],.11,'#b47953');
    ctx.fillStyle='#ac7353';ctx.beginPath();ctx.ellipse(0,-1.29-bob,.10,.115,0,0,Math.PI*2);ctx.fill();
    ctx.fillStyle='#171924';ctx.beginPath();ctx.ellipse(0,-1.335-bob,.102,.074,0,0,Math.PI*2);ctx.fill();
    if(!keeper){ctx.font='bold .15px system-ui';ctx.textAlign='center';ctx.fillStyle='#fff9';ctx.fillText('7',0,-.88-bob);}
    ctx.restore();
  }
  function draw(now) {
    frame=0;
    if (!connected) return;
    let w=Math.min(480,canvas.parentElement.clientWidth || 320);
    let h=Math.round(Math.max(w*.92,Math.min(w*1.56,window.innerHeight-236))), dpr=Math.min(window.devicePixelRatio||1,2);
    let px=Math.round(w*dpr), py=Math.round(h*dpr);
    canvas.style.width=w+'px'; canvas.style.height=h+'px';
    if (canvas.width!==px || canvas.height!==py) {canvas.width=px;canvas.height=py;}
    ctx.setTransform(px/w,0,0,py/h,0,0);
    const {gx,gy,gw,gh,bx,by}=geom(w,h), ground=gy+gh;
    const line=(x,y,a,b)=>{ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(a,b);ctx.stroke();};
    const disk=(x,y,r,c)=>{ctx.fillStyle=c;ctx.beginPath();ctx.arc(x,y,r,0,Math.PI*2);ctx.fill();};
    backdrop(w,h,px,py);
    ctx.drawImage(scenery,0,0,w,h);

    const flying=view && view.phase==='flying', result=view && view.phase==='result';
    const t=flying?clamp(view.progress+(now-received)/1650,0,.86):result?.86:0;
    const f=clamp((t-.38)/.48,0,1), dive=clamp((t-.28)/.52,0,1);
    let kx=w*.5, ky=ground+gh*.18, x=bx,y=by;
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
    actor(kx,ky,Math.max(15,w*.082),'#119c91','#153949',(kx-w*.5)/gw*2.7,true);
    const run=clamp(t/.38,0,1);
    actor(bx-w*(.24-.14*run),by+h*(.14-.12*run),w*(.225-.085*run),
      view?.turn%2===0?'#224c80':'#b32338','#161f2a',run ? Math.sin(run*9)*.66 : -.30);
    if (drag && canShoot()) {
      const aim=swipe(drag.start,drag.end),ax=gx+aim.x*gw,ay=gy+aim.y*gh;
      ctx.strokeStyle=aim.power>.92?'#ff9278':'#84ffdc';ctx.lineWidth=2;
      ctx.setLineDash([5,5]);line(bx,by,ax,ay);ctx.setLineDash([]);
      ctx.beginPath();ctx.arc(ax,ay,8,0,Math.PI*2);ctx.stroke();
      ctx.fillStyle='#0d2132';ctx.fillRect(w*.32,h*.94,w*.36,5);
      ctx.fillStyle='#84ffdc';ctx.fillRect(w*.32,h*.94,w*.36*aim.power,5);
    }
    const ballSize=Math.max(2.5,w*(.018-.009*f));
    ctx.save();ctx.translate(x,y);ctx.rotate(f*8+(view?.curve||0));
    disk(0,0,ballSize,'#f6fcf5');
    for(let i=0;i<6;i++){
      const angle=i*Math.PI/3;
      disk(Math.sin(angle)*ballSize*.71,Math.cos(angle)*ballSize*.71,ballSize*.23,'#253044');
    }
    disk(0,0,ballSize*.29,'#1d2934');
    disk(-ballSize*.34,-ballSize*.41,ballSize*.22,'#ffffffad');ctx.restore();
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
