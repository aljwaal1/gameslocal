// Guest view only: the Android host owns the deck, rules and final results.
const String cardsBrowserScript = r'''
window.mountArcade = function ({canvas, hud, controls, status, send, tone}) {
  canvas.hidden = true;
  const ranks = ['A','2','3','4','5','6','7','8','9','10','J','Q','K'];
  const suits = {'♥':'قلوب','♦':'ألماس','♣':'نوادٍ','♠':'بستوني'};
  const rankNames = {'A':'آس','J':'ولد','Q':'ملكة','K':'ملك'};
  const style = document.createElement('style');
  style.textContent = `
    .sarraqa-panel{background:linear-gradient(145deg,#08473d,#092e33);border:1px solid #438a76;
      padding:clamp(9px,3vw,15px);border-radius:14px}
    .sarraqa-score{display:flex;flex-wrap:wrap;justify-content:space-between;gap:4px 12px;color:#d6fff3}
    .sarraqa-floor,.sarraqa-hand{display:grid;grid-template-columns:repeat(auto-fill,minmax(50px,1fr));gap:6px}
    .sarraqa-header{margin:8px 0 5px;font-size:1rem;color:#e4fff9}
    .sarraqa-card{box-sizing:border-box;min-height:49px;padding:4px;display:flex;align-items:center;
      justify-content:center;gap:2px;direction:ltr;font-size:clamp(.95rem,5.3vw,1.35rem);line-height:1.1;
      background:#fff9e8;color:#172033;border:1px solid #dfd0aa;border-radius:8px;font-weight:850}
    .sarraqa-card.red{color:#a4243e}
    .sarraqa-hand button{min-width:0;min-height:57px;border:2px solid #e0b66c;
      box-shadow:0 2px 3px #011e24;touch-action:manipulation}
    .sarraqa-hand button:disabled{opacity:.77;cursor:default}
    .sarraqa-last{display:flex;align-items:center;gap:7px;flex-wrap:wrap;margin-top:8px}
    .sarraqa-last .sarraqa-card{min-height:37px;padding:4px 8px}
    .sarraqa-muted{color:#ccecdf;font-size:.86rem}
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
  const floor = make('div','sarraqa-floor');
  const emptyFloor = make('p','sarraqa-muted','لا توجد أوراق على الطاولة');
  const last = make('div','sarraqa-last');
  board.append(score,opponentCount,make('h2','sarraqa-header','الطاولة'),floor,emptyFloor,last);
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
    const digits = make('span','',card.rank);
    const symbol = make('span','',card.suit);
    digits.setAttribute('aria-hidden','true');
    symbol.setAttribute('aria-hidden','true');
    node.append(digits,symbol);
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
    const table = cardList(snapshot.table);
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
