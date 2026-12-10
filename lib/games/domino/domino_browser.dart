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
.dm-scores div{padding:8px 3px;border-radius:10px;background:#172d43;color:#e2f0ff;font-size:.78rem}
.dm-scores strong{display:block;color:#84ffda;font-size:1.15rem;font-variant-numeric:tabular-nums}
.dm-board{background:radial-gradient(ellipse at center,#146358,#073c37);border:1px solid #539c80;border-radius:14px;padding:11px 8px;min-width:0}
.dm-board-label{color:#def6dd;font-weight:800;font-size:.82rem;margin:0 0 6px;text-align:center}
.dm-chain,.dm-rack{display:flex;flex-wrap:wrap;justify-content:center;align-items:center;gap:5px;direction:ltr}
.dm-chain{margin:0;padding:0;list-style:none;min-height:32px;color:#e1f6ed;font-size:.82rem}
.dm-rack{padding:6px 0 8px}
.dm-tile,.dm-rack button.dm-tile{background:#fff2cf;color:#162526;border:1px solid #c2ab7b;box-shadow:0 2px 0 #ad915d;display:inline-grid;grid-template-columns:1fr 1fr;align-items:center;padding:2px;min-width:0;margin:0;border-radius:6px;direction:ltr}
.dm-chain .dm-tile{width:39px;height:24px;min-height:0}
.dm-chain .dm-tile:first-child,.dm-chain .dm-tile:last-child{outline:1px solid #92ffbc;outline-offset:1px}
.dm-rack button.dm-tile{width:62px;height:46px;padding:3px}
.dm-rack button.dm-tile:not(:disabled){border:2px solid #88ffbd;background:#fff8e2;box-shadow:0 2px 0 #539976}
.dm-rack button.dm-tile:disabled{opacity:.64}
.dm-tile svg{display:block;width:100%;max-height:100%;fill:currentColor}
.dm-tile svg + svg{border-left:1px solid #756540}
.dm-actions{display:flex;flex-wrap:wrap;gap:6px}
.dm-actions button{flex:1;min-width:92px}
.dm-actions button + button{background:#baddff;color:#142e50}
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
  board.append(boardLabel,chain);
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
    svg.setAttribute('viewBox','0 0 30 34');
    svg.setAttribute('aria-hidden','true');
    for (const i of pips[count]) {
      const dot = document.createElementNS(svgNs,'circle');
      dot.setAttribute('cx',String(7+(i%3)*8));
      dot.setAttribute('cy',String(8+Math.floor(i/3)*9));
      dot.setAttribute('r','2.55');
      svg.appendChild(dot);
    }
    return svg;
  };
  const tile = (tag,l,r) => {
    const el = node(tag,'dm-tile');
    el.setAttribute('aria-label',l+' و'+r);
    el.append(spots(l),spots(r));
    return el;
  };
  let saved = null, active = false, pending = false, pendingTimer = 0, handshake = 0;
  const validPip = n => Number.isInteger(n) && n >= 0 && n < 7;
  const request = () => send({game:'domino',action:'browser_domino_ready'});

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
    chain.replaceChildren(...data.board.map(pair => tile('li',pair[0],pair[1])));
    rack.replaceChildren(...data.rack.map(piece => {
      const button = tile('button',piece.left,piece.right);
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
