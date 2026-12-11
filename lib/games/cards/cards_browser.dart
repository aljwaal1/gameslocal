import 'card_suit_browser_art.dart';

// Guest view only: the Android host owns the deck, rules and final results.
const String cardsBrowserScript = cardSuitBrowserArt +
    r'''
window.mountArcade = function ({canvas, hud, controls, status, send, tone}) {
  canvas.hidden = true;
  const ranks = ['A','2','3','4','5','6','7','8','9','10','J','Q','K'];
  const suits = {'♥':'قلوب','♦':'ألماس','♣':'نوادٍ','♠':'بستوني'};
  const rankNames = {'A':'آس','J':'ولد','Q':'ملكة','K':'ملك'};
  const style = document.createElement('style');
  style.textContent = `
    .sarraqa-panel{background:linear-gradient(145deg,#094a47,#072a32);border:1px solid #7dd3c744;
      padding:clamp(8px,2.5vw,14px);border-radius:18px;min-width:0}
    .sarraqa-score{display:flex;flex-wrap:wrap;justify-content:space-between;gap:4px 12px;color:#d6fff3}
    .sarraqa-opponent{background:#ffffff12;border-radius:12px;padding:6px 8px;margin-top:6px}
    .sarraqa-opponent p{margin:0}
    .sarraqa-backs{display:flex;justify-content:center;gap:4px;padding:4px 0 0}
    .sarraqa-backs:empty{display:none}
    .sarraqa-backs span{display:block;width:17px;height:24px;border:1px solid #bce6df;border-radius:4px;
      background:repeating-linear-gradient(45deg,#194c48 0 3px,#287168 3px 5px)}
    .sarraqa-floor,.sarraqa-hand{display:flex;flex-wrap:wrap;justify-content:center;gap:8px}
    .sarraqa-header{margin:8px 0 6px;font-size:.92rem;color:#bce6df;text-align:center}
    .sarraqa-card{position:relative;display:grid;place-items:center;flex:none;width:64px;height:100px;
      padding:0;direction:ltr;background:#fff;color:#111827;border:1.4px solid #11182740;
      border-radius:12px;font-weight:900;box-shadow:0 3px 7px #0004}
    .sarraqa-card.red{color:#b01025;border-color:#b0102540}
    .sarraqa-main{display:grid;justify-items:center;gap:2px;font-size:24px;line-height:.95}
    .sarraqa-suit{width:24px;height:24px}
    .sarraqa-main small{color:#64748b;font-size:8px}
    .sarraqa-corner{position:absolute;top:5px;left:5px;display:flex;align-items:center;gap:2px;font-size:11px;line-height:1}
    .sarraqa-corner .sarraqa-suit{width:11px;height:11px}
    .sarraqa-corner.flip{top:auto;left:auto;right:5px;bottom:5px;transform:rotate(180deg)}
    .sarraqa-hand button{width:clamp(58px,17vw,72px);height:clamp(93px,27vw,112px);
      min-width:0;min-height:0;padding:0;touch-action:manipulation}
    .sarraqa-hand button:not(:disabled){border:3px solid #f5b82e;box-shadow:0 3px 10px #f5b82e73}
    .sarraqa-hand button:disabled{opacity:.8;cursor:default}
    .sarraqa-last{display:flex;align-items:center;justify-content:center;gap:7px;flex-wrap:wrap;margin-top:6px}
    .sarraqa-last .sarraqa-card{width:50px;height:38px;border-color:#d0a034;background:#fff8e4}
    .sarraqa-last .sarraqa-main{display:flex;align-items:center;font-size:20px}
    .sarraqa-last .sarraqa-main small,.sarraqa-last .sarraqa-corner{display:none}
    .sarraqa-last .sarraqa-suit{width:16px;height:16px}
    .sarraqa-muted{color:#ccecdf;font-size:.86rem}
    @media (orientation:landscape) and (max-height:550px){
      .sarraqa-floor .sarraqa-card{height:36px;flex:1 0 44%}
      .sarraqa-floor .sarraqa-main{display:flex;align-items:center;font-size:24px}
      .sarraqa-floor .sarraqa-suit{width:18px;height:18px}
      .sarraqa-floor .sarraqa-main small,.sarraqa-floor .sarraqa-corner{display:none}
    }
  `;
  hud.appendChild(style);
  const make = (tag, cls, txt) => {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (txt) node.textContent = txt;
    return node;
  };
  const board = make('section','sarraqa-panel');
  const score = make('div','sarraqa-score');
  const guestScore = make('strong');
  const opponentScore = make('strong');
  score.append(guestScore, opponentScore);
  const opponentCount = make('p','sarraqa-muted');
  const opponent = make('div','sarraqa-opponent');
  const backs = make('div','sarraqa-backs');
  backs.setAttribute('aria-hidden','true');
  const last = make('div','sarraqa-last');
  opponent.append(opponentCount,backs,last);
  const floorTitle = make('h2','sarraqa-header','أوراق الطاولة');
  const floor = make('div','sarraqa-floor');
  const emptyFloor = make('p','sarraqa-muted','لا توجد أوراق على الطاولة');
  board.append(score,opponent,floorTitle,floor,emptyFloor);
  hud.appendChild(board);
  const handPanel = make('section','sarraqa-panel');
  const hand = make('div','sarraqa-hand');
  handPanel.append(make('h2','sarraqa-header','أوراقك'),hand);
  controls.appendChild(handPanel);
  status.setAttribute('role','status');
  let snapshot = null, active = false, pending = false, pendingTimeout = null;
  function unlock() {
    clearTimeout(pendingTimeout);
    pendingTimeout = null;
    pending = false;
  }
  function validCard(card) {
    return card && ranks.includes(card.rank) &&
      Object.prototype.hasOwnProperty.call(suits, card.suit);
  }
  function cardList(value) {
    return Array.isArray(value) ? value.slice(0,52).filter(validCard) : [];
  }
  function cardNode(card, playable) {
    const label = (rankNames[card.rank] || card.rank)+' '+suits[card.suit];
    const red = card.suit === '♥' || card.suit === '♦';
    const node = make(playable?'button':'span','sarraqa-card'+(red?' red':''));
    const corner = flip => {
      const el = make('span','sarraqa-corner'+(flip?' flip':''));
      el.setAttribute('aria-hidden','true');
      el.append(make('span','',card.rank),arcadeCardSuit(card.suit,'sarraqa-suit'));
      return el;
    };
    const main=make('span','sarraqa-main');
    main.setAttribute('aria-hidden','true');
    main.append(make('span','',card.rank),arcadeCardSuit(card.suit,'sarraqa-suit'),
      make('small','',['J','Q','K'].includes(card.rank)?'10':'1'));
    node.append(corner(false),main,corner(true));
    if (playable) {
      const revision = snapshot.revision;
      node.type = 'button';
      node.setAttribute('aria-label','العب '+label);
      node.disabled = !active || pending || !snapshot.guestTurn || snapshot.roundFinished;
      node.onclick = () => {
        if (!active || pending || !snapshot || snapshot.revision !== revision || !snapshot.guestTurn || snapshot.roundFinished) return;
        if (!send({action:'browser_cards_play',rank:card.rank,suit:card.suit,revision})) {
          status.textContent = 'تعذّر إرسال الورقة. حاول مرة أخرى بعد التأكد من الاتصال.';
          return;
        }
        pending = true;
        tone(294,.09,.045,'triangle');
        render();
        pendingTimeout = setTimeout(() => {
          unlock();
          render();
          if (active && snapshot && snapshot.guestTurn)
            status.textContent = 'لم يصل التأكيد بعد. يمكنك إعادة المحاولة.';
        }, 2200);
      };
    } else {
      node.setAttribute('role','img');
      node.setAttribute('aria-label',label);
    }
    return node;
  }
  function render() {
    board.hidden = handPanel.hidden = !snapshot;
    if (!snapshot) {
      status.textContent = active ? 'بانتظار توزيع الأوراق من المضيف…' : 'بانتظار بدء المضيف.';
      return;
    }
    guestScore.textContent = 'نقاطك: '+snapshot.guestScore;
    opponentScore.textContent = 'نقاط المنافس: '+snapshot.opponentScore;
    opponentCount.textContent = 'أوراق المنافس المتبقية: '+snapshot.opponentCount;
    arcadeOpponentBacks(backs,snapshot.opponentCount,4);
    const table = cardList(snapshot.table);
    floorTitle.textContent = 'أوراق الطاولة · '+table.length;
    floor.textContent = '';
    table.forEach(card => floor.appendChild(cardNode(card,false)));
    emptyFloor.hidden = table.length > 0;
    last.textContent = '';
    if (validCard(snapshot.lastCapture)) {
      last.append(make('span','sarraqa-muted',snapshot.lastCaptureByGuest ?
        'آخر التقاط لك:' : 'آخر التقاط للمنافس:'), cardNode(snapshot.lastCapture,false));
    }
    hand.textContent = '';
    cardList(snapshot.hand).forEach(card => hand.appendChild(cardNode(card,true)));
    if (!hand.childNodes.length) hand.appendChild(make('span','sarraqa-muted','لا توجد أوراق في يدك'));
    if (snapshot.roundFinished) {
      const comparison = Math.sign(snapshot.guestScore-snapshot.opponentScore);
      const result = comparison === 0 ? 'تعادل' : (comparison > 0 ? 'أنت الفائز' : 'المنافس فاز');
      status.textContent = 'انتهت الجولة، '+result+'. بانتظار المضيف لبدء جولة جديدة.';
    } else if (pending) {
      status.textContent = 'جارٍ تأكيد لعب الورقة…';
    } else {
      status.textContent = snapshot.guestTurn ? 'دورك: اختر ورقة من يدك.' : 'دور المنافس.';
    }
  }
  render();
  return {
    connection(connected, started) {
      active = connected && started;
      if (!active) {
        unlock();
        snapshot = null;
      }
      render();
    },
    state(data) {
      if (!active || !data || data.action !== 'browser_cards_state' ||
          !Number.isSafeInteger(data.revision) || data.revision < 1 ||
          (snapshot && data.revision < snapshot.revision)) return;
      const old = snapshot;
      snapshot = data;
      unlock();
      render();
      if (old && data.roundFinished && !old.roundFinished) {
        tone(data.guestScore >= data.opponentScore ? 587 : 185,.25,.045,'sine');
      } else if (old && data.guestTurn && !old.guestTurn) {
        tone(392,.13,.035,'sine');
      }
    }
  };
};
''';
