// Presentation-only market calculations. Inputs are executed trades, never open offers.
// Integer minor units (paisa) avoid floating-point money arithmetic for trade totals.
export function marketSnapshot(trades, varietyId) {
  if (!Array.isArray(trades) || typeof varietyId !== "string" || !varietyId) throw new TypeError("Expected trades and a variety ID");
  const seen = new Set();
  const rows = trades.filter(row => row.varietyId === varietyId).map(row => {
    if (typeof row.id !== "string" || !row.id || seen.has(row.id)) throw new TypeError("Invalid or duplicate trade ID");
    seen.add(row.id);
    if (!Number.isSafeInteger(row.priceMinor) || row.priceMinor <= 0 || !Number.isSafeInteger(row.quantityKg) || row.quantityKg <= 0 || !Number.isSafeInteger(row.sequence) || row.sequence < 0 || typeof row.executedAt !== "string" || !Number.isFinite(Date.parse(row.executedAt))) throw new TypeError("Invalid executed trade");
    const value = row.priceMinor * row.quantityKg;
    if (!Number.isSafeInteger(value)) throw new RangeError("Trade value exceeds safe integer range");
    return { ...row, value };
  }).sort((a,b) => Date.parse(a.executedAt) - Date.parse(b.executedAt) || a.sequence - b.sequence || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  const volumeKg = rows.reduce((sum, row) => sum + row.quantityKg, 0);
  const turnoverMinor = rows.reduce((sum, row) => sum + row.value, 0);
  if (!Number.isSafeInteger(volumeKg) || !Number.isSafeInteger(turnoverMinor)) throw new RangeError("Market totals exceed safe integer range");
  const last = rows.at(-1)?.priceMinor ?? null;
  const previous = rows.at(-2)?.priceMinor ?? null;
  return { varietyId, lastPriceMinor: last, previousPriceMinor: previous, changePercent: previous === null ? null : (last - previous) / previous * 100, volumeKg, turnoverMinor, vwapMinor: volumeKg ? turnoverMinor / volumeKg : null, series: rows.map(({ id, executedAt, priceMinor, quantityKg }) => ({ id, executedAt, priceMinor, quantityKg })) };
}

const demoTrades = [
  {
    "id": "demo-001",
    "sequence": 1,
    "varietyId": "russet",
    "executedAt": "2026-12-16T09:00:00Z",
    "priceMinor": 8000,
    "quantityKg": 200
  },
  {
    "id": "demo-002",
    "sequence": 2,
    "varietyId": "russet",
    "executedAt": "2026-12-16T09:15:00Z",
    "priceMinor": 3000,
    "quantityKg": 500
  }
];

// Explicitly simulated fixture; do not send these records to the live database.
export function demoScenario(crashed=false) {
  return marketSnapshot(demoTrades.slice(0, crashed ? 2 : 1), "russet");
}
