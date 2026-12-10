/// Hand 51 guest controls; all game decisions and scoring remain on the host.
const String hand51BrowserScript = r'''
window.mountArcade = function ({canvas, hud, controls, status, send, tone}) {
  canvas.hidden = true;
  status.setAttribute('role', 'status');
  status.setAttribute('aria-live', 'polite');

  const style = document.createElement('style');
  style.textContent = `
    .h51-board {display:grid;gap:8px;min-width:0}
    .h51-panel {min-width:0;background:#142940;border:1px solid #47708e;border-radius:14px;padding:9px}
    .h51-scores,.h51-buttons,.h51-top {display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:6px}
    .h51-score {background:#0d2035;border-radius:9px;padding:7px 8px;font-size:.86rem;overflow-wrap:anywhere}
    .h51-score strong {display:block;color:#92f5dc;font-size:1.2rem}
    .h51-title {margin:0 0 6px;font-size:.98rem;line-height:1.3}
    .h51-note {margin:3px 0 0;color:#cfe6f7;font-size:.84rem}
    .h51-round {margin:0 0 6px;font-weight:800;color:#a9f4e1}
    .h51-grid {display:grid;direction:ltr;grid-template-columns:repeat(auto-fit,minmax(min(44px,100%),1fr));gap:4px}
    .h51-board button {touch-action:manipulation}
    .h51-grid .h51-card {display:grid;align-content:center;justify-items:center;min-width:0;min-height:54px;padding:3px 0;
      border:2px solid transparent;border-radius:8px;background:#f6faff;color:#111d32;line-height:1;font-size:1.05rem}
    .h51-grid .h51-card.h51-red,.h51-chip.h51-red {color:#ae183d}
    .h51-grid .h51-card.h51-joker,.h51-chip.h51-joker {color:#56388a}
    .h51-grid .h51-card[aria-pressed=true] {border-color:#ecb33e;background:#ffedab;box-shadow:inset 0 -4px #b77917}
    .h51-grid .h51-card:disabled {opacity:.85}
    .h51-suit {font-size:1.12rem;margin-top:4px}
    .h51-buttons button,.h51-top button,.h51-meld button {width:100%;padding:7px 5px;overflow-wrap:anywhere}
    .h51-buttons .h51-discard {background:#ffcb7d;color:#432506}
    .h51-buttons .h51-secondary,.h51-meld .h51-secondary {background:#334f70;color:#f3faff}
    .h51-meld {display:grid;gap:4px;padding:5px 0;border-top:1px solid #43617c}
    .h51-chips {display:flex;flex-wrap:wrap;direction:ltr;gap:4px;min-width:0}
    .h51-chip {background:#f6faff;color:#111d32;border-radius:5px;font-weight:750;padding:3px 5px;font-size:.83rem}
    .h51-progress {display:block;width:100%;height:12px;accent-color:#79ead0;margin:4px 0}
    #status.h51-status {padding:7px 9px;border-radius:9px;background:#142940;color:#e1f6ff;margin:0}
    #status.h51-alert {color:#fff0bf;border:1px solid #ce9e4d}
  `;
  document.head.appendChild(style);
  hud.classList.add('h51-board');
  controls.classList.add('h51-board');
  status.classList.add('h51-status');

  const suits = ['♠','♥','♦','♣'];
  const suitNames = ['البستوني','القلوب','الألماس','النوادي'];
  const faceNames = {1:'آس',11:'ولد',12:'ملكة',13:'ملك'};
  const faceLabels = {1:'A',11:'J',12:'Q',13:'K'};
  const node = (tag, className, label) => {
    const el = document.createElement(tag);
    if (className) el.className = className;
    if (label !== undefined) el.textContent = label;
    return el;
  };
  const isCard = id => Number.isInteger(id) && id >= 0 && id <= 53;
  const cardDetails = id => {
    if (id >= 52) return ['★','J','الجوكر '+(id-51),' h51-joker'];
    const rank = id%13+1, suit = Math.floor(id/13);
    return [suits[suit],faceLabels[rank] || rank,(faceNames[rank] || rank)+' '+suitNames[suit],
      suit===1 || suit===2 ? ' h51-red' : ''];
  };
  const list = input => Array.isArray(input) ? input.filter(isCard) : [];
  const groups = input => Array.isArray(input) ? input.map(list) : [];
  const number = n => Number.isInteger(n) && n >= 0 ? n : 0;
  const textCard = id => {
    const [suit,rank] = cardDetails(id);
    return rank+' '+suit;
  };
  const strip = ids => {
    const set = node('div','h51-chips');
    ids.forEach(id => {
      const chip = node('span','h51-chip'+cardDetails(id)[3],textCard(id));
      chip.setAttribute('aria-label',cardDetails(id)[2]);
      set.append(chip);
    });
    return set;
  };
  const button = (label, key, enabled, action, css) => {
    const b = node('button',css,label);
    b.type = 'button';
    b.dataset.h51Key = key;
    b.disabled = !enabled;
    b.addEventListener('click', () => { if (!b.disabled) action(); });
    return b;
  };
  const selected = new Set();
  let state = null, ready = false, connected = false, pending = false;
  let timer = null, notice = '', recover = false, probing = false;

  function scheduleRecovery() {
    clearTimeout(timer);
    timer = setTimeout(() => {
      if (!ready || (!pending && state) || document.hidden) return;
      probing = true;
      send({action:'hand51_sync'});
      timer = setTimeout(() => {
        if (!ready || (!pending && state)) return;
        recover = true;
        notice = 'لم يصل ردّ المضيف. اطلب تحديث الحالة قبل متابعة اللعب.';
        draw();
      }, 2800);
    }, 2200);
  }
  function sync() {
    if (!ready || (state && !pending && !recover)) return;
    recover = false;
    notice = '';
    probing = true;
    send({action:'hand51_sync'});
    scheduleRecovery();
    draw();
  }
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && ready && (!state || pending || recover)) sync();
  });

  function canPlay() {
    return ready && state && state.turnMine && !state.roundFinished && !pending && !recover;
  }
  function sendAction(op,cards,meld) {
    if (!canPlay()) return;
    const payload = {action:'hand51_act',op,revision:state.revision};
    if (cards && cards.length) payload.cards = cards;
    if (meld !== undefined) payload.meld = meld;
    pending = true;
    probing = false;
    notice = '';
    if (!send(payload)) {
      pending = false;
      recover = true;
      notice = 'تعذّر إرسال الحركة. حدّث الحالة وحاول مجددًا.';
    } else {
      if (typeof tone === 'function') tone(460,.055,.036,'triangle');
      scheduleRecovery();
    }
    draw();
  }

  function draw() {
    const focused = document.activeElement;
    const key = focused && focused.dataset ? focused.dataset.h51Key : undefined;
    hud.replaceChildren();
    controls.replaceChildren();
    status.classList.toggle('h51-alert', Boolean(notice));
    if (!state || !ready) {
      status.textContent = notice || (!connected ? 'أعد الانضمام للعودة إلى اللعب.' :
        !ready ? 'بانتظار بدء المضيف.' : 'بانتظار أوراق الجولة…');
      if (recover && ready) controls.append(button('تحديث حالة اللعب','sync',true,sync));
      return;
    }

    const view = state, active = canPlay(), playing = active && view.drew;
    const score = node('section','h51-panel');
    score.append(node('h2','h51-round','الجولة '+view.round+' من 3 · نقاط الجزاء'));
    const scores = node('div','h51-scores');
    function scoreCell(name,points,description) {
      const cell = node('div','h51-score',name);
      cell.append(node('strong',null,String(points)),node('span',null,description));
      return cell;
    }
    scores.append(scoreCell('أنت',view.ownPenalty,view.opened ? 'فتحت اللعب' : 'لم تفتح'),
      scoreCell('الخصم',view.opponentPenalty,view.opponentCount+' ورقة · '+(view.opponentOpened ? 'فتح' : 'لم يفتح')));
    score.append(scores);
    hud.append(score);

    const result = view.matchFinished
      ? 'انتهت المباراة: '+(view.matchWinner==='tie'?'تعادل':view.matchWinner==='me'?'فزت بالمباراة':'فاز الخصم بالمباراة')+
        '. المباراة الجديدة يبدأها المضيف.'
      : view.roundFinished
        ? (view.roundWinner==='me'?'فزت بالجولة. ':'فاز الخصم بالجولة. ')+'بانتظار بدء الجولة التالية من المضيف.'
        : '';
    status.textContent = result || notice || (pending ? 'بانتظار تأكيد المضيف…' :
      view.turnMine ? (view.drew ? 'دورك: اختر الأوراق ثم الحركة.' : 'دورك: اسحب من الرزمة أو من أعلى الرمي.') : 'دور الخصم.');

    if (recover) controls.append(button('تحديث حالة اللعب','sync',true,sync));
    const piles = node('div','h51-top');
    piles.append(button('الرزمة · '+view.stockCount,'deck',active&&!view.drew&&view.stockCount>0,()=>sendAction('drawDeck')),
      button(view.discard===null?'الرمي فارغ':'الرمي · '+textCard(view.discard),'draw-discard',
        active&&!view.drew&&view.discard!==null,()=>sendAction('drawDiscard')));
    if (view.discard!==null) piles.lastChild.setAttribute('aria-label','اسحب من الرمي: '+cardDetails(view.discard)[2]);
    controls.append(piles);

    const hand = node('section','h51-panel');
    hand.append(node('h2','h51-title','أوراقك · '+view.hand.length+(selected.size?' · المحدد '+selected.size:'')));
    const grid = node('div','h51-grid');
    grid.setAttribute('role','group');
    grid.setAttribute('aria-label','أوراق يدك');
    for (const id of view.hand) {
      const [suit,rank,label,css] = cardDetails(id);
      const card = button(undefined,'card-'+id,playing,()=>{
        if (!canPlay() || !state.drew) return;
        if (selected.has(id)) selected.delete(id); else selected.add(id);
        draw();
      },'h51-card'+css);
      card.setAttribute('aria-label',label);
      card.setAttribute('aria-pressed',String(selected.has(id)));
      card.append(node('span',null,String(rank)),node('span','h51-suit',suit));
      grid.append(card);
    }
    hand.append(grid);
    controls.append(hand);

    const buttons = node('div','h51-buttons');
    buttons.append(button(view.opened?'أنزل مجموعة':'أضف مجموعة للفتح','meld',playing&&selected.size>=3,
      ()=>sendAction('meld',[...selected])),
      button('ارمِ الورقة','discard',playing&&selected.size===1&&!view.opening.length,
        ()=>sendAction('discard',[...selected]),'h51-discard'));
    controls.append(buttons);

    if (!view.opened || view.opening.length) {
      const open = node('section','h51-panel');
      open.append(node('h2','h51-title','الفتح · '+view.openingPoints+' / 51 نقطة'));
      const meter = node('progress','h51-progress');
      meter.max = 51;
      meter.value = Math.min(view.openingPoints,51);
      meter.setAttribute('aria-label','التقدم نحو 51 نقطة لفتح اللعب');
      open.append(meter);
      view.opening.forEach(cards => {
        const row = node('div','h51-meld'); row.append(strip(cards)); open.append(row);
      });
      if (view.opening.length) {
        const b = node('div','h51-buttons');
        b.append(button('أكّد الفتح','confirm',playing&&view.openingPoints>=51,()=>sendAction('confirm')),
          button('ألغِ الفتح','cancel',playing,()=>sendAction('cancel'),'h51-secondary'));
        open.append(b);
      } else open.append(node('p','h51-note','أنزل مجموعات صحيحة لتجميع 51 نقطة على الأقل.'));
      controls.append(open);
    }
    if (view.melds.length) {
      const meldPanel = node('section','h51-panel');
      meldPanel.append(node('h2','h51-title','مجموعات الطاولة'));
      view.melds.forEach((cards,index)=>{
        const row = node('div','h51-meld');
        row.append(strip(cards));
        if (view.opened && !view.roundFinished) row.append(button('أضف للمجموعة '+(index+1),'extend-'+index,
          playing&&selected.size===1,()=>sendAction('extend',[...selected],index),'h51-secondary'));
        meldPanel.append(row);
      });
      controls.append(meldPanel);
    }
    if (key) {
      const next = controls.querySelector('[data-h51-key="'+key+'"]');
      if (next && !next.disabled) next.focus({preventScroll:true});
    }
  }

  draw();
  return {
    connection(isConnected,started) {
      const wasReady = ready;
      connected = isConnected;
      ready = Boolean(isConnected&&started);
      if (!ready) {
        clearTimeout(timer);
        state = null;
        pending = recover = probing = false;
        notice = '';
        selected.clear();
      }
      if (ready && !wasReady && !state) sync();
      else draw();
    },
    state(data) {
      if (!ready || !data || data.action !== 'hand51_state' ||
          !Number.isInteger(data.revision) || data.revision<0 || (state && data.revision<state.revision) ||
          !Array.isArray(data.hand)) return;
      const changed = !state || data.revision!==state.revision;
      state = {
        revision:data.revision, round:number(data.round), hand:list(data.hand), stockCount:number(data.stockCount),
        discard:isCard(data.discard)?data.discard:null, melds:groups(data.melds), opening:groups(data.opening),
        openingPoints:number(data.openingPoints), opponentCount:number(data.opponentCount),
        ownPenalty:number(data.ownPenalty), opponentPenalty:number(data.opponentPenalty),
        turnMine:data.turnMine===true, drew:data.drew===true, opened:data.opened===true,
        opponentOpened:data.opponentOpened===true, roundFinished:data.roundFinished===true,
        matchFinished:data.matchFinished===true, roundWinner:data.roundWinner, matchWinner:data.matchWinner
      };
      notice = typeof data.notice==='string' ? data.notice : '';
      if (!pending || changed || notice || probing) {
        pending = recover = probing = false;
        clearTimeout(timer);
      }
      if (changed || !state.turnMine || !state.drew) selected.clear();
      draw();
    }
  };
};
''';
