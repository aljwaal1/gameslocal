// Run from the repository root with Playwright WebKit installed. Pass 'chromium' for Chromium.
const fs=require('fs'); const assert=require('assert/strict'); const {chromium,webkit,devices}=require('playwright');
const dir=process.cwd();
const jsFrom=(p)=>fs.readFileSync(dir+'/'+p,'utf8');
const {hydrateAudio}=require('./browser_guest_audio_fixtures.cjs');
const template=hydrateAudio(jsFrom('lib/core/network/arcade_browser_page.dart').split("=> '''")[1].split("''';")[0]);
const engine=process.argv[2]==='chromium'?chromium:webkit;
const art=jsFrom('lib/games/fuel_plane/plane_aircraft_art.dart').split("r'''")[1].split("'''")[0];
const script='const planeVector = '+art+';\n'+jsFrom('lib/games/fuel_plane/fuel_plane_browser.dart').match(/r'''([\s\S]*?)''';/)[1];
const fixture={action:'plane_state',running:true,level:2,alive:true,remoteAlive:true,fuel:64,remoteFuel:48,score:913,remoteScore:613,planeX:.36,remoteX:.54,distance:1520,objects:[{type:0,x:.68,y:.37,size:.066},{type:1,x:.69,y:.26,size:.066},{type:2,x:.50,y:.1,size:.066}],bullets:[{x:.36,y:.57,remote:false},{x:.54,y:.57,remote:true}]};
(async()=>{const browser=await engine.launch(engine===chromium?{...(process.env.BROWSER_PATH ? {executablePath:process.env.BROWSER_PATH}:{}),args:['--no-sandbox','--disable-dev-shm-usage']}:{});
  for(const [w,h] of [[320,568],[393,730],[844,390]]){
    const page=await browser.newPage({...devices['iPhone 13'],viewport:{width:w,height:h},deviceScaleFactor:1});
    const errors=[];page.on('pageerror',e=>errors.push(String(e)));
    const shell=template.replaceAll('${game.title}','طائرة الوقود').replace('${game.instructions}','العب على نفس الشبكة دون إنترنت.').replace('${game.script}',script).replace('$_clientScript',`document.getElementById('join').hidden=true; document.getElementById('play').hidden=false; document.getElementById('connection').textContent='متصل بغرفة أندرويد'; window.commands=[]; const el=id=>document.getElementById(id); window.game=window.mountArcade({canvas:el('arena'),hud:el('hud'),controls:el('controls'),status:el('status'),send:x=>commands.push(x),tone:()=>{}}); game.connection(true,true); game.state(${JSON.stringify(fixture)});`);
    await page.setContent(shell);
    await page.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));
    assert.deepEqual(errors,[]);assert.ok(await page.locator('#arena').isVisible());
    const size=await page.evaluate(()=>{const a=document.querySelector('#arena');const c=a.getBoundingClientRect(),r=document.querySelector('input[type=range]').getBoundingClientRect(); return [innerWidth,document.documentElement.scrollWidth,c.width,c.height,r.bottom,...a.getContext('2d').getImageData(5,330,1,1).data];});
    assert.ok(size[1]<=w);assert.ok(size[2]>150);assert.ok(size[3]/size[2]>1.55);
    assert.ok(size[4]<=h,`steering obstruction ${size[4]} > ${h}`);
    
    assert.ok(size[5]>100 && size[5]>size[7]*1.4,'canyon cliff not rendered');
    await page.locator('input[type=range]').evaluate(el=>{el.value='.7';el.dispatchEvent(new Event('input'));});
    assert.deepEqual(await page.evaluate(()=>window.commands),[{action:'plane_control',x:.7}]);
    if (process.env.CAPTURE_DIR && w===393) await page.screenshot({path:process.env.CAPTURE_DIR+'/fuel-plane-'+engine.name()+'.png',fullPage:true});
    console.log(engine.name(),w,h,size.join(','),'steering verified');await page.close();
  }
  await browser.close();
})().catch(e=>{console.error(e);process.exit(1);});
