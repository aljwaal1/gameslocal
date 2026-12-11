// Run from the repository root: node tools/test_driving_browser_parity.cjs.
// Requires Playwright and a local WebKit build (or BROWSER=chromium).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const playwright = require('playwright');
const browserName = process.env.BROWSER || 'webkit';
const rgb = (hex) => [1,3,5].map(i => parseInt(hex.slice(i,i+2),16));
const matches = (actual, hex, n=16) => rgb(hex).every((value,i) => Math.abs(actual[i]-value)<=n);
const state = (page, data) => page.evaluate(data=>window.game.state(data),data);
const frame = (page, now) => page.evaluate(now=>window.renderFrame(now),now);
const sample = (page,x,y) => page.locator('canvas').evaluate((canvas,[x,y])=>
  Array.from(canvas.getContext('2d').getImageData(Math.floor(x*canvas.width),Math.floor(y*canvas.height),1,1).data),
  [x,y]);

async function open(page,game) {
  await page.setContent(`<meta name="viewport" content="width=device-width,initial-scale=1">
  <style>*{box-sizing:border-box}body{margin:12px;font-family:system-ui}</style>
  <section id="play" dir="rtl"><div id="hud"></div><p id="status"></p>
  <canvas id="canvas"></canvas><div id="controls"></div></section>`);
  const source=fs.readFileSync(`lib/games/${game}/${game}_browser.dart`,'utf8');
  await page.addScriptTag({content:source.match(/r'''([\s\S]*?)''';/)[1]});
  await page.evaluate(()=>{
    let next=null;
    window.requestAnimationFrame=fn=>{next=fn;};
    window.renderFrame=(now)=>{const cb=next;next=null;cb?.(now);};
    window.sent=[];
    window.game=window.mountArcade({
      canvas:document.getElementById('canvas'),hud:document.getElementById('hud'),
      controls:document.getElementById('controls'),tone(){},send(msg){window.sent.push(msg);}
    });
    window.game.connection(true,true);
  });
}

