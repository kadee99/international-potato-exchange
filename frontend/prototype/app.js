import { installReport } from "./report.mjs";
import { demoScenario } from "../js/market-model.mjs";
import { historicalCandles, candleMarkup, inspectCandle } from "./history.mjs";
import { installExperience } from "./experience.mjs";
import { bookProjection, levelMarkup, depthMarkup } from "./book.mjs";
const experience = installExperience();
const $ = (id) => document.getElementById(id);
const num = (n, d = 0) =>
  Number(n).toLocaleString("en-US", {
    minimumFractionDigits: d,
    maximumFractionDigits: d,
  });
const state = { stage: 0, recent: false, side: "BUY", chart: "candles" };
installReport(() => demoScenario(state.stage === 2));
const books = [
  {
    asks: [
      [300, 80],
      [260, 82],
      [180, 85],
    ],
    bids: [
      [280, 79],
      [150, 78],
      [100, 76],
    ],
  },
  {
    asks: [
      [10000, 30],
      [300, 80],
      [260, 82],
      [180, 85],
    ],
    bids: [
      [280, 29],
      [150, 28],
      [100, 27],
    ],
  },
  {
    asks: [
      [9500, 30],
      [300, 80],
      [260, 82],
      [180, 85],
    ],
    bids: [
      [280, 29],
      [150, 28],
      [100, 27],
    ],
  },
];
const sessionTimes = ["09:00", "09:10", "09:15"];
const notes = [
  "The opening 200 kg trade sets the last price at $80/kg.",
  "Bids retreat to $29. A 10,000 kg offer lands at $30. No sale yet, so the last price stays at $80.",
  "A buyer takes 500 kg at $30/kg. Last price falls 62.5%; 9,500 kg remains on the new offer.",
];
function grid(labels) {
  return labels
    .map(
      ([label, y]) =>
        '<path d="M48 ' +
        y +
        'H650" stroke="#34382e"/><text x="660" y="' +
        (y + 4) +
        '" fill="#a7ac9b" font-size="11">' +
        "$" + label +
        "</text>",
    )
    .join("");
}
function chart(s, b) {
  const el = $("chart");
  const isCandle = state.chart === "candles";
  $("candleTab").setAttribute("aria-pressed", String(isCandle));
  $("candleInfo").hidden = !isCandle;
  el.setAttribute("role", isCandle ? "group" : "img");
  if (isCandle) {
    const candles = historicalCandles(s.series);
    $("chartTitle").textContent = "Executed candles";
    $("priceTab").setAttribute("aria-pressed", "false");
    $("depthTab").setAttribute("aria-pressed", "false");
    $("chartLegend").textContent = "5-minute OHLC · USD/kg";
    el.setAttribute("aria-label", "Five-minute executed trade candles");
    el.innerHTML = candleMarkup(candles);
    const bars = [...el.querySelectorAll("[data-candle]")];
    const select = (i) => {
      $("candleInfo").textContent = inspectCandle(candles[i]);
      bars.forEach((g, j) => {
        g.setAttribute("aria-pressed", String(i === j));
        g.setAttribute("tabindex", i === j ? "0" : "-1");
        g.classList.toggle("selected", i === j);
        g.firstElementChild.setAttribute(
          "fill",
          i === j ? "#233452" : "transparent",
        );
      });
    };
    select(candles.length - 1);
    bars.forEach((g, i) => {
      g.addEventListener("pointerenter", () => {
        if (!el.contains(document.activeElement)) select(i);
      });
      g.addEventListener("focus", () => select(i));
      g.addEventListener("click", () => g.focus({ preventScroll: true }));
      g.addEventListener("keydown", (e) => {
        const last = bars.length - 1;
        const target = {
          ArrowLeft: Math.max(0, i - 1),
          ArrowRight: Math.min(last, i + 1),
          Home: 0,
          End: last,
        };
        if (Object.hasOwn(target, e.key)) {
          e.preventDefault();
          bars[target[e.key]].focus({ preventScroll: true });
        } else if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          select(i);
        }
      });
    });
    $("chartCaption").textContent =
      "Session totals start at 09:00 UTC. Tap a candle or use the arrow keys to inspect it.";
    return;
  }
  const isDepth = state.chart === "depth";
  $("chartTitle").textContent = isDepth
    ? "Displayed market depth"
    : "Executed price";
  $("priceTab").setAttribute("aria-pressed", String(!isDepth));
  $("depthTab").setAttribute("aria-pressed", String(isDepth));
  $("chartLegend").textContent = isDepth
    ? "Bids (green) / asks (red) · cumulative kg"
    : "● Executed trades · USD/kg";
  el.setAttribute(
    "aria-label",
    isDepth
      ? "Cumulative displayed bid and ask quantities"
      : "Executed prices and quantities over the demo session",
  );
  let svg = '<g font-family="monospace">';
  if (isDepth) {
    el.innerHTML = depthMarkup(b);
    $("chartCaption").textContent =
      "Quantities accumulate outward from the best bid and ask along an actual USD/kg price axis. Displayed levels are illustrative, not database records.";
    return;
  } else {
    const x = (i) => (i === 0 ? 100 : 600),
      y = (p) => 235 - (p / 10000) * 200;
    svg += grid([0, 25, 50, 75, 100].map((p) => [p, y(p * 100)]));
    svg +=
      '<path d="M48 260H650" stroke="#555a49"/><text x="48" y="252" fill="#a7ac9b" font-size="10">VOLUME / KG</text>';
    if (s.series.length > 1)
      svg +=
        '<path d="M100 ' +
        y(s.series[0].priceMinor) +
        "H600V" +
        y(s.series[1].priceMinor) +
        '" fill="none" stroke="#e0bc76" stroke-width="2.5" stroke-linejoin="round"/>';
    s.series.forEach((r, i) => {
      const xx = x(i),
        yy = y(r.priceMinor),
        h = (r.quantityKg / 500) * 36;
      svg +=
        '<circle cx="' +
        xx +
        '" cy="' +
        yy +
        '" r="5" fill="#e0bc76"/><text x="' +
        xx +
        '" y="' +
        (yy - 13) +
        '" fill="#eee9da" text-anchor="middle" font-size="13">' +
        "$" + num(r.priceMinor / 100, 2) +
        '</text><rect x="' +
        (xx - 13) +
        '" y="' +
        (300 - h) +
        '" width="26" height="' +
        h +
        '" fill="#9b8c5e"/><text x="' +
        xx +
        '" y="319" fill="#a7ac9b" text-anchor="middle" font-size="11">' +
        r.executedAt.slice(11, 16) +
        "</text>";
    });
    $("chartCaption").textContent =
      notes[state.stage] + " Only executed trades are plotted.";
  }
  el.innerHTML = svg + "</g>";
}
function render() {
  const s = demoScenario(state.stage === 2),
    b = bookProjection(books[state.stage]);
  experience.refresh(state.stage, s);
  $("lastPrice").textContent = "$" + num(s.lastPriceMinor / 100, 2);
  $("change").textContent =
    s.changePercent === null
      ? "No prior execution"
      : "−" + num(Math.abs(s.changePercent), 1) + "%";
  $("change").className = "change" + (s.changePercent < 0 ? " negative" : "");
  $("volume").textContent = num(s.volumeKg) + " kg";
  $("vwap").textContent = "$" + num(s.vwapMinor / 100, 2);
  $("turnover").textContent = "$" + num(s.turnoverMinor / 100);
  $("spread").textContent = "$" + num(b.spread, 2);
  $("midPrice").textContent = "$" + num(s.lastPriceMinor / 100, 2);
  $("wire").textContent = [
    "Opening bell. No potatoes harmed.",
    "Supply shock: 10,000 kg hits the sell book.",
    "BREAKING / Russet last price falls 62.5%.",
  ][state.stage];
  $("clock").textContent = sessionTimes[state.stage] + " UTC";
  $("scenarioText").textContent = notes[state.stage];
  $("release").textContent = [
    "Release 10,000 kg offer",
    "Execute 500 kg sale",
    "Scenario complete",
  ][state.stage];
  $("release").disabled = state.stage === 2;
  $("reset").disabled = state.stage === 0;
  for (let i = 0; i < 3; i++) {
    const item = $("stage" + i);
    item.className =
      i === state.stage ? "active" : i < state.stage ? "done" : "";
    if (i === state.stage) item.setAttribute("aria-current", "step");
    else item.removeAttribute("aria-current");
  }
  $("asks").innerHTML = levelMarkup(
    [...b.asks].reverse(),
    "ask",
    b.maxQuantity,
  );
  $("bids").innerHTML = levelMarkup(b.bids, "bid", b.maxQuantity);
  renderTape(s.series);
  chart(s, b);
}

