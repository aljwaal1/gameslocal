/// Safari guest for the native, host-authoritative chess board.
const String chessBrowserScript = r'''
'use strict';
window.mountArcade = function ({canvas, hud, controls, status, send, tone}) {
  const glyph = {k:'♚',q:'♛',r:'♜',b:'♝',n:'♞',p:'♟'};
  const label = {k:'ملك',q:'وزير',r:'قلعة',b:'فيل',n:'حصان',p:'بيدق'};
  const board = document.createElement('div');
  const help = document.createElement('p');
  let current = null, online = false, started = false;
  let selected = -1, focused = 0, pending = null, request = null;
  canvas.hidden = true;
  board.dir = 'ltr';
  board.setAttribute('role','group');
  board.setAttribute('aria-label','رقعة الشطرنج من جهة الأسود');
  Object.assign(board.style, {
    width:'100%',maxWidth:'min(392px,63vh)',margin:'0 auto',display:'grid',
    gridTemplateColumns:'repeat(8,minmax(0,1fr))',gap:'0',border:'2px solid #47688e',
    borderRadius:'9px',overflow:'hidden',boxShadow:'0 6px 16px #050c19a8',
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
      'aspect-ratio:1;min-height:0;min-width:0;padding:0;border-radius:0;position:relative;' +
      'font:normal clamp(18px,8vw,36px)/1 "Apple Symbols","Segoe UI Symbol",serif';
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
      button.textContent = glyph[type] || (target ? '•' : '');
      button.setAttribute('aria-label', cellName(i) + (p === '.' ? '، فارغ' :
        '، ' + label[type] + (white ? ' أبيض' : ' أسود')) + (target ? '، نقلة قانونية' : ''));
      button.setAttribute('aria-pressed', String(selected === i));
      button.tabIndex = display === focused ? 0 : -1;
      button.style.color = white ? '#fff7e2' : '#071925';
      button.style.textShadow = white ? '0 1px 2px #142434,0 0 2px #142434' :
        light ? 'none' : '0 0 2px #f4f5ed,0 1px 2px #b7d3cb';
      button.style.background = check ? '#ee897e' : selected === i ? '#f5ce71' :
        recent ? (light ? '#a5d7ad' : '#68ab87') : light ? '#d5e8dc' : '#66899b';
      button.style.boxShadow = target ? 'inset 0 0 0 3px #f5ce71' : '';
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
