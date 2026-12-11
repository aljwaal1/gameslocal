import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../lib/games/fuel_plane/fuel_plane_browser.dart', import.meta.url), 'utf8');
const js = source.match(/r'''([\s\S]*?)''';/)[1];
const field = (stage, overrides={}) => ({action:'plane_state', running:true, level:stage,
  alive:true, remoteAlive:true, fuel:90, remoteFuel:48, score:913,
  remoteScore:613, planeX:.25, remoteX:.65, distance:1520, objects:[
    {type:0,x:.68,y:.46,size:.066},{type:1,x:.25,y:.30,size:.066},
  ], bullets:[{x:.25,y:.6,remote:false},{x:.65,y:.6,remote:true}], ...overrides});

function mount(){
  const paints=[], gradients=[], sent=[];
  const ctx = new Proxy({}, {get(state,key){
    if (key in state) return state[key];
    if (/^create.*Gradient$/.test(key)) return () => ({addColorStop:(_,color)=>gradients.push(color)});
    return (...args) => { if (key==='fill' || key==='fillRect' || key==='stroke') paints.push([key,state.fillStyle,...args]); };
  }});
  const element=()=>({style:{}, attrs:{}, children:[], listeners:{},textContent:'',
    setAttribute(k,v){this.attrs[k]=v;}, replaceChildren(...c){this.children=c;},
    addEventListener(k,fn){this.listeners[k]=fn;},
  });
  const canvas=element(), hud=element(), controls=element(), status=element();
  canvas.getContext=()=>ctx;
  const window={addEventListener(){}};
  const document={createElement:element, hidden:false, addEventListener(){}};
  vm.runInNewContext(js,{window,document,performance:{now:()=>1000},setTimeout,clearTimeout,setInterval,clearInterval});
  const game=window.mountArcade({canvas,hud,controls,status,send:p=>sent.push(p),tone(){}});
  game.connection(true,true);
  return {game,canvas,hud,controls,paints,gradients,sent};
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
