import { archiveSnapshot, sessionQuery } from "../js/session-report.mjs";
const $ = id => document.getElementById(id);
const usd = new Intl.NumberFormat("en-US", {style:"currency", currency:"USD"});
const money = value => value == null ? "—" : usd.format(value);
const kg = n => Number(n).toLocaleString("en-US") + " kg";
const modal = document.querySelector("dialog");
const selection = () => [$("market").value, $("account").value];
let busy = false;

async function api(path, body) {
  const response = await fetch("/api/" + path, {
    method: body ? "POST" : "GET", mode: "same-origin", cache: "no-store",
    signal: AbortSignal.timeout(15000),
    headers: body ? {"Content-Type":"application/json"} : {},
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!response.headers.get("content-type")?.includes("application/json"))
    throw new Error("Start the local Flask desk with python frontend/serve.py.");
  const data = await response.json();
  if (!response.ok) throw new Error(data.message || "Exchange unavailable");
  return data;
}

function options(id, rows, key, label) {
  const previous = $(id).value;
  $(id).replaceChildren(...rows.map(row => new Option(label(row), row[key])));
  if (rows.some(row => String(row[key]) === previous)) $(id).value = previous;
}

function estimate() {
  const qty = $("qty").valueAsNumber, price = $("price").valueAsNumber;
  const cents = qty * Math.round(price * 100);
  $("total").textContent = "Limit value · " + (Number.isSafeInteger(cents) && cents > 0 ? money(cents/100) : "—");
  $("price").setCustomValidity(cents > 999999999999 ? "Value exceeds wallet precision." : "");
}

function sideChanged() {
  const sell = $("side").value === "SELL";
  $("stock").hidden = !sell;
  $("lot").disabled = !sell;
  $("qty").max = sell ? $("lot").selectedOptions[0]?.dataset.available || 0 : 2147483647;
  $("review").disabled = sell && !$("lot").value;
  estimate();
}

function showBook({depth}) {
  const peak = [...depth.bids, ...depth.asks].reduce((m,l) => Math.max(m,l.total_remaining_kg),1);
  for (const id of ["bids","asks"]) {
    const levels = depth[id].slice(0, 8);
    $(id).replaceChildren();
    if (!levels.length) $(id).textContent = "No " + id;
    for (const level of levels) {
      const button = document.createElement("button");
      button.className = "level";
      button.style.setProperty("--size", 100 * level.total_remaining_kg / peak + "%");
      const size = document.createElement("span");
      size.textContent = kg(level.total_remaining_kg);
      button.append(money(level.limit_price), size);
      button.onclick = () => {
        $("side").value = id === "asks" ? "BUY" : "SELL";
        $("price").value = level.limit_price;
        sideChanged();
        $("qty").focus();
      };
      $(id).append(button);
    }
  }
}

function showOrders(orders) {
  $("orders").replaceChildren();
  if (!orders.length) $("orders").textContent = "No orders for this selection.";
  for (const o of orders) {
    const row = document.createElement("div");
    row.className = "order";
    row.append("#" + o.order_id + " · " + o.side + " " + kg(o.original_kg) + " @ " +
      money(o.limit_price) + " · " + o.status.replaceAll("_"," ") + " · " + kg(o.remaining_kg) + (o.status === "CANCELLED" ? " cancelled" : " left"));
    if (["OPEN","PARTIALLY_FILLED"].includes(o.status)) {
      const cancel = document.createElement("button");
      cancel.textContent = "Cancel #" + o.order_id;
      cancel.onclick = () => review("Cancel order #" + o.order_id + "?", row.firstChild.textContent,
        "orders/" + o.order_id + "/cancel", {trader_id:o.trader_id});
      row.append(cancel);
    }
    $("orders").append(row);
  }
}

async function showTrace(variety, stamp) {
  const trace = $("trace");
  trace.textContent = "No executions yet.";
  $("sessionDay").textContent = "";
  if (!stamp) return;
  const day = stamp.slice(0,10);
  const query = sessionQuery(variety, day);
  try {
    const response = await fetch(query.url, {cache:"no-store", signal:AbortSignal.timeout(8000)});
    if (!response.ok) throw new Error();
    const {series} = archiveSnapshot(await response.json(), query);
    if (!series.length) return;
    $("sessionDay").textContent = day + " UTC · USD/kg";
    const first = series[0], last = series.at(-1);
    const start = Date.parse(first.executedAt), span = Date.parse(last.executedAt) - start;
    let high = first.priceMinor, low = high;
    for (const row of series) {
      high = Math.max(high, row.priceMinor);
      low = Math.min(low, row.priceMinor);
    }
    const svg = document.createElementNS("http://www.w3.org/2000/svg","svg");
    svg.setAttribute("viewBox","0 0 640 116");
    svg.setAttribute("role","img");
    svg.setAttribute("aria-label",series.length+" executions, low "+money(low/100)+", high "+money(high/100));
    const points = series.map((r,i) => {
      const fraction = span ? (Date.parse(r.executedAt)-start)/span : series.length===1 ? 0.5 : i/(series.length-1);
      return [10+620*fraction, high===low ? 58 : 10+96*(high-r.priceMinor)/(high-low)];
    });
    // The last traded price remains in force until the next execution.
    const path = document.createElementNS(svg.namespaceURI, "path");
    path.setAttribute("d",points.map(([x,y],i)=> i ? "H"+x+"V"+y : "M"+x+" "+y).join(" "));
    svg.append(path);
    for (const [x,y] of points.length <= 80 ? points : [points[0],points.at(-1)]) {
      const dot = document.createElementNS(svg.namespaceURI,"circle");
      dot.setAttribute("cx",x);
      dot.setAttribute("cy",y);
      dot.setAttribute("r",5);
      svg.append(dot);
    }
    const caption = document.createElement("div");
    const label = r => r.executedAt.slice(11,19)+" · "+money(r.priceMinor/100);
    caption.append(label(first));
    if (series.length > 1) {
      const end = document.createElement("span");
      end.textContent = label(last);
      caption.append(end);
    }
    trace.replaceChildren(svg, caption);
  } catch {
    trace.textContent = "Execution history unavailable. Refresh to retry.";
  }
}

async function refresh(action) {
  if (busy) return;
  busy = true;
  $("desk").inert = true;
  for (const id of ["market","account","refresh"]) $(id).disabled = true;
  let message = "";
  $("notice").textContent = action ? "Submitting…" : "Reading MySQL…";
  try {
    if (action) {
      try {
        const {order, matched_kg} = await api(action.path, action.body);
        message = "Order #" + order.order_id + " · " + order.status +
          (matched_kg ? " · " + kg(matched_kg) + " matched" : "");
        $("price").value = "";
      } catch (err) {
        // Placement can commit before matching fails. Never retry a POST automatically.
        message = err.message + " Check order history before retrying.";
      }
    }
    const [markets, accounts] = await Promise.all([api("varieties"),api("traders")]);
    options("market",markets,"variety_id",v=>v.name);
    options("account",accounts,"trader_id",t=>t.name);
    const [v,t] = selection();
    if (!v || !t) throw new Error("Load traders and potato varieties first.");
    const [summary, book, orders, lots] = await Promise.all([
      api("markets/"+v+"/summary"), api("markets/"+v+"/orderbook"),
      api("orders?trader_id="+t+"&variety_id="+v+"&limit=50"), api("desk/lots/"+t+"/"+v)
    ]);
    const trader = accounts.find(a=>String(a.trader_id) === t);
    $("cash").textContent = money(trader.available_balance);
    $("held").textContent = money(trader.reserved_balance) + " reserved";
    $("last").textContent = money(summary.last_price);
    $("vwap").textContent = money(summary.vwap);
    $("volume").textContent = kg(summary.volume_kg);
    options("lot", lots, "lot_id", l=>"#"+l.lot_id+" · "+l.name+" · "+kg(l.available_kg));
    lots.forEach((l,i)=>$("lot").options[i].dataset.available = l.available_kg);
    if (!lots.length) $("lot").add(new Option("No stock available", ""));
    await showTrace(v,summary.last_traded_at);
    showBook(book);
    showOrders(orders);
    sideChanged();
    $("notice").textContent = message || "MySQL · Updated " + new Date().toISOString().slice(11,19) + " UTC";
    $("desk").hidden = false;
  } catch (err) {
    $("desk").hidden = true;
    $("notice").textContent = [message, err.message, "Refresh to reconnect."].join(" ");
  } finally {
    busy = false;
    $("desk").inert = false;
    for (const id of ["market","account","refresh"]) $(id).disabled = false;
  }
}

function review(title, details, path, body) {
  $("title").textContent = title;
  $("details").textContent = [$("account").selectedOptions[0].text, $("market").selectedOptions[0].text,
    details, "This changes MySQL records."].join(" · ");
  modal.returnValue = "";
  modal.onclose = () => { if (modal.returnValue === "yes") refresh({path,body}); };
  modal.showModal();
}
$("ticket").onsubmit = event => {
  event.preventDefault();
  const [v,t] = selection();
  const side = $("side").value;
  const body = {side, trader_id:Number(t), variety_id:Number(v), quantity_kg:$("qty").valueAsNumber,
    limit_price:$("price").valueAsNumber.toFixed(2), auto_match:true};
  if (side === "SELL") body.lot_id = Number($("lot").value);
  review(side + " " + kg(body.quantity_kg) + " at " + money(body.limit_price) + "/kg?",
    $("total").textContent + (body.lot_id ? " · Lot #" + body.lot_id : ""), "orders", body);
};
for (const id of ["market","account"]) $(id).onchange = () => {
  $("price").value = "";
  $("side").value = "BUY";
  refresh();
};
$("refresh").onclick = () => refresh();
$("side").onchange = $("lot").onchange = sideChanged;
$("qty").oninput = $("price").oninput = estimate;
refresh();