async function main() {
  const browser = await playwright[browserName].launch(
    process.env.BROWSER_PATH ? {executablePath:process.env.BROWSER_PATH} : {});
  try {
    const page=await browser.newPage({...playwright.devices['iPhone 13'],viewport:{width:390,height:844}});
    const errors=[];
    page.on('pageerror',error=>errors.push(error));
    const hockey = {action:'hockey_state',puckX:.50,puckY:.30,bottomX:.40,bottomY:.84,
      topX:.66,topY:.16,bottomScore:1,topScore:2,playing:true};
    await open(page,'air_hockey');
    await state(page,hockey); // unchanged Android wire format
    await frame(page,100);
    assert.equal(await page.locator('#hud strong').allTextContents().then(x=>x.join(',')),'2,1');
    assert.ok(matches(await sample(page,.28,.50),'#7fadc4',24),'native blue center line');
    assert.ok(matches(await sample(page,.31,.035),'#d7eaf6'),'native goal post');
    const net=await sample(page,.5,.022), plain=await sample(page,.52,.022);
    assert.ok(net[0]>plain[0]+12,'native end net contains vertical threads');
    const puck=await sample(page,.5,.70);
    const hostPaddle=await sample(page,.40,.17);
    const guestPaddle=await sample(page,.66,.85);
    assert.ok(hostPaddle[1]>hostPaddle[0]+45,'Android host keeps its turquoise paddle');
    assert.ok(guestPaddle[0]>guestPaddle[1]+35,'Safari guest keeps its pink paddle');
    assert.ok(puck[0]>210 && puck[2]>200,'guest view mirrors host puck across center line');
    for (const x of [.55,.60,.65]) {
      await state(page,{...hockey,puckX:x});
      await frame(page,100+x*100);
    }
    const trail=await sample(page,.51,.70);
    assert.ok(trail[1]>(await sample(page,.51,.74))[1]+10,'puck leaves native directional trail');
    const rink = await page.locator('canvas').boundingBox();
    await page.mouse.move(rink.x+rink.width*.72,rink.y+rink.height*.79);
    await page.mouse.down(); await frame(page,190); await page.mouse.up();
    const move=await page.evaluate(()=>window.sent.at(-1));
    assert.equal(move.action,'hockey_control');
    assert.ok(Math.abs(move.x-.72)<.01 && Math.abs(move.y-.79)<.01);

    // Safari can deliver the final coordinate only with pointerup. A rejected
    // capture must not discard an otherwise valid touch on the same canvas.
    await page.evaluate(()=>{
      const rink=document.getElementById('canvas'), r=rink.getBoundingClientRect();
      rink.setPointerCapture=()=>{throw new DOMException('No capture','NotFoundError');};
      const event=(type,x,y)=>rink.dispatchEvent(new PointerEvent(type,{
        pointerId:41,pointerType:'touch',isPrimary:true,button:0,
        clientX:r.left+r.width*x,clientY:r.top+r.height*y,bubbles:true,cancelable:true
      }));
      event('pointerdown',.36,.71);
      event('pointerup',.76,.86);
    });
    await frame(page,240);
    const release=await page.evaluate(()=>window.sent.at(-1));
    assert.equal(release.action,'hockey_control');
    assert.ok(Math.abs(release.x-.76)<.01 && Math.abs(release.y-.86)<.01,
      'fast touch sends its precise final location despite rejected capture');
    await frame(page,280);
    const pendingVisual=await sample(page,.76,.86);
    assert.ok(pendingVisual[0]>200 && pendingVisual[0]>pendingVisual[1]+15,
      'released touch stays where aimed until host echo, rather than snapping backward');

    await open(page,'retro_road');
    const road={action:'road_state',playerX:.65,remoteX:.35,score:100,
      distance:156,day:2,passed:19,weather:0,running:true,cars:[]};
    await state(page,{...road,score:190});
    await state(page,{...road,action:'road_start'});
    await frame(page,500);
    assert.equal((await page.locator('#hud b').allTextContents()).join(','),'100,2,190');
    assert.equal(await page.locator('progress').evaluate(e=>e.value),19);
    assert.ok(matches(await sample(page,.05,.01),'#53b9db',12),'native sunny sky');
    const nativeCar=await sample(page,.35,.771);
    assert.ok(nativeCar[0]>nativeCar[2]+30,'amber solid car roof on guest lane');
    const remote=await sample(page,.65,.771);
    assert.ok(remote[2]>remote[0]+44,'blue solid car roof on host lane');
    for (const [weather,sky] of [[1,'#674d91'],[2,'#111f36'],[3,'#a9bec6'],[4,'#adc8d9'],[5,'#566c82']]) {
      await state(page,{...road,weather});
      await frame(page,500+weather*120);
      assert.ok(matches(await sample(page,.05,.01),sky,18),`native weather palette ${weather}`);
    }
    await page.getByRole('button',{name:'← يسار'}).click();
    const steering=await page.evaluate(()=>window.sent.at(-1));
    assert.equal(steering.action,'road_control');
    assert.ok(Math.abs(steering.x-(.35-.034*1.22))<.002,'steering uses host weather');
    await page.waitForTimeout(70);
    await page.evaluate(() => {
      const track=document.getElementById('canvas'), r=track.getBoundingClientRect();
      for (const type of ['pointerdown','pointerup']) {
        track.dispatchEvent(new PointerEvent(type,{
          pointerId:42,pointerType:'touch',isPrimary:true,button:0,
          clientX:r.left+r.width*.78,clientY:r.top+r.height*.78,bubbles:true,cancelable:true
        }));
      }
    });
    await page.evaluate(()=>window.renderFrame(performance.now()+150));
    const confirmedRoof=await sample(page,.35,.771);
    assert.ok(confirmedRoof[0]>confirmedRoof[2]+30,
      'guest mesh remains at host-confirmed position while aiming across lanes');
    const hint=await sample(page,.78,.847);
    assert.ok(hint[0]>hint[2]+35,'small amber target cue distinguishes input from car position');
    await state(page,{...road,remoteX:.78,weather:5});
    await page.evaluate(()=>window.renderFrame(performance.now()+150));
    const movedRoof=await sample(page,.78,.771);
    assert.ok(movedRoof[0]>movedRoof[2]+30,'authoritative update moves the guest mesh: '+movedRoof);
    await page.waitForTimeout(70);
    const beforeCancel = await page.evaluate(()=>{
      const track=document.getElementById('canvas'), r=track.getBoundingClientRect();
      const event=(type,x)=>track.dispatchEvent(new PointerEvent(type,{
        pointerId:41,pointerType:'touch',isPrimary:true,button:0,
        clientX:r.left+r.width*x,clientY:r.top+r.height*.78,bubbles:true,cancelable:true
      }));
      const start=window.sent.length;
      event('pointerdown',.35);
      event('pointermove',.8);
      event('pointercancel',.8);
      return start;
    });
    await page.waitForTimeout(90);
    const afterCancel=await page.evaluate(i=>window.sent.slice(i),beforeCancel);
    assert.equal(afterCancel.length,1,'an iOS-cancelled road gesture never emits its queued steering step');
    assert.ok(Math.abs(afterCancel[0].x-.35)<.01);
    await state(page,{...road,running:false,gameOver:true,resultText:'فاز اللاعب الآخر'});
    assert.ok(await page.getByText('فزت بالسباق',{exact:true}).isVisible());
    await page.getByRole('button',{name:'إعادة السباق'}).click();
    assert.deepEqual(await page.evaluate(()=>window.sent.at(-1)),{action:'road_start_request'});
    assert.equal(await page.getByRole('button',{name:'بانتظار المضيف…'}).isDisabled(),true);
    assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true);
    assert.deepEqual(errors,[]);
    console.log(`Driving guest parity passed in ${browserName}: rink/net/trail/touch; all six road palettes, both meshes, HUD/steering/replay.`);
  } finally { await browser.close(); }
}
main().catch(error=>{console.error(error);process.exitCode=1;});
