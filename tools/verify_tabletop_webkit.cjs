// Run with Playwright available on NODE_PATH and its WebKit browser installed.
const {webkit,chromium} = require('playwright');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const read = path => fs.readFileSync(path,'utf8');
const script = path => read(path).match(/r'''([\s\S]*?)''';/)[1];
const shell = read('lib/core/network/arcade_browser_page.dart').match(/<style>[\s\S]*?<\/style>/)[0];

const cases = {
  chess: {
    state:{action:'browser_chess_state',board:'....K'+'.'.repeat(47)+'p'+'.'.repeat(11),
      turn:'black',message:'دورك',moveCount:0,legal:Array.from({length:64},(_,i)=>i===52?[44]:[]),last:null},
    check:async (page, update) => {
      assert.equal(await page.locator('button[data-square="63"]').evaluate(el=>getComputedStyle(el).backgroundColor),'rgb(234, 223, 195)');
      assert.equal(await page.locator('.chess-piece path').count(),2);
      assert.equal(await page.locator('.chess-coordinate').count(),16);
      await page.locator('[data-square="52"]').click();
      assert.equal(await page.locator('[data-square="44"] .chess-target').count(),1);
      await page.locator('[data-square="44"]').click();
      assert.deepEqual(await page.evaluate(()=>moves.at(-1)),{action:'chess_move',from:52,to:44});
      await update({...cases.chess.state,checked:true,moveCount:1,last:[52,44]});
      assert.equal(await page.locator('[data-square="44"]').evaluate(el=>getComputedStyle(el).backgroundColor),'rgb(153, 165, 100)');
    }
  },
  domino: {
    state:{action:'browser_domino_state',revision:1,board:Array.from({length:12},(_,i)=>[i%7,(i+1)%7]),
      rack:[{left:1,right:2,playable:true},{left:3,right:4,playable:false}],guestTurn:true,stockCount:4,
      guestScore:11,hostScore:9,round:1,hostCount:5},
    check:async page => {
      assert.equal(await page.locator('.dm-chain li').count(),12);
      assert.ok(await page.locator('.dm-chain li.dm-vertical').count());
      assert.equal(await page.locator('button.dm-tile').first().evaluate(el=>el.offsetHeight),78);
      assert.equal(await page.locator('button.dm-tile:disabled').count(),1);
      await page.locator('button.dm-tile').first().click();
      assert.deepEqual(await page.evaluate(()=>moves.at(-1)),{game:'domino',action:'browser_domino_play',revision:1,left:1,right:2});
    }
  },
  cards: {
    state:{action:'browser_cards_state',revision:1,guestTurn:true,guestScore:4,opponentScore:7,opponentCount:4,
      hand:[{rank:'10',suit:'♥'}],table:[{rank:'K',suit:'♣'}],lastCapture:{rank:'A',suit:'♦'},
      opponentHand:[{rank:'9',suit:'♠'}]},
    check:async (page, update) => {
      assert.equal(await page.locator('.sarraqa-backs span').count(),4);
      assert.equal(await page.locator('.sarraqa-backs span[data-card],.sarraqa-backs svg').count(),0);
      assert.equal(await page.locator('.sarraqa-hand .sarraqa-corner').count(),2);
      assert.equal(await page.locator('.sarraqa-hand .sarraqa-main .sarraqa-suit path').count(),1);
      assert.equal(await page.locator('.sarraqa-card').count(),3); // no private opponent cards rendered
      assert.equal(await page.locator('.sarraqa-last .sarraqa-card').getAttribute('aria-label'),'آس ألماس');
      await update({...cases.cards.state, hand:[{rank:'9',suit:'♠'}],opponentCount:1});
      assert.equal(await page.locator('.sarraqa-backs span').count(),1);
      assert.equal(await page.locator('.sarraqa-hand button').getAttribute('aria-label'),'العب 9 بستوني');
      assert.equal(await page.locator('.sarraqa-last .sarraqa-card').getAttribute('aria-label'),'آس ألماس');
      await update(cases.cards.state);
      await page.locator('.sarraqa-hand button').click();
      assert.deepEqual(await page.evaluate(()=>moves.at(-1)),{action:'browser_cards_play',rank:'10',suit:'♥',revision:1});
    }
  },
  hand51: {
    state:{action:'hand51_state',revision:1,turnMine:true,drew:true,round:1,stockCount:22,hand:[52,0,14,9],
      discard:26,melds:[[1,2,3]],opening:[[35,36,37]],openingPoints:22,opponentCount:14,
      opponentHand:[21,22]},
    check:async (page, update) => {
      assert.equal(await page.locator('.h51-backs span').count(),14);
      assert.equal(await page.locator('.h51-backs svg,.h51-backs [data-h51-key]').count(),0);
      assert.equal(await page.locator('.h51-grid .h51-card').count(),4);
      assert.equal(await page.locator('[data-h51-key="card-52"] .h51-corner').count(),2);
      assert.equal(await page.locator('[data-h51-key="card-52"] .h51-main-suit path').count(),1);
      const publicDiscard=page.locator('.h51-public-discard .h51-card');
      assert.equal(await publicDiscard.getAttribute('aria-label'),'آس الألماس');
      await update({...cases.hand51.state,hand:[21,22],opponentCount:7,opening:[],openingPoints:0});
      assert.equal(await page.locator('.h51-grid [data-h51-key="card-52"]').count(),0);
      assert.equal(await page.locator('.h51-backs span').count(),7);
      assert.equal(await publicDiscard.getAttribute('aria-label'),'آس الألماس');
      assert.equal(await page.locator('.h51-chips .h51-card').count(),3); // only public meld remains
      await update(cases.hand51.state);
      await page.locator('[data-h51-key="card-52"]').click();
      assert.equal(await page.locator('[data-h51-key="card-52"]').getAttribute('aria-pressed'),'true');
      assert.equal(await page.locator('[data-h51-key="card-52"]').evaluate(el=>getComputedStyle(el).borderTopColor),'rgb(255, 209, 102)');
    }
  }
};

