import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../lib/games/fuel_plane/fuel_plane_browser.dart', import.meta.url), 'utf8');
const art = readFileSync(new URL('../lib/games/fuel_plane/plane_aircraft_art.dart', import.meta.url), 'utf8').split("r'''")[1].split("'''")[0];
const js = 'const planeVector = ' + art + ';\n' + source.match(/r'''([\s\S]*?)''';/)[1];
const field = (stage, overrides={}) => ({action:'plane_state', running:true, level:stage,
  alive:true, remoteAlive:true, fuel:90, remoteFuel:48, score:913,
  remoteScore:613, planeX:.25, remoteX:.65, distance:1520, objects:[
    {type:0,x:.68,y:.46,size:.066},{type:1,x:.25,y:.30,size:.066},
  ], bullets:[{x:.25,y:.6,remote:false},{x:.65,y:.6,remote:true}], ...overrides});

function mount(){
  let now=1000; const paints=[], gradients=[], sent=[], transforms=[];
  const ctx = new Proxy({}, {get(state,key){
    if (key in state) return state[key];
    if (/^create.*Gradient$/.test(key)) return () => ({addColorStop:(_,color)=>gradients.push(color)});
    return (...args) => { if (key==='fill' || key==='fillRect' || key==='stroke') paints.push([key,key==='stroke'?state.strokeStyle:state.fillStyle,...args]); if (['translate','rotate'].includes(key)) transforms.push([key,...args]); };
  }});
  const element=()=>({style:{}, attrs:{}, children:[], listeners:{},writes:0,_text:'',
    get textContent(){return this._text;},
    set textContent(v){this.writes++;this._text=v;},
    setAttribute(k,v){this.attrs[k]=v;}, replaceChildren(...c){this.children=c;},
    addEventListener(k,fn){this.listeners[k]=fn;},
  });
  const canvas=element(), hud=element(), controls=element(), status=element();
  canvas.getContext=()=>ctx;
  const window={addEventListener(){}};
  const document={createElement:element, hidden:false, addEventListener(){}};
  vm.runInNewContext(js,{window,document,performance:{now:()=>now},setTimeout,clearTimeout,setInterval,clearInterval});
  const game=window.mountArcade({canvas,hud,controls,status,send:p=>sent.push(p),tone(){}});
  game.connection(true,true);
  return {game,canvas,hud,controls,status,paints,gradients,sent,transforms,setNow(t){now=t;}};
}

test('uses authoritative stage for all five native scenery palettes and repeats at stage 6',()=>{
  const expected=['#164a65','#6d482e','#088c9c','#477d9a','#183048'];
  const t=mount();
  for(let stage=1;stage<=6;stage++){
    t.gradients.length=0;
    t.game.state(field(stage));
    assert.ok(t.gradients.includes(expected[(stage-1)%expected.length]),`native palette missing for stage ${stage}`);
  }
});

test('uses canyon strata, green fuel, and the native amber and blue artwork',()=>{
  const t=mount();
  t.gradients.length=0;t.paints.length=0;
  t.game.state(field(2));
  assert.ok(t.paints.some(x=>x[1]==='#b87e4c'),'missing canyon cliffs');
  for(const c of ['#61ef94','#81efff','#ffc366','#a4f5ff','#ffc475']){
    assert.ok(t.gradients.includes(c)||t.paints.some(x=>x[1]===c),`missing native graphic color ${c}`);
  }
  assert.ok(t.canvas.height / t.canvas.width > 1.55,'flight field is too short');
});

test('renders own fuel, both scores and host stage without changing the controls sent to Android',()=>{
  const t=mount();t.game.state(field(2));
  const all = x => [x.textContent,...x.children.flatMap(all)].join(' ');
  assert.match(all(t.hud),/48%/);
  assert.match(all(t.hud),/613/);
  assert.match(all(t.hud),/913/);
  assert.match(all(t.hud),/المرحلة 2/);
  const range=t.controls.children[1];range.value='.72';range.listeners.input();
  assert.equal(JSON.stringify(t.sent),JSON.stringify([{action:'plane_control',x:.72}]));
});

