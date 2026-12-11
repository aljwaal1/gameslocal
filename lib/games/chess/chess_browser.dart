/// Safari guest for the native, host-authoritative chess board.
const String chessBrowserScript = r'''
'use strict';
window.mountArcade = function ({canvas, hud, controls, status, send, tone}) {
  // Flutter's ChessPieceView silhouettes, in the same 40×40 coordinates.
  const paths = {
    k:'M17 5 L17 2 L23 2 L23 5 L27 5 L27 9 L23 9 L23 12 C32 8 36 16 29 23 Q26 26 27 31 L13 31 Q14 26 11 23 C4 16 8 8 17 12 L17 9 L13 9 L13 5Z',
    q:'M7 12 L14 17 L13 8 L18 14 L20 5 L23 14 L28 8 L27 17 L33 12 L28 26 L28 31 L12 31 L12 26Z',
    r:'M8 8 L14 8 L14 13 L17 13 L17 8 L23 8 L23 13 L26 13 L26 8 L32 8 L32 17 L27 21 L28 31 L12 31 L13 21 L8 17Z',
    b:'M20 6 C27 10 31 16 27 21 Q23 26 28 31 L12 31 Q17 26 13 21 C9 16 13 10 20 6Z',
    n:'M12 31 Q12 25 20 20 L16 20 L10 24 L6 20 L13 11 L15 5 L20 9 C29 10 34 17 31 31Z',
    p:'M16 19 C8 15 12 6 20 6 C28 6 32 15 24 19 Q23 26 29 31 L11 31 Q17 26 16 19Z',
  };
  const svgNs = 'http://www.w3.org/2000/svg';
  const svgNode = (tag, attrs) => {
    const el = document.createElementNS(svgNs,tag);
    for (const [key,value] of Object.entries(attrs)) el.setAttribute(key,value);
    return el;
  };
  const pieceNode = (type, white, index) => {
    const piece = svgNode('svg',{class:'chess-piece',viewBox:'0 0 40 40','aria-hidden':'true'});
    const id = 'chess-piece-fill-'+index;
    const gradient = svgNode('linearGradient',{id,gradientUnits:'userSpaceOnUse',x1:6,y1:3,x2:34,y2:36});
    gradient.append(svgNode('stop',{offset:'0%','stop-color':white?'#fffef8':'#45536d'}),
      svgNode('stop',{offset:'100%','stop-color':white?'#ffe5ad':'#101727'}));
    const group = svgNode('g',{fill:'url(#'+id+')',stroke:white?'#26364a':'#cee1e3',
      'stroke-linejoin':'round','stroke-width':1.6});
    group.append(svgNode('path',{d:paths[type]}));
    if (type==='q') for (const [cx,cy] of [[7,11],[13,7],[20,4],[28,7],[33,11]])
      group.append(svgNode('circle',{cx,cy,r:1.5}));
    const stroke = white?'#675636':'#abc3cf';
    const accent = (x1,y1,x2,y2) => svgNode('line',{x1,y1,x2,y2,stroke,'stroke-width':1.35,'stroke-linecap':'round'});
    if (type==='b') group.append(accent(23,12,18,18));
    if (type==='n') group.append(accent(16,14,17.5,14));
    group.append(svgNode('rect',{x:7,y:29,width:26,height:6,rx:2}),accent(11,32,29,32));
    piece.append(gradient,group);
    return piece;
  };
  const mark = (className,text='') => {
    const node = document.createElement('span');
    node.className=className;
    node.setAttribute('aria-hidden','true');
    node.textContent=text;
    return node;
  };
  const css = document.createElement('style');
  css.textContent = `
    .chess-piece,.chess-coordinate,.chess-target{position:absolute;pointer-events:none}
    .chess-piece{inset:12%;width:76%;height:76%}
    .chess-coordinate{font-weight:900;font-size:clamp(8px,2.5vw,12px);line-height:1}
    .chess-rank{top:2px;left:2px}
    .chess-file{bottom:2px;right:2px}
    .chess-target{top:50%;left:50%;transform:translate(-50%,-50%);width:26%;height:26%;
      border-radius:50%;border:1.2px solid #174338;background:#95f9ce}
    .chess-target.chess-capture{width:93%;height:93%;border:2.3px solid #701b29;background:none}
    .chess-board button:focus-visible{outline-offset:-4px;z-index:1}
  `;
  document.head.append(css);
  const label = {k:'ملك',q:'وزير',r:'قلعة',b:'فيل',n:'حصان',p:'بيدق'};
  const board = document.createElement('div');
  const help = document.createElement('p');
  let current = null, online = false, started = false;
  let selected = -1, focused = 0, pending = null, request = null;
  canvas.hidden = true;
  board.dir = 'ltr';
  board.className = 'chess-board';
  board.setAttribute('role','group');
  board.setAttribute('aria-label','رقعة الشطرنج من جهة الأسود');
  Object.assign(board.style, {
    width:'100%',maxWidth:'min(392px,63vh)',margin:'0 auto',display:'grid',
    gridTemplateColumns:'repeat(8,minmax(0,1fr))',gap:'0',border:'4px solid #273c4b',
    borderRadius:'14px',overflow:'hidden',boxShadow:'0 0 16px 1px #0009',
    touchAction:'manipulation'
  });
  canvas.after(board);
  status.setAttribute('role','status');
  hud.style.cssText = 'font-weight:800;color:#8af4de';
  help.className = 'quiet';
  controls.append(help);

  // The guest is black: render rank 1 at the top, rank 8 at the bottom.
  function cellName(index) {
    return 'abcdefgh'[index % 8] + (8 - Math.floor(index / 8));
  }

  const buttons = Array.from({length:64}, (_, display) => {
    const i = 63 - display;
    const button = document.createElement('button');
    button.type = 'button';
    button.style.cssText =
      'aspect-ratio:1;min-height:0;min-width:0;padding:0;border-radius:0;position:relative';
    button.dataset.square = String(i);
    button.addEventListener('click', () => select(i));
    button.addEventListener('focus', () => {
      focused = display;
      buttons.forEach((b,n) => { b.tabIndex = n === focused ? 0 : -1; });
    });
    button.addEventListener('keydown', e => {
      const row = Math.floor(display / 8), col = display % 8;
      const next = {ArrowUp:row ? display-8 : display,
        ArrowDown:row < 7 ? display+8 : display,
        ArrowLeft:col ? display-1 : display,
        ArrowRight:col < 7 ? display+1 : display}[e.key];
      if (next === undefined) return;
      e.preventDefault();
      buttons[next].focus();
    });
    board.append(button);
    return button;
  });
  const myTurn = () => online && started && current &&
    !current.finished && current.turn === 'black';
  function clearPending() {
    if (pending !== null) clearTimeout(pending);
    pending = null;
  }
  function select(i) {
    if (!myTurn() || pending !== null) return;
    if (selected >= 0 && current.legal[selected].includes(i)) {
      if (send({action:'chess_move',from:selected,to:i})) {
        selected = -1;
        pending = setTimeout(() => {
          pending = null;
          render();
        }, 1800);
      }
    } else {
      selected = selected !== i && current.legal[i].length ? i : -1;
    }
    render();
  }
  function render() {
    board.hidden = !current;
    hud.textContent = current ? 'أنت تلعب بالأسود · نقلة ' + current.moveCount : 'أنت تلعب بالأسود';
    status.textContent = !online || !started ? 'بانتظار بدء المضيف…' :
      !current ? 'جارٍ تحميل الرقعة…' : pending !== null ? 'جارٍ إرسال نقلك…' :
      current.message;
    help.textContent = !current || !started || !online ? '' :
      current.finished ? 'يمكن للمضيف بدء مباراة جديدة.' : myTurn() ?
      'اختر قطعة سوداء ثم مربعًا مضاءً.' : 'بانتظار نقلة الأبيض.';
    buttons.forEach((button, display) => {
      const i = 63 - display;
      const p = current ? current.board[i] : '.';
      const type = p.toLowerCase();
      const white = p !== type;
      const light = (Math.floor(i / 8) + i % 8) % 2 === 0;
      const target = current && selected !== -1 && current.legal[selected].includes(i);
      const check = current && current.checked &&
        ((current.turn === 'white' && p === 'K') || (current.turn === 'black' && p === 'k'));
      const recent = current && current.last && current.last.includes(i);
      const coord = cellName(i);
      button.replaceChildren();
      if (display % 8 === 0) button.append(mark('chess-coordinate chess-rank',coord[1]));
      if (display >= 56) button.append(mark('chess-coordinate chess-file',coord[0]));
      if (paths[type]) button.append(pieceNode(type,white,i));
      if (target) button.append(mark('chess-target'+(p === '.' ? '' : ' chess-capture')));
      button.setAttribute('aria-label', cellName(i) + (p === '.' ? '، فارغ' :
        '، ' + label[type] + (white ? ' أبيض' : ' أسود')) + (target ? '، نقلة قانونية' : ''));
      button.setAttribute('aria-pressed', String(selected === i));
      button.tabIndex = display === focused ? 0 : -1;
      button.style.color = !light && !recent && selected !== i && !check ? '#fff2cc' : '#203437';
      button.style.background = check ? '#cf776c' : selected === i ? '#f1be62' :
        recent ? (light ? '#f0dd93' : '#99a564') : light ? '#eadfc3' : '#437267';
      button.style.boxShadow = check ? 'inset 0 0 0 2px #701b29' :
        selected === i ? 'inset 0 0 0 2px #774000' : '';
      button.style.cursor = myTurn() && (target || current.legal[i].length) ? 'pointer' : 'default';
    });
  }
  render();
  return {
    connection(connected, hasStarted) {
      online = connected;
      started = hasStarted;
      if (!online || !started) {
        current = null;
        selected = -1;
        clearPending();
      }
      if (request !== null) clearTimeout(request);
      request = null;
      if (online && started && !current) {
        let retries = 0;
        const recover = () => {
          request = null;
          if (current || !online || !started) return;
          send({action:'browser_chess_state_request'});
          if (++retries < 4) request = setTimeout(recover,450);
        };
        request = setTimeout(recover,350);
      }
      render();
    },
    state(data) {
      if (!data || data.action !== 'browser_chess_state' ||
          typeof data.board !== 'string' || !/^[rnbqkpRNBQKP.]{64}$/.test(data.board) ||
          !['white','black'].includes(data.turn) ||
          typeof data.message !== 'string' ||
          !Number.isInteger(data.moveCount) || !Array.isArray(data.legal) ||
          data.legal.length !== 64 || data.legal.some(m => !Array.isArray(m)) ||
          (data.last !== null && !Array.isArray(data.last))) return;
      if (request !== null) clearTimeout(request);
      request = null;
      if (current && current.moveCount !== data.moveCount && data.moveCount > 0) {
        tone(data.finished ? 272 : data.checked ? 530 : 390, .12, .06, 'triangle');
      }
      current = data;
      selected = -1;
      clearPending();
      render();
    }
  };
};
''';
