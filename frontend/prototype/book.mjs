// Illustrative limit-book projection only; no matching or settlement takes place.
const number = (value, digits = 0) => value.toLocaleString('en-US', {
  minimumFractionDigits: digits, maximumFractionDigits: digits,
});

export function bookProjection(book) {
  const sort = (rows, direction) => rows.map(([quantity, price]) => {
    if (!Number.isSafeInteger(quantity) || quantity <= 0 ||
        !Number.isFinite(price) || price <= 0) throw new TypeError('Invalid book level');
    return {quantity, price};
  }).sort((a,b) => direction * (a.price-b.price));
  const bids = sort(book.bids, -1), asks = sort(book.asks, 1);
  const levels = [...bids, ...asks];
  const maxQuantity = Math.max(1, ...levels.map(level => level.quantity));
  const cumulative = rows => {
    let total = 0;
    return rows.map(level => ({...level, cumulative: total += level.quantity}));
  };
  return {bids:cumulative(bids), asks:cumulative(asks), maxQuantity,
    spread: bids.length && asks.length ? asks[0].price-bids[0].price : null};
}

export function levelMarkup(rows, side, maxQuantity) {
  const ask = side === 'ask';
  const action = ask ? 'BUY' : 'SELL';
  return rows.map(({quantity, price}) => `<button type="button" class="book-row ${ask?'ask':'bidrow'}" style="--depth:${Number((quantity/maxQuantity*100).toFixed(4))}%" data-book-side="${action}" data-book-price="${price}" aria-label="${action} limit preview at USD ${number(price,2)} per kg; displayed quantity ${number(quantity)} kg"><span>$${number(price,2)}</span><span>${number(quantity)} kg</span></button>`).join('');
}

export function depthGeometry(projected) {
  const {bids, asks} = projected;
  const prices = [...bids,...asks].map(level => level.price);
  if (!prices.length) return null;
  const low = Math.min(...prices), high = Math.max(...prices);
  const padding = Math.max(0.5,(high-low)*.04);
  const min = Math.max(0,low-padding), max = high+padding;
  const maxKg = Math.max(1,bids.at(-1)?.cumulative || 0,asks.at(-1)?.cumulative || 0);
  const x = price => 70+(price-min)/(max-min)*568;
  const y = quantity => 266-quantity/maxKg*210;
  const points = (rows, edge) => {
    if (!rows.length) return [];
    const result = [[x(rows[0].price),y(0)]];
    for (const row of rows) {
      // At a real price level the cumulative quantity increases vertically.
      result.push([x(row.price),result.at(-1)[1]],[x(row.price),y(row.cumulative)]);
    }
    result.push([x(edge),result.at(-1)[1]]);
    return result;
  };
  return {min,max,maxKg,x,y,bidPoints:points(bids,min),askPoints:points(asks,max)};
}

export function depthMarkup(projected) {
  const geometry = depthGeometry(projected);
  if (!geometry) return '<text x="350" y="165" fill="#c5cde0" text-anchor="middle">No displayed liquidity</text>';
  const {min,max,maxKg,x,y,bidPoints,askPoints} = geometry;
  let svg = '<g font-family="monospace">';
  for (let i=0;i<=4;i++) {
    const quantity=maxKg*i/4, yy=y(quantity);
    svg += `<path d="M70 ${yy}H638" stroke="#41506c"/><text x="64" y="${yy+4}" text-anchor="end" font-size="11" fill="#c5cde0">${number(quantity)}</text>`;
  }
  for (let i=0;i<=5;i++) {
    const price=min+(max-min)*i/5, xx=x(price);
    svg += `<path d="M${xx} 266V271" stroke="#a7ac9b"/><text x="${xx}" y="286" text-anchor="middle" font-size="11" fill="#c5cde0">$${number(price,2)}</text>`;
  }
  svg += '<text x="70" y="35" font-size="11" fill="#c5cde0">CUMULATIVE KG</text><text x="343" y="312" text-anchor="middle" font-size="11" fill="#c5cde0">PRICE / USD PER KG</text>';
  for (const [side,points,color] of [['bid',bidPoints,'#73e5b0'],['ask',askPoints,'#ff887d']]) {
    if (!points.length) continue;
    const line=points.map(point=>point.join(',')).join(' ');
    const fill=line+` ${points.at(-1)[0]},266 ${points[0][0]},266`;
    svg += `<polygon points="${fill}" fill="${color}" opacity=".13"/><polyline data-depth-side="${side}" points="${line}" fill="none" stroke="${color}" stroke-width="2.5"/>`;
  }
  if (projected.bids.length && projected.asks.length && projected.spread>0) {
    const first=x(projected.bids[0].price), last=x(projected.asks[0].price);
    svg += `<path d="M${first} 266V48M${last} 266V48" stroke="#e7f768" opacity=".5" stroke-dasharray="4 5"/>`;
  }
  return svg+'</g>';
}
