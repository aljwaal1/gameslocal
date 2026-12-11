'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const vm = require('node:vm');
function guest({ deny=false, defer=false } = {}) {
  const shared='lib/core/network/browser_guest_audio.dart';
  const classic=fs.readFileSync('lib/core/network/arcade_browser_page.dart','utf8');
  const source=fs.existsSync(shared)?fs.readFileSync(shared,'utf8'):classic;
  const markup=source.match(/<button id="sound"[^>]*>([^<]*)/)[1];
  const code=fs.existsSync(shared)?source.match(/const browserGuestAudioScript = r'''([\s\S]*?)''';/)[1]:
    'let muted=false,audio=null; const sound=document.getElementById("sound");\n'+classic.slice(classic.indexOf('function unlockAudio()'),classic.indexOf('const game = window.mountArcade'));
  const targets=new Map(), deferred=[], contexts=[];
  let tones=0, allow=!deny;
  class Target {
    handlers={}; attributes={}; textContent='';
    addEventListener(name,fn){this.handlers[name]=fn;}
    fire(name){this.handlers[name]?.();}
    setAttribute(k,v){this.attributes[k]=v;}
  }
  const document=new Target(), window=new Target();
  document.getElementById=id=>{if(!targets.has(id)) targets.set(id,new Target());return targets.get(id);};
  const sound=document.getElementById('sound'); sound.textContent=markup;
  window.AudioContext=class {
    constructor(){this.state='suspended';this.currentTime=0;this.destination={};contexts.push(this);}
    resume(){if(!allow)return Promise.reject(new Error('NotAllowedError'));if(defer)return new Promise(r=>deferred.push(()=>{this.state='running';r();}));this.state='running';return Promise.resolve();}
    suspend(){this.state='suspended';return Promise.resolve();}
    close(){this.state='closed';return Promise.resolve();}
    addEventListener(){}
    createOscillator(){return {frequency:{},connect:g=>g,disconnect(){},start(){++tones;},stop(){}};}
    createGain(){return {gain:{setValueAtTime(){},linearRampToValueAtTime(){},exponentialRampToValueAtTime(){}},connect(){},disconnect(){}};}
  };
  const scope=vm.createContext({document,window,setTimeout,clearTimeout,console});vm.runInContext(code,scope);
  return {document,sound,deferred,contexts,join:()=>window.gamesLocalAudio?.joinGesture(),tones:()=>tones,setAllow:()=>{allow=true;},tone:()=>vm.runInContext('window.gamesLocalAudio ? window.gamesLocalAudio.tone(620,.05,.04) : tone(620,.05,.04)',scope)};
}
const queued=()=>new Promise(resolve=>setImmediate(resolve));
test('first dedicated tap enables and confirms audio rather than muting',async()=>{
  const x=guest(); assert.match(x.sound.textContent,/تفعيل الصوت/); assert.equal(x.tones(),0);
  x.sound.fire('click');await queued();assert.equal(x.tones(),1);assert.equal(x.sound.textContent,'كتم الصوت');
  x.tone();assert.equal(x.tones(),2);x.sound.fire('click');x.tone();assert.equal(x.tones(),2);assert.match(x.sound.textContent,/تشغيل الصوت/);
});
test('a rejected resume remains retryable; hiding blocks effects and requires a new gesture',async()=>{
  const x=guest({deny:true});x.sound.fire('click');await queued();assert.match(x.sound.textContent,/إعادة تفعيل الصوت/);assert.equal(x.tones(),0);
  x.setAllow();x.sound.fire('click');await queued();x.document.hidden=true;x.document.fire('visibilitychange');x.tone();
  x.document.hidden=false;x.document.fire('visibilitychange');x.tone();assert.equal(x.tones(),1);assert.match(x.sound.textContent,/إعادة تفعيل الصوت/);
  x.sound.fire('click');await queued();assert.equal(x.tones(),2);assert.equal(x.contexts.length,3,'denied and stale contexts are recreated');
});
test('a pending resume cannot play when the page is hidden during the request',async()=>{
  const x=guest({defer:true});x.sound.fire('click');x.document.hidden=true;x.document.fire('visibilitychange');
  assert.equal(x.deferred.length,1);x.deferred.shift()();await queued();assert.equal(x.tones(),0);
});
test('user mute survives gameplay sounds, rejoin and a page interruption',async()=>{
  const x=guest();x.sound.fire('click');await queued();x.sound.fire('click');
  x.document.hidden=true;x.document.fire('visibilitychange');x.document.hidden=false;x.document.fire('visibilitychange');
  x.join();x.tone();await queued();assert.equal(x.tones(),1);assert.equal(x.sound.textContent,'تشغيل الصوت');
  x.sound.fire('click');await queued();assert.equal(x.tones(),2);
});
