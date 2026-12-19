// Demo context only. Never included in session settlement, volume or VWAP.
const samples = [
  [72, 76, 71, 75],
  [75, 77, 73, 74],
  [74, 79, 74, 78],
  [78, 82, 76, 81],
  [81, 84, 79, 80],
  [80, 83, 77, 78],
  [78, 80, 75, 76],
  [76, 79, 75, 79],
  [79, 85, 78, 84],
  [84, 86, 81, 82],
  [82, 84, 78, 79],
  [79, 83, 78, 80],
];
const quantities = [120, 95, 150, 180, 90, 140, 75, 105, 210, 135, 160, 115];
const context = samples.flatMap((prices, i) =>
  prices.map((price, j) => ({
    executedAt: new Date(Date.UTC(2026, 11, 16, 8, i * 5 + j)).toISOString(),
    priceMinor: price * 100,
    quantityKg: quantities[i] + j * 10,
  })),
);
export function buildCandles(trades, minutes = 5) {
  if (!Array.isArray(trades) || !Number.isSafeInteger(minutes) || minutes < 1)
    throw new TypeError("Invalid candle input");
  const rows = trades
    .map((t) => {
      const time = Date.parse(t.executedAt);
      if (
        !Number.isFinite(time) ||
        !Number.isSafeInteger(t.priceMinor) ||
        t.priceMinor <= 0 ||
        !Number.isSafeInteger(t.quantityKg) ||
        t.quantityKg <= 0
      )
        throw new TypeError("Invalid execution");
      return { ...t, time };
    })
    .sort((a, b) => a.time - b.time);
  const buckets = new Map();
  for (const r of rows) {
    const key = Math.floor(r.time / (minutes * 60000)) * minutes * 60000;
    let c = buckets.get(key);
    if (!c) {
      c = {
        time: new Date(key).toISOString(),
        open: r.priceMinor,
        high: r.priceMinor,
        low: r.priceMinor,
        close: r.priceMinor,
        volume: 0,
      };
      buckets.set(key, c);
    }
    c.high = Math.max(c.high, r.priceMinor);
    c.low = Math.min(c.low, r.priceMinor);
    c.close = r.priceMinor;
    c.volume += r.quantityKg;
    if (!Number.isSafeInteger(c.volume))
      throw new RangeError("Volume exceeds safe range");
  }
  return [...buckets.values()];
}
export function historicalCandles(session) {
  return buildCandles([...context, ...session]);
}
const money = (n) => "$" + (n / 100).toFixed(2);
export function candleMarkup(candles, selected = candles.length - 1) {
  if (!candles.length)
    return '<text x="350" y="165" text-anchor="middle" fill="#c5cde0">No executions</text>';
  const start = Date.parse(candles[0].time),
    end = Math.max(start + 75 * 60000, Date.parse(candles.at(-1).time));
  const low =
      Math.floor(Math.min(...candles.map((c) => c.low)) / 1000) * 1000 - 1000,
    high =
      Math.ceil(Math.max(...candles.map((c) => c.high)) / 1000) * 1000 + 1000;
  const x = (t) => 36 + ((Date.parse(t) - start) / (end - start)) * 582,
    y = (p) => 24 + ((high - p) / (high - low)) * 190;
  const maxVolume = Math.max(...candles.map((c) => c.volume));
  let svg = '<g font-family="monospace">';
  for (let i = 0; i <= 4; i++) {
    const p = high - ((high - low) * i) / 4,
      yy = y(p);
    svg += `<path d="M24 ${yy}H635" stroke="#34435f"/><text x="634" y="${yy + 4}" font-size="11" fill="#c5cde0">${money(p)}</text>`;
  }
  svg +=
    '<path d="M24 239H635" stroke="#34435f"/><text x="24" y="232" font-size="10" fill="#c5cde0">VOLUME / KG</text>';
  const boundary = x("2026-12-16T09:00:00Z");
  svg += `<path d="M${boundary - 16} 16V286" stroke="#8b9ab3" stroke-dasharray="3 5"/><text x="24" y="13" font-size="10" fill="#c5cde0">PRE-SESSION FIXTURE</text><text x="${boundary - 10}" y="13" font-size="10" fill="#e7f768">SESSION</text>`;
  candles.forEach((c, i) => {
    const xx = x(c.time),
      up =
        c.close === c.open
          ? c.close >= (candles[i - 1]?.close ?? c.open)
          : c.close > c.open,
      color = up ? "#73e5b0" : "#ff887d",
      body = Math.max(2, Math.abs(y(c.open) - y(c.close))),
      top = Math.min(y(c.open), y(c.close)),
      h = (c.volume / maxVolume) * 44;
    svg += `<g data-candle="${i}" tabindex="0" role="button" aria-label="${c.time.slice(11, 16)} UTC, open ${money(c.open)}, high ${money(c.high)}, low ${money(c.low)}, close ${money(c.close)}, volume ${c.volume} kg" class="candle ${i === selected ? "selected" : ""}"><rect x="${xx - 16}" y="16" width="32" height="272" fill="${i === selected ? "#233452" : "transparent"}"/><path d="M${xx} ${y(c.high)}V${y(c.low)}" stroke="${color}" stroke-width="1.7"/><rect x="${xx - 7}" y="${top}" width="14" height="${body}" fill="${color}"/><rect x="${xx - 7}" y="${286 - h}" width="14" height="${h}" fill="${color}" opacity=".5"/></g>`;
  });
  // A price gap is an annotation between trades, never an extra candle.
  const previous = candles.at(-2),
    latest = candles.at(-1);
  if (
    previous &&
    Date.parse(latest.time) - Date.parse(previous.time) > 5 * 60000 &&
    latest.close < previous.close &&
    y(latest.close) - y(previous.close) > 60
  ) {
    const mid = (x(previous.time) + x(latest.time)) / 2;
    const top = y(previous.close) + 4,
      bottom = y(latest.close) - 6,
      center = (top + bottom) / 2;
    const drop = (
      ((previous.close - latest.close) * 100) /
      previous.close
    ).toFixed(1);
    svg += `<g class="price-gap" pointer-events="none">
      <path d="M${mid} ${top}V${center - 14}M${mid} ${center + 10}V${bottom}m-5 -6 5 6 5 -6" fill="none" stroke="#ff887d" stroke-width="1.7" stroke-linecap="round"/>
      <text x="${mid}" y="${center + 3}" text-anchor="middle" fill="#ff9a8e" font-size="14" font-weight="bold">−${drop}%</text>
    </g>`;
  }
  const last = latest.close,
    yy = y(last);
  svg += `<path d="M24 ${yy}H635" stroke="#e7f768" stroke-dasharray="4 5" opacity=".7" pointer-events="none"/><rect x="637" y="${yy - 9}" width="63" height="18" fill="#e7f768"/><text x="668" y="${yy + 4}" text-anchor="middle" font-size="11" fill="#111c36">${money(last)}</text>`;
  for (let i = 0; i <= 5; i++) {
    const t = new Date(start + ((end - start) * i) / 5).toISOString();
    svg += `<text x="${x(t)}" y="312" text-anchor="middle" fill="#c5cde0" font-size="11">${t.slice(11, 16)}</text>`;
  }
  return svg + "</g>";
}
export function inspectCandle(c) {
  return `${c.time.slice(11, 16)} UTC  ·  O ${money(c.open)}  H ${money(c.high)}  L ${money(c.low)}  C ${money(c.close)}  ·  ${c.volume.toLocaleString("en-US")} kg`;
}