function renderTape(series) {
  const now = Date.parse("2026-12-16T" + sessionTimes[state.stage] + ":00Z");
  const rows = state.recent
    ? series.filter((trade) => {
        const age = now - Date.parse(trade.executedAt);
        return age >= 0 && age < 5 * 60 * 1000;
      })
    : series;
  $("recent").setAttribute("aria-pressed", String(state.recent));
  $("tradeCount").textContent =
    rows.length + " EXECUTION" + (rows.length === 1 ? "" : "S");
  $("certificateOpen").hidden = !rows.length;
  const tape = $("trades");
  tape.replaceChildren();
  if (!rows.length) {
    const cell = tape.insertRow().insertCell();
    cell.colSpan = 5;
    cell.className = "empty-tape";
    cell.textContent =
      "No trades in the last 5 minutes. An offer alone doesn't change the last trade price.";
    return;
  }
  for (const trade of [...rows].reverse()) {
    const row = tape.insertRow();
    for (const value of [
      trade.executedAt.slice(11, 16),
      trade.id,
      "$" + num(trade.priceMinor / 100, 2),
      num(trade.quantityKg) + " kg",
      "$" + num((trade.quantityKg * trade.priceMinor) / 100, 2),
    ]) {
      row.insertCell().textContent = value;
    }
  }
}

