import '../cards/card_suit_browser_art.dart';

/// Hand 51 guest controls; all game decisions and scoring remain on the host.
const String hand51BrowserScript = cardSuitBrowserArt +
    r'''
window.mountArcade = function ({canvas, hud, controls, status, send, tone}) {
  canvas.hidden = true;
  status.setAttribute('role', 'status');
  status.setAttribute('aria-live', 'polite');

  const style = document.createElement('style');
  style.textContent = `
    .h51-board {display:grid;gap:8px;min-width:0;color:#fff}
    .h51-panel {min-width:0;background:#102a22;border:1px solid #346756;border-radius:14px;padding:9px}
    .h51-scores,.h51-buttons {display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:6px}
    .h51-score {background:#173c30;border-radius:9px;padding:7px 8px;font-size:.86rem;overflow-wrap:anywhere}
    .h51-score strong {display:block;color:#ffd166;font-size:1.2rem}
    .h51-title {margin:0 0 6px;font-size:.98rem;line-height:1.3}
    .h51-note {margin:3px 0 0;color:#e5f5ed;font-size:.84rem}
    .h51-round {margin:0 0 6px;font-weight:800;color:#fff}
    .h51-grid,.h51-chips {display:flex;flex-wrap:wrap;gap:5px;min-width:0}
    .h51-board button {touch-action:manipulation}
    .h51-card,.h51-grid .h51-card {position:relative;display:grid;place-items:center;
      direction:ltr;flex:none;width:50px;height:76px;min-width:0;min-height:0;padding:0;border:1px solid #ccc5b8;
      border-radius:7px;background:#fffefa;color:#111827;--h51-badge:#edf2f9;line-height:1;box-shadow:0 3px 5px #0004}
    .h51-card.h51-red,.h51-grid .h51-red {color:#b01025;--h51-badge:#ffeff0}
    .h51-card.h51-joker,.h51-grid .h51-joker {color:#68157d;background:#fff0c2;--h51-badge:#fff6dd}
    .h51-grid .h51-card[aria-pressed=true] {border:2.4px solid #ffd166;box-shadow:0 3px 10px #ffd16666}
    .h51-grid .h51-card:disabled {opacity:.85}
    .h51-corner {position:absolute;top:3px;left:3px;display:grid;justify-items:center;padding:1px 2px;
      border-radius:5px;background:var(--h51-badge);font-size:14px;font-weight:900}
    .h51-corner.flip {top:auto;left:auto;right:3px;bottom:3px;transform:rotate(180deg)}
    .h51-corner-suit {width:14px;height:14px}
    .h51-main-suit {width:18px;height:18px}
    .h51-top {display:flex;flex-wrap:wrap;align-items:center;gap:6px;padding:8px;background:#102a22;border-radius:10px}
    .h51-top button {flex:auto}
    .h51-refresh {min-height:44px;background:#102a22;border:1px solid #4b806c;color:#e5f5ed}
    .h51-buttons button,.h51-top button,.h51-meld button {padding:7px 5px;overflow-wrap:anywhere}
    .h51-buttons .h51-discard,.h51-buttons .h51-secondary,.h51-meld .h51-secondary,.h51-top .h51-secondary
      {background:#25493e;color:#f3faff}
    .h51-meld {display:grid;gap:4px;padding:5px 0;border-top:1px solid #416f5d}
    .h51-backs {display:flex;flex-wrap:wrap;gap:2px;margin-top:4px}
    .h51-backs span {width:9px;height:15px;border:1px solid #90b5a0;border-radius:2px;
      background:repeating-linear-gradient(45deg,#174331 0 2px,#347159 2px 3px)}
    .h51-progress {display:block;width:100%;height:12px;accent-color:#ffd166;margin:4px 0}
    #status.h51-status {padding:7px 9px;border-radius:9px;background:#102a22;color:#ffd166;margin:0;font-weight:800}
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
  function paintFace(card,id) {
    const [suit,rank,label] = cardDetails(id);
    card.setAttribute('aria-label',label);
    const corner = flip => {
      const el=node('span','h51-corner'+(flip?' flip':''));
      el.setAttribute('aria-hidden','true');
      el.append(node('span',null,String(rank)),arcadeCardSuit(suit,'h51-corner-suit'));
      return el;
    };
    card.append(corner(false),arcadeCardSuit(suit,'h51-main-suit'),corner(true));
    return card;
  }
  const face = id => {
    const card=node('span','h51-card'+cardDetails(id)[3]);
    card.setAttribute('role','img');
    return paintFace(card,id);
  };
  const strip = ids => {
    const set = node('div','h51-chips');
    ids.forEach(id => set.append(face(id)));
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
      if (!ready || (!pending && !probing && state) || document.hidden) return;
      probing = true;
      send({action:'hand51_sync'});
      timer = setTimeout(() => {
        if (!ready || (!pending && !probing && state) || document.hidden) return;
        recover = true;
        notice = 'لم يصل ردّ المضيف. اطلب تحديث الحالة قبل متابعة اللعب.';
        draw();
      }, 2800);
    }, 2200);
  }
  function sync(force = false) {
    if (!ready || document.hidden || (!force && state && !pending && !recover)) return;
    recover = false;
    notice = '';
    probing = true;
    if (send({action:'hand51_sync'})) {
      scheduleRecovery();
    } else {
      clearTimeout(timer);
      probing = false;
      recover = true;
      notice = 'تعذّر الاتصال بالمضيف. حدّث حالة اللعب أو أعد الانضمام للغرفة.';
    }
    draw();
  }
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && ready) sync(true);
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
      if (recover && ready) controls.append(button('تحديث حالة اللعب','sync',true,()=>sync(true),'h51-refresh'));
      return;
    }

    const view = state, active = canPlay(), playing = active && view.drew;
    const score = node('section','h51-panel');
    score.append(node('h2','h51-round','الجولة '+view.round+' من 3 · الأقل مجموعًا يفوز'));
    const scores = node('div','h51-scores');
    function scoreCell(name,points,description) {
      const cell = node('div','h51-score',name);
      cell.append(node('strong',null,String(points)),node('span',null,description));
      return cell;
    }
    scores.append(scoreCell('أنت',view.ownPenalty,view.opened ? 'فتحت اللعب' : 'لم تفتح'),
      scoreCell('الخصم',view.opponentPenalty,view.opponentCount+' ورقة · '+(view.opponentOpened ? 'فتح' : 'لم يفتح')));
    const backs=node('div','h51-backs');
    backs.setAttribute('aria-hidden','true');
    arcadeOpponentBacks(backs,view.opponentCount,54);
    scores.lastChild.append(backs);
    score.append(scores);
    hud.append(score);

    const result = view.matchFinished
      ? 'انتهت المباراة: '+(view.matchWinner==='tie'?'تعادل':view.matchWinner==='me'?'فزت بالمباراة':'فاز الخصم بالمباراة')+
        '. المباراة الجديدة يبدأها المضيف.'
      : view.roundFinished
        ? (view.roundWinner==='me'?'فزت بالجولة. ':'فاز الخصم بالجولة. ')+'بانتظار بدء الجولة التالية من المضيف.'
        : '';
    const turnHint = view.turnMine
      ? (view.drew ? 'دورك: اختر ورقة واحدة ثم اضغط «ارمِ»، أو كوّن مجموعة.' :
        'دورك: اسحب أولًا من الرزمة أو المكشوفة لتقدر تختار الورق.')
      : (view.round === 1 && view.revision === 0
        ? 'الأندرويد يبدأ الجولة: انتظر حتى يسحب المضيف ويرمي ورقة.'
        : 'دور الخصم: تتفعّل أزرارك عندما يرمي ورقة.');
    status.textContent = result || notice || (pending ? 'بانتظار تأكيد المضيف…' : turnHint);

    controls.append(button(probing?'جارٍ تحديث الحالة…':'تحديث حالة اللعب','sync',
      !probing || recover,()=>sync(true),'h51-refresh'));
    const piles = node('div','h51-top');
    piles.append(button('اسحب من الرزمة ('+view.stockCount+')','deck',active&&!view.drew&&view.stockCount>0,()=>sendAction('drawDeck')),
      button(view.discard===null?'الرمي فارغ':'خذ المكشوفة','draw-discard',
        active&&!view.drew&&view.discard!==null,()=>sendAction('drawDiscard'),'h51-secondary'));
    if (view.discard!==null) {
      piles.lastChild.setAttribute('aria-label','اسحب من الرمي: '+cardDetails(view.discard)[2]);
      const revealed=node('div','h51-public-discard');
      revealed.append(face(view.discard));
      piles.append(revealed);
    }
    controls.append(piles);

    const hand = node('section','h51-panel');
    hand.append(node('h2','h51-title','أوراقك · '+view.hand.length+(selected.size?' · المحدد '+selected.size:'')));
    const grid = node('div','h51-grid');
    grid.setAttribute('role','group');
    grid.setAttribute('aria-label','أوراق يدك');
    for (const id of view.hand) {
      const css = cardDetails(id)[3];
      const card = button(undefined,'card-'+id,playing,()=>{
        if (!canPlay() || !state.drew) return;
        if (selected.has(id)) selected.delete(id); else selected.add(id);
        draw();
      },'h51-card'+css);
      card.setAttribute('aria-pressed',String(selected.has(id)));
      grid.append(paintFace(card,id));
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