(async()=>{
  const browser = process.env.TABLETOP_CHROMIUM ? await chromium.launch({executablePath:process.env.TABLETOP_CHROMIUM}) : await webkit.launch();
  try {
    for (const [game,fixture] of Object.entries(cases)) {
      for (const viewport of [{width:320,height:700},{width:390,height:844},{width:844,height:390}]) {
        const page = await browser.newPage({viewport,hasTouch:true,isMobile:true});
        const errors=[];
        page.on('pageerror', error=>errors.push(error.message));
        await page.setContent('<html lang="ar" dir="rtl"><head><meta name="viewport" content="width=device-width,initial-scale=1">'+shell+
          '</head><body><main><section id="play"><div id="hud"></div><p id="status"></p><canvas id="arena"></canvas><div id="controls"></div></section></main></body></html>');
        if (['cards','hand51'].includes(game) && fs.existsSync('lib/games/cards/card_suit_browser_art.dart'))
          await page.addScriptTag({content:script('lib/games/cards/card_suit_browser_art.dart')});
        await page.addScriptTag({content:script('lib/games/'+game+'/'+game+'_browser.dart')});
        await page.evaluate(()=>{
          const find = id=>document.getElementById(id);
          window.moves=[];
          window.game=window.mountArcade({canvas:find('arena'),hud:find('hud'),status:find('status'),controls:find('controls'),
            send:msg=>{moves.push(msg);return true;},tone:()=>{}});
          game.connection(true,true);
        });
        const update = data => page.evaluate(data=>game.state(data),data);
        await update(fixture.state);
        await fixture.check(page,update);
        assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
        assert.deepEqual(errors,[]);
        console.log(game+' '+viewport.width+'x'+viewport.height+' passed');
        if (process.env.TABLETOP_SCREENSHOTS) await page.screenshot({path:process.env.TABLETOP_SCREENSHOTS+'/'+game+'-'+viewport.width+'.png',fullPage:true});
        await page.close();
      }
    }
  } finally { await browser.close(); }
})().catch(error=>{console.error(error);process.exitCode=1;});
