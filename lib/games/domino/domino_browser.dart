const String dominoBrowserScript = r'''
window.mountArcade = ({canvas,hud,controls,status,send,tone}) => {
  canvas.hidden = true;
  status.setAttribute('role','status');
  hud.className = 'dm-hud';
  controls.className = 'dm-controls';
  const css = document.createElement('style');
  css.textContent = `
.dm-hud,.dm-controls{display:grid;gap:8px;min-width:0}
.dm-scores{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:5px;text-align:center}
.dm-scores div{padding:8px 3px;border-radius:12px;background:#18372e;border:1px solid #ffffff20;color:#eef7f3;font-size:.78rem}
.dm-scores strong{display:block;color:#ffe0a3;font-size:1.15rem;font-variant-numeric:tabular-nums}
.dm-board{background:linear-gradient(135deg,#507267,#203a31,#567e70);border-radius:28px;padding:7px;min-width:0;box-shadow:0 8px 20px #0009}
.dm-felt{background:linear-gradient(to bottom left,var(--felt-start,#004d3a),var(--felt-end,#08745a));border:1.5px solid #32d6a055;border-radius:22px;overflow:hidden}
.dm-board-label{color:#ffe0a3;font-weight:800;font-size:.82rem;margin:0;padding:7px 4px;text-align:center}
.dm-chain{position:relative;direction:ltr;margin:0;padding:0;list-style:none;height:clamp(180px,35vh,260px);
  color:#eef7f3;font-size:.9rem}
.dm-chain:empty{display:none}
.dm-rack{background:#132a23;border-top:1px solid #4a796955;border-radius:8px;padding:8px;
  display:flex;align-items:center;gap:5px;overflow-x:auto;min-width:0}
.dm-tile,.dm-rack button.dm-tile{background:linear-gradient(135deg,#fffcf2,#e2e9dd);color:#102824;
  border:1.1px solid #8e9a94;box-shadow:0 3px 5px #0006;display:grid;grid-template-columns:1fr 1fr;
  grid-template-rows:1fr;align-items:center;padding:0;min-width:0;min-height:0;margin:0;border-radius:7px;direction:ltr}
.dm-chain .dm-tile{position:absolute}
.dm-tile.dm-vertical,.dm-rack button.dm-tile{grid-template-columns:1fr;grid-template-rows:1fr 1fr}
.dm-rack button.dm-tile{flex:0 0 45px;height:78px;border-radius:10px}
.dm-rack button.dm-tile:not(:disabled){border:2.3px solid #38d9a9;box-shadow:0 3px 10px #00d6a055;transform:translateY(-3px)}
.dm-rack button.dm-tile:disabled{opacity:.76}
.dm-tile svg{display:block;width:100%;height:100%;min-height:0;fill:currentColor}
.dm-tile svg + svg{border-left:1.2px solid #81958d}
.dm-tile.dm-vertical svg + svg{border-left:0;border-top:1.2px solid #81958d}
.dm-actions{display:flex;flex-wrap:wrap;gap:6px}
.dm-actions button{flex:1;min-width:92px;background:#0e6f55;color:#fff}
.dm-actions button + button{background:none;color:#ffd98b;border:1px solid #ffd98b66}
#status:empty{display:none}
`;
  document.head.appendChild(css);

  const node = (tag,cls,value) => {
    const el = document.createElement(tag);
    if (cls) el.className = cls;
    if (value != null) el.textContent = value;
    return el;
  };
  const scores = node('div','dm-scores');
  const stat = label => {
    const box = node('div',null,label), value = node('strong',null,'—');
    box.appendChild(value); scores.appendChild(box);
    return value;
  };
  const guestScore = stat('نقاطك'), hostScore = stat('نقاط المضيف'), round = stat('الجولة');
  const board = node('section','dm-board');
  const boardLabel = node('p','dm-board-label');
  const chain = node('ol','dm-chain');
  chain.setAttribute('aria-label','سلسلة قطع الدومينو');
  const felt = node('div','dm-felt');
  felt.append(boardLabel,chain);
  board.append(felt);
  hud.append(scores,board);

  const rackLabel = node('p','dm-board-label','قطعك');
  const rack = node('div','dm-rack');
  rack.setAttribute('role','group');
  rack.setAttribute('aria-label','قطعك');
  const actions = node('div','dm-actions');
  const draw = node('button',null,'سحب قطعة'), pass = node('button',null,'تمرير الدور');
  draw.type = pass.type = 'button';
  actions.append(draw,pass);
  controls.append(rackLabel,rack,actions);
  const pips = [[],[4],[0,8],[0,4,8],[0,2,6,8],[0,2,4,6,8],[0,2,3,5,6,8]];
  const svgNs = 'http://www.w3.org/2000/svg';
  const spots = count => {
    const svg = document.createElementNS(svgNs,'svg');
    svg.setAttribute('viewBox','0 0 100 100');
    svg.setAttribute('aria-hidden','true');
    for (const i of pips[count]) {
      const dot = document.createElementNS(svgNs,'circle');
      dot.setAttribute('cx',String(27+(i%3)*23));
      dot.setAttribute('cy',String(27+Math.floor(i/3)*23));
      dot.setAttribute('r','8.8');
      svg.appendChild(dot);
    }
    return svg;
  };
  const tile = (tag,l,r,vertical=false) => {
    const el = node(tag,vertical?'dm-tile dm-vertical':'dm-tile');
    el.setAttribute('aria-label',l+' و'+r);
    el.append(spots(l),spots(r));
    return el;
  };
  // Port the native GeometricDominoChain presentation; this never alters the board snapshot.
  function layoutChain(pairs, width, height) {
    let layout;
    for (let multiplier=1; ; multiplier*=.88) {
      let x=0, y=0, direction=1;
      let left=Infinity,right=-Infinity,top=Infinity,bottom=-Infinity;
      const span=Math.max(100,width-20);
      const pieces=pairs.map(([l,r],i) => {
        const scale=multiplier*(pairs.length<=3?1:Math.max(.76,1-Math.min(i,pairs.length-1-i)*.055));
        const long=54*scale, short=29*scale;
        const vertical=i>0 && (direction>0?span-x:x)<long;
        const cx=vertical?x:x+direction*long/2;
        const cy=vertical?y+long/2:y;
        const w=vertical?short:long, h=vertical?long:short;
        const flip=!vertical&&direction<0;
        if (vertical) {y+=long;direction*=-1;} else x+=direction*long;
        left=Math.min(left,cx-w/2); right=Math.max(right,cx+w/2);
        top=Math.min(top,cy-h/2); bottom=Math.max(bottom,cy+h/2);
        return {l:flip?r:l,r:flip?l:r,vertical,x:cx-w/2,y:cy-h/2,w,h};
      });
      layout={pieces,dx:(width-right+left)/2-left,dy:(height-bottom+top)/2-top};
      if ((right-left<=width-12 && bottom-top<=height-12) || multiplier<=.22) return layout;
    }
  }
  function renderChain() {
    const pairs=saved ? saved.board : [];
    if (!pairs.length) {chain.replaceChildren();return;}
    // The chain may be empty from the previous turn; read the felt's inner width.
    const width=felt.clientWidth;
    const height=Math.max(180,Math.min(innerHeight*.35,260));
    const {pieces,dx,dy}=layoutChain(pairs,width,height);
    chain.replaceChildren(...pieces.map(piece => {
      const el=tile('li',piece.l,piece.r,piece.vertical);
      Object.assign(el.style,{left:(piece.x+dx)+'px',top:(piece.y+dy)+'px',
        width:piece.w+'px',height:piece.h+'px'});
      return el;
    }));
  }
  let saved = null, active = false, pending = false, pendingTimer = 0, handshake = 0;
  const validPip = n => Number.isInteger(n) && n >= 0 && n < 7;
  const request = () => send({game:'domino',action:'browser_domino_ready'});
  window.addEventListener('resize',renderChain);

  function play(action,values) {
    if (!active || !saved || !saved.guestTurn || pending) return;
    if (!send(Object.assign({game:'domino',action:'browser_domino_'+action,revision:saved.revision},values))) return;
    pending = true;
    clearTimeout(pendingTimer);
    pendingTimer = setTimeout(() => {
      pending = false;
      request();
      render();
    }, 1250);
    render();
  }

  function render() {
    const data = saved;
    const colors = data?.felt;
    const palette = Array.isArray(colors) && colors.length === 2 &&
      colors.every(c => typeof c === 'string' && /^#[0-9a-f]{6}$/i.test(c))
      ? colors : ['#004d3a','#08745a'];
    felt.style.setProperty('--felt-start', palette[0]);
    felt.style.setProperty('--felt-end', palette[1]);
    if (!data) {
      status.textContent = active ? 'جارٍ تحميل الجولة…' : 'بانتظار المضيف لبدء الجولة.';
      draw.disabled = pass.disabled = true;
      guestScore.textContent = hostScore.textContent = round.textContent = '—';
      chain.replaceChildren(); rack.replaceChildren();
      boardLabel.textContent = 'طاولة الدومينو';
      return;
    }
    const canAct = active && data.guestTurn && !data.finished && !pending;
    guestScore.textContent = data.guestScore;
    hostScore.textContent = data.hostScore;
    round.textContent = data.round;
    boardLabel.textContent = data.board.length
      ? 'الطرفان: '+data.board[0][0]+' و'+data.board[data.board.length-1][1]
      : 'الطاولة فارغة. ابدأ بأي قطعة من قطعك.';
    renderChain();
    rack.replaceChildren(...data.rack.map(piece => {
      const button = tile('button',piece.left,piece.right,true);
      button.type = 'button';
      button.disabled = !(canAct && piece.playable);
      button.addEventListener('click',() => play('play',{left:piece.left,right:piece.right}));
      return button;
    }));
    draw.textContent = 'سحب قطعة ('+data.stockCount+')';
    draw.disabled = !(canAct && data.canDraw);
    pass.disabled = !(canAct && data.canPass);
    const count = 'قطع المضيف: '+data.hostCount;
    if (data.finished) {
      const result = data.outcome === 'tie' ? 'تعادلٌ في الجولة.'
        : data.outcome === 'win' ? 'فزت بالجولة: '+data.points+' نقطة.'
        : 'فاز المضيف بالجولة: '+data.points+' نقطة.';
      status.textContent = (data.blocked ? 'أُغلقت الطاولة. ' : '')+result+' بانتظار الجولة التالية.';
    } else {
      const turn = !active ? 'بانتظار الاتصال.' : pending ? 'جارٍ تأكيد الحركة…'
        : !data.guestTurn ? 'دور المضيف.'
        : data.rack.some(piece => piece.playable) ? 'دورك: اختر قطعة مضيئة.'
        : data.canDraw ? 'دورك: اسحب قطعة.' : 'دورك: مرّر الدور.';
      status.textContent = turn+' '+count;
    }
  }

  draw.addEventListener('click',() => play('draw'));
  pass.addEventListener('click',() => play('pass'));
  render();

  return {
    state(data) {
      if (!active || !data || data.action !== 'browser_domino_state' ||
          !Number.isSafeInteger(data.revision) || data.revision < 1 ||
          (saved && data.revision < saved.revision) ||
          !Array.isArray(data.board) || data.board.length > 28 ||
          !Array.isArray(data.rack) || data.rack.length > 21 ||
          !data.board.every(pair => Array.isArray(pair) && pair.length === 2 && pair.every(validPip)) ||
          !data.rack.every(piece => piece && validPip(piece.left) && validPip(piece.right))) return;
      clearInterval(handshake);
      clearTimeout(pendingTimer);
      pending = false;
      if (saved && data.revision > saved.revision) {
        if (data.finished && !saved.finished) tone(data.outcome === 'win' ? 659 : 330,.19,.08,'triangle');
        else if (data.board.length > saved.board.length) tone(280,.07,.07,'triangle');
        else if (data.stockCount < saved.stockCount) tone(205,.07,.04,'triangle');
      }
      saved = data;
      render();
    },
    connection(connected,started) {
      active = connected && started;
      clearInterval(handshake);
      clearTimeout(pendingTimer);
      pending = false;
      if (!active) saved = null;
      if (active && !saved) {
        request();
        handshake = setInterval(request, 1100);
      }
      render();
    }
  };
};
''';
