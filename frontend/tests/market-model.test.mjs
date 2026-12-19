import { marketSnapshot, demoScenario } from "../js/market-model.mjs";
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
function runChecks(){
  let n=0;
  const equal=(actual,expected,label)=>{if(actual!==expected)throw new Error(label+": "+actual+" != "+expected);n++};
  const rejects=(fn,label)=>{let rejected=false;try{fn()}catch{rejected=true}equal(rejected,true,label)};
  const before=demoScenario(false),after=demoScenario(true);
  equal(before.lastPriceMinor,8000,"initial price");
  equal(before.changePercent,null,"no prior trade");
  equal(after.lastPriceMinor,3000,"crash price");
  equal(after.changePercent,-62.5,"crash percent");
  equal(after.volumeKg,700,"traded kg");
  equal(after.turnoverMinor,3100000,"turnover cents");
  equal(after.vwapMinor,3100000/700,"VWAP");
  equal(marketSnapshot([...demoTrades].reverse(),"russet").lastPriceMinor,3000,"chronological ordering");
  equal(marketSnapshot(demoTrades,"other").lastPriceMinor,null,"no trades");
  equal(marketSnapshot([...demoTrades,{...demoTrades[0],id:"other",varietyId:"other"}],"russet").volumeKg,700,"variety isolation");
  rejects(()=>marketSnapshot([{...demoTrades[0],quantityKg:0}],"russet"),"reject zero quantity");
  rejects(()=>marketSnapshot([{...demoTrades[0],priceMinor:-1}],"russet"),"reject negative price");
  rejects(()=>marketSnapshot([demoTrades[0],demoTrades[0]],"russet"),"reject duplicate trade");
  rejects(()=>marketSnapshot([{...demoTrades[0],executedAt:"invalid"}],"russet"),"reject invalid timestamp");
  return n;
}
console.log(`Passed ${runChecks()} market-model checks.`);
