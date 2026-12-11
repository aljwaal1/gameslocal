"""Replay public table views in a real browser, without reaching a network."""
import os
from pathlib import Path
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parent.parent

def checkers(page):
    source = (root / 'lib/games/checkers/checkers_iphone_web.dart').read_text()
    html = source.split("r'''", 1)[1].rsplit("'''", 1)[0]
    socket = """<script>window.WebSocket=class{constructor(){window.ws=this;}
        send(x){window.lastMessage=JSON.parse(x);}};</script>"""
    page.set_content(html.replace('</head>', socket + '</head>'))
    page.locator('#name').fill('ضيف')
    page.locator('#joinBtn').click()
    page.evaluate("""() => {
      window.push=data=>window.ws.onmessage({data:JSON.stringify(data)});
      push({type:'joined'});
      const board=Array.from({length:8},()=>Array(8).fill('empty'));
      board[2][1]='black';
      window.base={type:'state',board,redTurn:false,seat:true,canPlay:true,
        sources:['2,1'], forced:['2,1'], captureTargets:['4,3'], targets:['4,3'],
        selected:'2,1',tableColor:'#1e3a8a'};
      push(base);
    }""")
    palette = page.locator('.table').evaluate("e=>getComputedStyle(e).backgroundImage")
    assert '30, 58, 138' in palette, palette
    assert 'أسر إجباري' in page.locator('.sq.forced').get_attribute('aria-label')
    assert 'وجهة أسر' in page.locator('.sq.capture').get_attribute('aria-label')
    page.locator('.sq.capture').click()
    assert page.evaluate('lastMessage') == {'type': 'tap', 'row': 4, 'col': 3}
    page.evaluate("push({...base,tableColor:'url(https://invalid.example)'})")
    assert 'invalid.example' not in page.locator('.table').evaluate("e=>e.getAttribute('style')||''")
    assert '7, 59, 58' in page.locator('.table').evaluate("e=>getComputedStyle(e).backgroundImage")

def domino(page):
    source = (root / 'lib/games/domino/domino_browser.dart').read_text()
    page.set_content('<div id=hud></div><canvas id=field></canvas><div id=status></div><div id=controls></div>')
    page.add_script_tag(content=source.split("r'''", 1)[1].rsplit("'''", 1)[0])
    page.evaluate("""() => {
      window.dm=mountArcade({canvas:field,hud,controls,status:document.querySelector('#status'),
        send:()=>true,tone(){}});
      dm.connection(true,true);
      window.base={action:'browser_domino_state',revision:1,board:[[1,2]],
        rack:[{left:2,right:4,playable:true}],hostCount:7,stockCount:14,
        guestScore:0,hostScore:0,round:1,guestTurn:true,
        felt:['#083a66','#0d6fa6']};
      dm.state(base);
    }""")
    palette = page.locator('.dm-felt').evaluate("e=>getComputedStyle(e).backgroundImage")
    assert '8, 58, 102' in palette and '13, 111, 166' in palette, palette
    assert page.locator('.dm-rack button').count() == 1
    page.evaluate("dm.state({...base,revision:2,felt:['#4f2f17','#79502a']})")
    assert '79, 47, 23' in page.locator('.dm-felt').evaluate("e=>getComputedStyle(e).backgroundImage")
    page.evaluate("dm.state({...base,revision:3,felt:['#fff','url(https://invalid.example)']})")
    assert '0, 77, 58' in page.locator('.dm-felt').evaluate("e=>getComputedStyle(e).backgroundImage")

if __name__ == '__main__':
    with sync_playwright() as p:
        engine = getattr(p, os.getenv('BROWSER', 'webkit'))
        path = os.getenv('BROWSER_PATH')
        browser = engine.launch(**({'executable_path': path} if path else {}))
        for width,height in [(320,568),(390,730),(844,390)]:
            for run in [checkers,domino]:
                page = browser.new_page(viewport={'width':width,'height':height})
                errors = []
                page.on('pageerror', lambda e: errors.append(str(e)))
                run(page)
                assert not errors, errors
                page.close()
                print(f'{run.__name__} {width}×{height}: passed')
        browser.close()
