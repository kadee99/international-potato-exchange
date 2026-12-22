import test from "node:test";
import assert from "node:assert/strict";
import { demoScenario } from "../js/market-model.mjs";
import { archiveSnapshot, sessionQuery, priceProfile, sessionCsv } from "../js/session-report.mjs";

const query = sessionQuery("2", "2026-12-31");
const trade = { id:"1", sequence:1, varietyId:"2", executedAt:"2026-12-31T00:00:00Z",
  priceMinor:725, quantityKg:40 };

test("UTC session query excludes the next midnight", () => {
  const params = new URL(query.url, "https://ipe.test").searchParams;
  assert.equal(params.get("from"), "2026-12-31T00:00:00.000Z");
  assert.equal(params.get("to"), "2027-01-01T00:00:00.000Z");
  assert.throws(() => sessionQuery("2", "2026-02-29"));
  assert.throws(() => sessionQuery("../", query.day));
  assert.deepEqual(archiveSnapshot([], query).series, []);
});

test("reject incomplete, mixed, duplicate and unsafe records", () => {
  for (const invalid of [{varietyId:"3"}, {id:"=1+2"}, {sequence:2}, {priceMinor:1.2},
    {quantityKg:0}, {executedAt:"2026-12-31T24:00:00Z"}, {executedAt:"2027-01-01T00:00:00Z"},
    {priceMinor:Number.MAX_SAFE_INTEGER}])
    assert.throws(() => archiveSnapshot([{...trade, ...invalid}], query));
  assert.throws(() => archiveSnapshot([trade, trade], query));
  assert.throws(() => archiveSnapshot([trade, null], query));
});

test("tie breaks by numeric ID, groups repeated prices and exports cents", () => {
  const snapshot = archiveSnapshot([{...trade,id:"10",sequence:10,priceMinor:700},
    {...trade,id:"2",sequence:2},trade],query);
  assert.equal(snapshot.lastPriceMinor,700);
  assert.deepEqual(priceProfile(snapshot).map(v=>[v.price,v.kg]),[[725,80],[700,40]]);
  assert.match(sessionCsv(snapshot,"api"),/api,2,1,2026-12-31T00:00:00Z,40,7.25,290.00\r\n/);
  assert.match(sessionCsv(demoScenario(true),"demo"),/demo,russet,demo-002,.*500,30.00,15000.00/);
});
