import { demoScenario } from "../js/market-model.mjs";

// The order book and sentiment are illustrative snapshots. Only the Day 1
// executed-trade fixture drives Russet price, VWAP, volume and price history.
const state = { crash: true, side: "BUY" };
const books = {
  calm: { bids: [[280,79,"Potato Hub"],[150,78,"Metro Foods"],[100,76,"FarmFresh"]],
          asks: [[300,80,"Golden Acre"],[260,82,"Spud Bros"],[180,85,"Punjab Produce"]] },
  crash: { bids: [[500,29,"Metro Foods"],[420,28,"Potato Hub"],[350,27,"FarmFresh"]],
           asks: [[9500,30,"Bulk Supplier"],[800,32,"Golden Acre"],[400,34,"Spud Bros"]] }
};
const $ = id => document.getElementById(id);
const money = n => "Rs. " + Number(n).toLocaleString("en-PK",{maximumFractionDigits:2});
const kg = n => n.toLocaleString("en-PK")+" kg";
const time = iso => iso.slice(11,16);
function row(cells, className=""){
  const tr=document.createElement("tr");tr.className=className;
  for(const value of cells){const td=document.createElement("td");td.textContent=value;tr.append(td);}
  return tr;
}
function renderChart(series){
  const x=i=>series.length===1?360:48+i*652/(series.length-1);
  const y=p=>20+(100-p/100)/80*222;
  const grid=Array.from({length:5},(_,i)=>{
    const p=100-i*20,yy=y(p*100);
    return '<line x1="48" y1="'+yy+'" x2="700" y2="'+yy+'" stroke="rgba(255,255,255,.08)"/><text x="38" y="'+(yy+4)+'" fill="#98a6c8" font-size="11" text-anchor="end">'+p+'</text>';
  }).join("");
  const pts=series.map((s,i)=>x(i)+","+y(s.priceMinor)).join(" ");
  const markers=series.map((s,i)=>'<circle cx="'+x(i)+'" cy="'+y(s.priceMinor)+'" r="5" fill="#66a7ff"/><text x="'+x(i)+'" y="'+(y(s.priceMinor)-12)+'" text-anchor="middle" font-size="11" fill="#eef2ff">'+s.priceMinor/100+'</text><text x="'+x(i)+'" y="268" text-anchor="middle" font-size="11" fill="#98a6c8">'+time(s.executedAt)+'</text>').join("");
  const area=series.length>1?'<polygon points="'+x(0)+',242 '+pts+' '+x(series.length-1)+',242" fill="url(#areaFill)"/>':'';
  $("priceChart").innerHTML='<defs><linearGradient id="areaFill" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stop-color="#66a7ff" stop-opacity=".35"/><stop offset="100%" stop-color="#66a7ff" stop-opacity=".02"/></linearGradient></defs>'+grid+area+'<polyline points="'+pts+'" fill="none" stroke="#66a7ff" stroke-width="3" stroke-linecap="round"/>'+markers;
}
function render(){
  const s=demoScenario(state.crash),book=books[state.crash?"crash":"calm"];
  const delta=s.changePercent===null?"No previous trade":s.changePercent.toFixed(1)+"%";
  const note=state.crash?"A 500 kg trade executed at Rs. 30/kg against a new 10,000 kg offer. The last traded price fell 62.5%.":"One trade executed at Rs. 80/kg. No previous trade in this demo session.";
  $("lastPrice").textContent=money(s.lastPriceMinor/100)+"/kg";
  $("lastDelta").textContent=delta;
  $("lastDelta").className="delta "+(state.crash?"negative":"neutral");
  $("volumeTotal").textContent=kg(s.volumeKg);
  $("vwapValue").textContent=money(s.vwapMinor/100)+"/kg";
  $("openOffers").textContent=kg(book.asks.reduce((sum,r)=>sum+r[0],0));
  $("marketHeadline").textContent=state.crash?"The Great Spud Crash":"Quiet morning on Potato Street";
  $("marketNote").textContent=note;$("chartNarrative").textContent=note;
  $("sentimentLabel").textContent=state.crash?"Fear":"Neutral";
  $("fearGreedBar").style.width=(state.crash?26:54)+"%";
  $("volatilityLabel").textContent=state.crash?"Volatile":"Baseline";
  $("toggleCrash").textContent=state.crash?"Reset market":"Simulate crash";
  const ticks=[["RUSSET",money(s.lastPriceMinor/100)+"/kg",state.crash?"-62.5%":"—",state.crash?"negative-text":""],["YUKON",money(88)+"/kg","Fixture",""],["RED",money(72)+"/kg","Fixture",""],["RUSSET VOL",kg(s.volumeKg),"Demo",""]];
  $("tickerRow").replaceChildren(...ticks.map(([label,value,change,cls])=>{
    const el=document.createElement("article");el.className="ticker";
    const a=document.createElement("div");a.className="ticker-title";a.textContent=label;
    const b=document.createElement("div");b.className="ticker-main";const v=document.createElement("strong");v.textContent=value;const d=document.createElement("span");d.className=cls;d.textContent=change;b.append(v,d);el.append(a,b);return el;
  }));
  $("bidsBody").replaceChildren(...book.bids.map(r=>row([r[0].toLocaleString(),money(r[1]),r[2]],"buy-row")));
  $("asksBody").replaceChildren(...book.asks.map(r=>row([r[0].toLocaleString(),money(r[1]),r[2]],"sell-row")));
  $("tradesBody").replaceChildren(...s.series.map(r=>row([time(r.executedAt),"Russet",kg(r.quantityKg),money(r.priceMinor/100)+"/kg",money(r.quantityKg*r.priceMinor/100)])));
  renderChart(s.series);
}
function estimate(){
  const q=$("quantityInput"),p=$("priceInput");
  if(!q.validity.valid||!p.validity.valid) return null;
  const quantity=Number(q.value),priceMinor=Math.round(Number(p.value)*100),value=quantity*priceMinor;
  return Number.isSafeInteger(value)?{quantity,priceMinor,value}:null;
}
function showEstimate(){const e=estimate();$("estimatedValue").textContent=e?money(e.value/100):"—";}
$("quantityInput").addEventListener("input",showEstimate);$("priceInput").addEventListener("input",showEstimate);
$("toggleCrash").addEventListener("click",()=>{state.crash=!state.crash;render();});
document.querySelectorAll(".nav-item[data-target]").forEach(b=>b.addEventListener("click",()=>{document.querySelectorAll(".nav-item").forEach(x=>x.classList.toggle("active",x===b));$(b.dataset.target).scrollIntoView({block:"start"});}));
document.querySelectorAll(".seg-btn").forEach(b=>b.addEventListener("click",()=>{state.side=b.dataset.side;document.querySelectorAll(".seg-btn").forEach(x=>{x.classList.toggle("active",x===b);x.setAttribute("aria-pressed",String(x===b));});}));
$("tradeForm").addEventListener("submit",e=>{e.preventDefault();const order=estimate();if(!order)return;$("tradeMessage").textContent=state.side+" order preview: "+kg(order.quantity)+" of "+$("varietySelect").value+" at "+money(order.priceMinor/100)+"/kg. Estimated value "+money(order.value/100)+". No order was submitted.";});
render();showEstimate();