test('the same host position is blue and the Safari seat is amber',()=>{
  const t=mount(); t.gradients.length=0;
  t.game.state(field(2,{objects:[],bullets:[]}));
  // Flight field draws the host first, guest second. The trim is also used on the aircraft wing.
  const palette=t.gradients.filter(c=>c==='#81efff'||c==='#ffc366');
  assert.equal(palette[0],'#81efff','cyan first aircraft at the host position');
  assert.equal(palette.at(-1),'#ffc366','amber second aircraft at the guest position');
});

test('an old snapshot with no crossing heading has the native left turn fallback',()=>{
  const t=mount(); t.transforms.length=0;
  t.game.state(field(2,{objects:[{type:3,x:.5,y:.4,size:.066}]}));
  assert.ok(t.transforms.some(v=>v[0]==='rotate' && v[1]===-Math.PI/2));
});

test('shared vectors supply the same airframe art for all renderers',()=>{
  const spec=JSON.parse(art);
  assert.deepEqual(Object.keys(spec.paths).sort(),['body','cockpit','enemyWings','tail','wings']);
  assert.deepEqual(spec.paths.body[0],['M',0,-50]);
  assert.deepEqual(spec.paths.tail.at(-1),['Z']);
  const t=mount();t.transforms.length=0;
  t.game.state(field(2,{objects:[{type:3,x:.5,y:.4,size:.066,heading:1}]}));
  assert.ok(t.transforms.some(v=>v[0]==='rotate' && v[1]===Math.PI/2));
});


test('immediately paints guest steering and retains it during a stale host echo',()=>{
  const t=mount();
  const host=field(1,{objects:[],bullets:[]});
  t.game.state(host);
  const x = () => t.transforms.filter(a=>a[0]==='translate'&&a[2]===t.canvas.height*.82).at(-1)?.[1];
  assert.equal(x(),260);
  const range=t.controls.children[1];
  range.value='.83';
  range.listeners.input();
  assert.equal(x(),332,'immediate local draw before any host reply');
  assert.equal(t.sent.at(-1)?.x,.83);
  t.setNow(1080);
  t.game.state(host);
  assert.equal(x(),332,'a stale host echo must not pull the guest back during its acknowledgement window');
  t.setNow(1400);
  t.game.state(host);
  assert.equal(x(),260,'host state wins again after the bounded prediction window');
  t.game.state({...host,remoteX:.8});
  assert.equal(x(),320);
});

test('marks host-provided dodge obstacles with a high-contrast outline and text',()=>{
  const t=mount(), rock={type:1,x:.50,y:.40,size:.066};
  t.paints.length=0;t.game.state(field(3,{objects:[rock]}));
  assert.doesNotMatch(t.status.textContent,/العائق البرتقالي/);
  assert.ok(!t.paints.some(a=>a[0]==='stroke'&&a[1]==='#ffb654'));
  t.paints.length=0;t.game.state(field(3,{objects:[{...rock,dodgeOnly:true}]}));
  assert.match(t.status.textContent,/لا تكسره النيران/);
  assert.ok(t.paints.some(a=>a[0]==='stroke'&&a[1]==='#ffb654'));
  assert.deepEqual(t.sent,[],'Safari only renders authoritative hazards');
});

test('announces a readable warning once and then the host draw, not a guest win',()=>{
  const t=mount(), rock={type:1,x:.50,y:.40,size:.066,dodgeOnly:true};
  t.game.state(field(3,{objects:[rock]}));
  assert.equal(t.status.attrs.role,'status');
  assert.equal(t.status.attrs['aria-atomic'],'true');
  assert.match(t.status.textContent,/لا تكسره النيران/);
  assert.ok(t.paints.some(a=>a[0]==='stroke'&&a[1]==='#fff4d1'),'non-color warning mark');
  const before=t.status.writes;
  t.game.state(field(3,{objects:[{...rock,y:.41}]}));
  assert.equal(t.status.writes,before,'unchanged status must not be announced every snapshot');
  t.game.state(field(3,{mode:0,running:false,gameOver:true,alive:false,remoteAlive:false}));
  assert.equal(t.status.textContent,'تعادل');
  assert.equal(t.status.writes,before+1);
  assert.deepEqual(t.sent,[]);
});
