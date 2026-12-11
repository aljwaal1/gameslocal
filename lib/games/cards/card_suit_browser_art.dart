/// The same normalized suit silhouettes as the native CardSuitGlyph painter.
const String cardSuitBrowserArt = r'''
function arcadeCardSuit(suit, cssClass) {
  const svgNs = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(svgNs,'svg');
  svg.setAttribute('viewBox','0 0 100 100');
  svg.setAttribute('aria-hidden','true');
  svg.setAttribute('class',cssClass);
  svg.setAttribute('fill','currentColor');
  const paths = {
    '♥':'M50 93 C42 87 5 59 5 35 C5 11 34 3 50 23 C66 3 95 11 95 35 C95 59 58 87 50 93Z',
    '♦':'M50 4 L92 50 L50 96 L8 50Z',
    '♠':'M50 5 C62 18 92 35 92 55 C92 75 73 84 55 71 C56 83 62 88 67 94 L33 94 C38 88 44 83 45 71 C27 84 8 75 8 55 C8 35 38 18 50 5Z',
    '♣':'M44 48 L56 48 C54 72 57 84 68 94 L32 94 C43 84 46 72 44 48Z',
    '★':Array.from({length:10},(_,i) => {
      const a=Math.PI*(i/5-.5), r=i%2===0?47:20;
      return (i===0?'M':'L')+(50+Math.cos(a)*r)+' '+(52+Math.sin(a)*r);
    }).join(' ')+'Z'
  };
  if (suit==='♣') for (const [cx,cy] of [[50,27],[27,56],[73,56]]) {
    const circle=document.createElementNS(svgNs,'circle');
    circle.setAttribute('cx',cx);
    circle.setAttribute('cy',cy);
    circle.setAttribute('r',21);
    svg.append(circle);
  }
  if (Object.prototype.hasOwnProperty.call(paths,suit)) {
    const path=document.createElementNS(svgNs,'path');
    path.setAttribute('d',paths[suit]);
    svg.append(path);
  }
  return svg;
}
// Anonymous backs encode a public count only, never card IDs or rank/suit.
function arcadeOpponentBacks(holder,count,max) {
  holder.replaceChildren();
  const safeCount=Number.isInteger(count)?Math.max(0,Math.min(count,max)):0;
  for (let i=0;i<safeCount;i++) holder.append(document.createElement('span'));
}
''';
