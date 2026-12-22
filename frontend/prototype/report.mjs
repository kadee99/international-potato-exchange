import { archiveSnapshot, priceProfile, sessionCsv, sessionQuery } from "../js/session-report.mjs";

const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });
const money = minor => usd.format(minor / 100);
const kg = value => value.toLocaleString("en-US") + " kg";

export function installReport(getDemo) {
  const byId = id => document.getElementById(id);
  const dialog = byId("report");
  const form = byId("reportQuery");
  const results = byId("reportData");
  const status = byId("reportStatus");
  const download = byId("exportTrades");
  const submit = form.querySelector("button");
  let pending;
  let file;
  form.elements.day.value = new Date().toISOString().slice(0, 10);

  function clear(message = "") {
    pending?.abort();
    pending = null;
    file = null;
    submit.disabled = false;
    results.hidden = true;
    status.textContent = message;
  }

  function show(s, source, day) {
    const { series, lastPriceMinor: last } = s;
    const label = source === "demo" ? "Simulated · Russet" : "API · Variety " + s.varietyId;
    status.textContent = label + " · " + day + " UTC" +
      (series.length ? "" : " — No executions recorded");
    if (!series.length) return;

    const open = series[0].priceMinor;
    const move = (last - open) / open * 100;
    byId("reportLast").textContent = money(last);
    byId("reportMove").textContent = (move > 0 ? "+" : "") + move.toFixed(2) + "% from open";
    const totals = byId("reportTotals");
    totals.replaceChildren();
    for (const [name, value] of [["Open / kg", money(open)], ["VWAP / kg", money(s.vwapMinor)],
      ["Volume", kg(s.volumeKg)], ["Turnover", money(s.turnoverMinor)]]) {
      const item = document.createElement("div");
      const title = document.createElement("dt");
      const number = document.createElement("dd");
      title.textContent = name;
      number.textContent = value;
      item.append(title, number);
      totals.append(item);
    }
    const profile = byId("profile");
    profile.replaceChildren();
    const levels = priceProfile(s);
    for (const level of levels.slice(0, 5)) {
      const row = document.createElement("div");
      const bar = document.createElement("span");
      bar.style.setProperty("--share", level.percent + "%");
      bar.setAttribute("aria-hidden", "true");
      row.append(money(level.price), bar, kg(level.kg) + " · " + level.percent.toFixed(1) + "%");
      profile.append(row);
    }
    byId("reportCount").textContent = series.length.toLocaleString("en-US") +
      (series.length === 1 ? " execution" : " executions") + (levels.length > 5 ? " · Top 5 prices shown" : " · Full session");
    file = { snapshot: s, source, day };
    results.hidden = false;
  }

  function select(api) {
    clear();
    byId("apiSource").setAttribute("aria-pressed", String(api));
    byId("demoSource").setAttribute("aria-pressed", String(!api));
    form.hidden = !api;
    if (api) {
      status.textContent = "Read only. Load a UTC day from the exchange server.";
    } else {
      const demo = getDemo();
      show(demo, "demo", demo.series[0].executedAt.slice(0, 10));
    }
  }

  byId("reportOpen").onclick = () => {
    select(false);
    dialog.showModal();
    dialog.scrollTop = 0;
  };
  dialog.querySelector(".xp-close").onclick = () => dialog.close();
  dialog.onclose = () => clear();
  byId("demoSource").onclick = () => select(false);
  byId("apiSource").onclick = () => select(true);
  form.oninput = () => clear("Load trades to update this report.");
  form.onsubmit = async event => {
    event.preventDefault();
    clear("Loading executions…");
    const request = new AbortController();
    pending = request;
    submit.disabled = true;
    const timeout = setTimeout(() => request.abort(), 10000);
    let error = "Exchange API unavailable. Check the server and try again.";
    try {
      const query = sessionQuery(String(form.elements.variety.valueAsNumber), form.elements.day.value);
      const response = await fetch(query.url, {
        signal: request.signal, headers: { Accept: "application/json" }, cache: "no-store", mode: "same-origin",
      });
      if (!response.ok) throw new Error();
      error = "Invalid session data. No executions imported.";
      const rows = await response.json();
      if (pending === request) show(archiveSnapshot(rows, query), "api", query.day);
    } catch {
      if (pending === request) clear(request.signal.aborted ? "Request timed out. Try loading again." : error);
    } finally {
      clearTimeout(timeout);
      if (pending === request) {
        pending = null;
        submit.disabled = false;
      }
    }
  };
  download.onclick = () => {
    if (!file) return;
    const { snapshot, source, day } = file;
    const link = document.createElement("a");
    link.href = URL.createObjectURL(new Blob([sessionCsv(snapshot, source)], { type: "text/csv;charset=utf-8" }));
    link.download = "ipe-" + source + "-" + snapshot.varietyId + "-" + day + ".csv";
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  };
}
