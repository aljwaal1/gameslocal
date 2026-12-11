// Run from the repository root with Playwright WebKit installed.
const assert=require('node:assert/strict'),fs=require('node:fs');
const {webkit}=require('playwright');
const read=f=>fs.readFileSync('lib/'+f,'utf8').split("r'''")[1].split("'''")[0];
const penalty=read('games/football/penalty_browser.dart');
const {hydrateAudio}=require('./browser_guest_audio_fixtures.cjs');
const words=fs.readFileSync('lib/games/name_animal_object/iphone_web_bridge.dart','utf8');
const html=hydrateAudio(words.match(/<!doctype html>[\s\S]*?<\/html>/)[0]);
(async()=>{
 const browser=await webkit.launch();
 for(const width of [320,390]){
 const page=await browser.newPage({viewport:{width,height:width===320?640:844}, deviceScaleFactor:2,isMobile:true,hasTouch:true});
 const errors=[];
 page.on('pageerror',e=>errors.push(e.message));
 await page.route('http://parity.test/**', r=>r.fulfill({body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>body{margin:0;padding:12px}#arena{display:block;margin:auto;max-width:100%;touch-action:none}#controls{display:grid;gap:5px}button{min-height:44px}</style><main><header>ركلات الترجيح</header><section><div id="hud"></div><p id="status"></p><canvas id="arena"></canvas><div id="controls"></div></section></main><script>'+penalty+`window.sent=[];window.game=mountArcade({canvas:arena,hud,controls,status:document.getElementById('status'),send:packet=>(sent.push(packet),true),tone:()=>{}}); game.connection(true,true); window.ready={action:'browser_penalty_state',phase:'ready',round:2,turn:1,leftGoals:0,rightGoals:0,leftShots:1,rightShots:0};game.state(ready);</script>`,contentType:'text/html; charset=utf-8',headers:{'Content-Security-Policy':"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline';"}}));
 await page.goto('http://parity.test/');
 await page.waitForFunction(()=>document.querySelector('canvas').height>500);
 const arena=page.locator('canvas');
 assert(await arena.evaluate(c=>{const p=c.getContext('2d').getImageData(0,0,c.width,c.height).data;return p.some((v,i)=>i%4===1&&v>120)}));
 if(process.env.CAPTURE_DIR) await page.screenshot({path:`${process.env.CAPTURE_DIR}/penalty-parity-webkit-${width}.png`});
 await page.getByRole('button',{name:'سدد نحو وسط'}).click();
 assert.deepEqual(await page.evaluate(()=>sent[0]),{action:'browser_penalty_shot',round:2,turn:1,x:.5,y:.36,power:.8,curve:0});
 assert(await page.getByRole('button',{name:'سدد نحو وسط'}).isDisabled());
 await page.evaluate(()=>game.state({...ready,phase:'result',outcome:'goal',rightGoals:1,rightShots:1,tx:.5,ty:.3,kx:.3,ky:.5,curve:0}));
 assert.equal(await page.locator('#status').getAttribute('data-outcome'),'goal');
 await page.evaluate(()=>game.state({...ready,turn:3}));
 await arena.scrollIntoViewIfNeeded(); const rc=await arena.boundingBox();
 await page.mouse.move(rc.x+rc.width*.5,rc.y+rc.height*.83);
 await page.mouse.down();
 await page.mouse.move(rc.x+rc.width*.5,rc.y+rc.height*.34,{steps:5});
 await page.mouse.up();
 const shot=await page.evaluate(()=>sent[1]);
 assert(shot&&shot.turn===3&&Math.abs(shot.x-.5)<.02&&shot.y<.99);
 await page.evaluate(()=>game.connection(false,false));
 assert.equal(await page.locator('#hud').textContent(),'');
 assert.deepEqual(errors,[]);await page.close();

 const names=await browser.newPage({viewport:{width,height:width===320?640:844},deviceScaleFactor:2,isMobile:true,hasTouch:true});
 names.on('pageerror',e=>errors.push(e.message));
 await names.setContent(html);
 await names.evaluate(()=>{window.packets=[];window.WebSocket=class{constructor(){this.readyState=1;queueMicrotask(()=>this.onopen())}send(p){packets.push(JSON.parse(p))}}});
 // Suppress socket URL resolution at about:blank; mock accepts the passed URL.
 await names.locator('#name').fill('ضيف');
 await names.locator('#joinButton').click();
 await names.evaluate(()=>{handle({type:'joined',playerId:'p'});handle({type:'round_start',round:1,letter:'ب',seconds:60})});
 assert.equal(await names.locator('#letter').textContent(),'ب');
 assert.equal(await names.locator('#timeBar').getAttribute('max'),'60');
 assert.equal(await names.locator('#fields input').count(),5);
 await names.evaluate(()=>{handle({type:'submit',round:1,answers:{'اسم':'مخفي قبل النتائج'}});handle({type:'results',round:2,letter:'ب',answers:{host:{'اسم':'مخفي قبل النتائج'}}})});
 assert.equal(await names.locator('#resultsList').textContent(),'');
 assert(await names.locator('#results').isHidden());
 await names.getByRole('textbox',{name:'اسم',exact:true}).fill('باسم');
 assert(await names.evaluate(()=>document.documentElement.scrollWidth===innerWidth));
 if(process.env.CAPTURE_DIR) await names.screenshot({path:`${process.env.CAPTURE_DIR}/name-parity-webkit-${width}.png`});
 await names.locator('#submit').click();
 assert.deepEqual(await names.evaluate(()=>packets[1]),{type:'submit',round:1,answers:{'اسم':'باسم','حيوان':'','جماد':'','نبات':'','بلاد':''},endAll:true});
 await names.evaluate(()=>handle({type:'results',round:1,letter:'ب',names:{p:'ضيف',host:'مضيف'},answers:{p:{'اسم':'باسم'},host:{'اسم':'بلال'}},points:{p:10,host:15},scores:{p:10,host:15}}));
 assert.equal(await names.locator('#resultsList h3').first().textContent(),'مضيف');
 assert(await names.evaluate(()=>document.documentElement.scrollWidth===innerWidth));
 if(process.env.CAPTURE_DIR) await names.screenshot({path:`${process.env.CAPTURE_DIR}/name-results-parity-webkit-${width}.png`});
 await names.evaluate(()=>handle({type:'score_proposal',round:1,proposalId:'proposal-1',playerName:'ضيف',oldPoints:10,newPoints:15}));
 await names.getByRole('button',{name:'موافقة'}).click();
 assert.deepEqual(await names.evaluate(()=>packets[2]),{type:'score_vote',proposalId:'proposal-1',approve:true});
 assert.deepEqual(errors,[]);await names.close();
 }
 await browser.close();
 console.log('WebKit 320/390: penalty render/aim/button/status/disconnect and word round/results/submit/vote passed');
})().catch(e=>{console.error(e);process.exit(1)});
