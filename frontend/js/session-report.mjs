import { marketSnapshot } from "./market-model.mjs";

const idPattern = /^[1-9]\d{0,9}$/;

export function sessionQuery(varietyId, day) {
  if (typeof varietyId !== "string" || !idPattern.test(varietyId) || +varietyId > 2147483647)
    throw new RangeError("Invalid variety");
  const start = new Date(day + "T00:00:00Z");
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || start.toISOString().slice(0, 10) !== day)
    throw new RangeError("Invalid UTC day");
  const from = start.toISOString();
  const to = new Date(start.getTime() + 86400000).toISOString();
  const url = "/api/markets/" + varietyId + "/trades?" + new URLSearchParams({ from, to });
  return { varietyId, day, url };
}

// Reject the whole response if even one row belongs to another session.
// Silently filtering bad records would make a partial report look complete.
export function archiveSnapshot(rows, query) {
  if (!Array.isArray(rows)) throw new TypeError("Expected a trade array");
  for (const row of rows) {
    const stamp = row?.executedAt;
    if (row?.varietyId !== query.varietyId || typeof row.id !== "string" ||
        !idPattern.test(row.id) || +row.id > 2147483647 || row.sequence !== +row.id ||
        typeof stamp !== "string" || !stamp.startsWith(query.day + "T") ||
        !/^\d{4}-\d{2}-\d{2}T\d\d:\d\d:\d\d(?:\.\d{3})?Z$/.test(stamp) ||
        new Date(stamp).toISOString() !== (stamp.includes(".") ? stamp : stamp.slice(0, -1) + ".000Z"))
      throw new TypeError("Invalid execution or session");
  }
  return marketSnapshot(rows, query.varietyId);
}

export function priceProfile({ series, volumeKg }) {
  const sizes = new Map();
  for (const { priceMinor, quantityKg } of series)
    sizes.set(priceMinor, (sizes.get(priceMinor) || 0) + quantityKg);
  return [...sizes].map(([price, kg]) => ({ price, kg, percent: 100 * kg / volumeKg }))
    .sort((a, b) => b.kg - a.kg || b.price - a.price);
}

const dollars = cents => Math.floor(cents / 100) + "." + String(cents % 100).padStart(2, "0");

export function sessionCsv(snapshot, source) {
  // API IDs are strictly numeric and demo IDs are fixed by the fixture.
  const lines = ["source,variety_id,trade_id,executed_at_utc,quantity_kg,price_usd_per_kg,value_usd"];
  for (const trade of snapshot.series) {
    lines.push([source, snapshot.varietyId, trade.id, trade.executedAt, trade.quantityKg,
      dollars(trade.priceMinor), dollars(trade.priceMinor * trade.quantityKg)].join(","));
  }
  return lines.join("\r\n") + "\r\n";
}
