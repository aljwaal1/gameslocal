# Run from the repository root with Playwright WebKit installed.
import subprocess, tempfile, pathlib, os
base=pathlib.Path.cwd()
files={'xo':'xo/xo_iphone_bridge.dart','checkers':'checkers/checkers_iphone_web.dart','beard':'line_games/line_games.dart','dots':'line_games/line_games.dart'}
common="""<script>class FakeSocket{constructor(){window.sock=this;this.sent=[]}send(value){this.sent.push(JSON.parse(value))}}window.WebSocket=FakeSocket;</script>"""
test=r"""<script>
document.getElementById('name').value='ضيف';document.getElementById('joinBtn').click();sock.onopen();sock.onmessage({data:JSON.stringify({type:'joined',id:'guest'})});
const send=state=>sock.onmessage({data:JSON.stringify({type:'state',...state})});
const assert=(x,msg)=>{if(!x)throw Error(msg)};
const click=(x,y)=>{const c=document.querySelector('canvas'),r=c.getBoundingClientRect();c.dispatchEvent(new MouseEvent('click',{clientX:r.left+x*r.width/700,clientY:r.top+y*r.height/700}));};
const playerData=[{id:'host',name:'مضيف طويل الاسم نسبيًا',score:1,color:'#e63946'},{id:'guest',name:'ضيف',score:0,color:'#277da1'}];
try {
caseCode
const game=document.querySelector('#game'), r=game.getBoundingClientRect();
assert(r.right<=innerWidth+1 && r.bottom<=innerHeight+1 && r.top>=-1 && r.left>=-1,'view fits');
document.body.dataset.result='PASS';
}catch(e){document.body.dataset.result='FAIL '+e.message;}
</script>"""
cases={
'xo':"""send({seat:true,canReset:false,turnId:'guest',cells:['X','','','','','','','','']});assert(document.querySelector('#reset').disabled,'reset disabled mid-round');assert(document.querySelector('.pill[data-mark="O"].active'),'active O');document.querySelector('.cell[data-i="1"]').click();assert(sock.sent.at(-1).index===1,'unmodified move index');send({seat:true,canReset:true,turnId:'guest',finished:true,cells:['X','','','X','','','X','',''],xWins:2});assert(document.querySelector('.win-line:not([hidden])'),'visible win line');assert(getComputedStyle(document.querySelector('.board')).direction==='rtl','RTL board');assert(document.querySelector('#xScore').textContent==='2','score');assert(!document.querySelector('#reset').disabled,'finished seated reset');send({seat:false,canReset:false,finished:true,cells:[]});assert(document.querySelector('#reset').disabled,'spectator reset disabled');""",
'checkers':"""const board=Array.from({length:8},()=>Array(8).fill('empty'));board[2][0]='blackKing';send({seat:true,canPlay:true,redTurn:false,board,blackCount:1,sources:['2,0'],selected:'2,0',targets:['3,1']});assert(document.querySelector('.piece.king'),'king');assert(document.querySelector('.target').getAttribute('aria-label').includes('نقلة متاحة'),'target label');assert(document.querySelector('#black').classList.contains('active'),'active black');document.querySelector('.target').click();assert(sock.sent.at(-1).row===3&&sock.sent.at(-1).col===1,'original light-square tap coordinates');send({seat:false,canPlay:false,redTurn:false,board,blackCount:1});assert([...document.querySelectorAll('.sq')].every(square=>square.disabled),'spectator board disabled');""",
'beard':"""const points=[];for(let r=0;r<8;r++){for(let c=0;c<=r;c++)points.push({x:350-r*38+c*76,y:65+r*78});}send({points,players:playerData,turnId:'guest',lines:[]});assert(document.querySelector('.beard .pill.active'),'active score');assert(beardGuides(points).length===21,'21 guides over three axes');assert([...ctx.getImageData(350,105,1,1).data].join()!=='0,0,0,0','native frame drawn');click(350,65);assert(sock.sent.at(-1).index===0,'unchanged point index');send({interrupted:true,message:'انقطاع',points,players:playerData,turnId:'guest'});assert(document.querySelector('#status').textContent==='انقطاع','interruption shown');const before=sock.sent.length;click(310,143);assert(sock.sent.length===before,'interruption disables move');""",
'dots':"""const points=[{x:100,y:100},{x:250,y:100},{x:100,y:250},{x:250,y:250}];send({points,players:playerData,turnId:'guest',edges:[{a:0,b:1},{a:0,b:2,ownerId:'host'}],boxes:[{points:[0,1,2,3],ownerId:'host'}]});assert(document.querySelector('.dots .pill.active'),'active score');assert([...ctx.getImageData(174,180,1,1).data].join()!=='255,255,255,255','native fill');click(175,100);assert(sock.sent.at(-1).index===0,'unchanged edge index');send({interrupted:true,message:'انقطاع',points,players:playerData,turnId:'guest',edges:[{a:0,b:1}]});assert(document.querySelector('#status').textContent==='انقطاع','interruption shown');const before=sock.sent.length;click(175,100);assert(sock.sent.length===before,'interruption disables move');"""
}
import re
import subprocess
from playwright.sync_api import sync_playwright
with sync_playwright() as pw, tempfile.TemporaryDirectory() as p:
 browser=pw.webkit.launch()
 bad=False
 for key,file in files.items():
  f=(base/'lib/games'/file).read_text()
  html='<!doctype html>'+f.split('<!doctype html>',1)[1].split('</html>',1)[0]+'</html>'
  html=subprocess.run(['node','tools/browser_guest_audio_fixtures.cjs'],input=html,text=True,capture_output=True,check=True).stdout
  if key!='checkers': html=html.replace(chr(92)+'${','${')
  if key in ('dots','beard'):
   kind='sheikhBeard' if key=='beard' else 'dotsBoxes'
   html=html.replace('$title',kind).replace('$gameName',kind).replace('$skin',key)
  html=html.replace('</head>',common+'</head>').replace('</body>',test.replace('caseCode',cases[key])+'</body>')
  for width,height in ((320,568),(390,700),(740,390)):
   page=browser.new_page(viewport={'width':width,'height':height},is_mobile=True,has_touch=True)
   page.on('pageerror',lambda e:print('PAGE ERROR:',e))
   page.set_content(html)
   result=page.locator('body').get_attribute('data-result')
   print(key,width,height,result)
   bad |= result!='PASS'
   if width==390 and os.environ.get('CAPTURE_DIR'):
    page.screenshot(path=os.path.join(os.environ['CAPTURE_DIR'],f'grids-{key}.png'))
   page.close()
 if bad: raise SystemExit(1)