$("recent").onclick = () => {
  state.recent = !state.recent;
  renderTape(demoScenario(state.stage === 2).series);
};

function fieldError(input) {
  const {
    badInput,
    valueMissing,
    rangeOverflow,
    rangeUnderflow,
    stepMismatch,
  } = input.validity;
  const qty = input.id === "qty";
  if (badInput || valueMissing)
    return qty
      ? "Enter a quantity in kilograms."
      : "Enter a price in USD per kg.";
  if (rangeOverflow || rangeUnderflow)
    return qty ? "Use 1 to 1,000,000 kg." : "Use $0.01 to $1,000,000 per kg.";
  if (stepMismatch)
    return qty ? "Use whole kilograms." : "Use up to two decimal places.";
  return "";
}

function estimate() {
  const q = $("qty"),
    p = $("limit");
  if (!q.validity.valid || !p.validity.valid) return null;
  const value = Number(q.value) * Math.round(Number(p.value) * 100);
  return Number.isSafeInteger(value) ? value : null;
}
function updateEstimate() {
  for (const input of [$("qty"), $("limit")]) {
    const message = fieldError(input);
    input.setAttribute("aria-invalid", String(!input.validity.valid));
    const feedback = $(input.id + "Error");
    feedback.hidden = !message;
    feedback.textContent = message;
  }
  const v = estimate();
  $("estimate").textContent = v === null ? "—" : "$" + num(v / 100, 2);
  $("preview").disabled = v === null;
  $("notice").textContent =
    v === null
      ? "Check the highlighted fields to preview your order."
      : "Preview only. No order submitted to MySQL.";
}
function side(s) {
  state.side = s;
  $("buy").setAttribute("aria-pressed", String(s === "BUY"));
  $("sell").setAttribute("aria-pressed", String(s === "SELL"));
  updateEstimate();
}
$("book").addEventListener("click", (event) => {
  const level = event.target.closest("[data-book-price]");
  if (!level) return;
  $("limit").value = level.dataset.bookPrice;
  side(level.dataset.bookSide);
  $("limit").focus();
  if (estimate() !== null)
    $("notice").textContent =
      "Book price loaded. Adjust quantity and preview; no order submitted.";
});
$("release").onclick = () => {
  if (state.stage === 2) return;
  state.stage++;
  render();
  if (state.stage === 1) {
    $("asks").lastElementChild.classList.add("incoming");
  } else {
    $("lastPrice").classList.add("flash");
    $("trades").firstElementChild.classList.add("filled");
    $("reset").focus({ preventScroll: true });
  }
};
$("reset").onclick = () => {
  state.stage = 0;
  state.recent = false;
  $("lastPrice").classList.remove("flash");
  render();
  $("release").focus({ preventScroll: true });
};
for (const [id, view] of [
  ["candleTab", "candles"],
  ["priceTab", "price"],
  ["depthTab", "depth"],
]) {
  $(id).onclick = () => {
    state.chart = view;
    chart(demoScenario(state.stage === 2), bookProjection(books[state.stage]));
  };
}
$("buy").onclick = () => side("BUY");
$("sell").onclick = () => side("SELL");
$("qty").oninput = updateEstimate;
$("limit").oninput = updateEstimate;
$("ticket").onsubmit = (e) => {
  e.preventDefault();
  const v = estimate();
  if (v !== null)
    $("notice").textContent =
      state.side +
      " " +
      num(Number($("qty").value)) +
      " kg at $" +
      num(Number($("limit").value), 2) +
      "/kg · $" +
      num(v / 100, 2) +
      ". No order submitted.";
};
render();
updateEstimate();
