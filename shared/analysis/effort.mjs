// Belastungs-Vorschau: Was tat dein Zucker in den nächsten 15/30/45 min, wenn der Puls der letzten 10 min ähnlich hoch
// und der Startwert ähnlich war? Gelernt aus Dauerpuls und CGM, rückwärts geprüft gegen „bleibt gleich“ und „Trend läuft weiter“.
// Beschreibt deine Daten, empfiehlt nichts.
import {MIN,HOUR} from './time.mjs';
import {slice,valueNear} from './context.mjs';
import {quantile,median,mean} from './stats.mjs';
export const EFFORT={window:10*MIN,step:15*MIN,horizons:[15,30,45],minN:8,
 zones:[[0,90,'Ruhe'],[90,110,'leicht'],[110,130,'zügig'],[130,Infinity,'hart']],bands:[[0,120],[120,180],[180,Infinity]]};
const zoneOf=hr=>EFFORT.zones.findIndex(([a,b])=>hr>=a&&hr<b);
const bandOf=v=>EFFORT.bands.findIndex(([a,b])=>v>=a&&v<b);
const r=x=>x==null?null:Math.round(x);
const mae=a=>a.length?Math.round(mean(a)*10)/10:null;

// Höchstens ein Beispiel je 15 min. Ausgelassen wird alles mit Bolus (ab 0,5 E, ohne Automatik) in den 2 h davor
// oder Kohlenhydraten bis zum Ende des Ausblicks.
export function effortSamples(entries,hr,{treatments=[]}={}){
 const food=treatments.filter(t=>t.carbs>0||(t.insulin>=.5&&t.event!=='Automatische Korrektur')).sort((a,b)=>a.time-b.time);
 const out=[];let slot=null;
 for(const e of entries){
  const s=Math.floor(e.time/EFFORT.step);if(s===slot)continue;
  const h=slice(hr,e.time-EFFORT.window,e.time+1);if(h.length<2)continue;
  if(slice(food,e.time-2*HOUR,e.time+EFFORT.horizons.at(-1)*MIN+1).length)continue;
  const d=EFFORT.horizons.map(m=>{const v=valueNear(entries,e.time+m*MIN,3*MIN,3*MIN);return v==null?null:v-e.value;});
  if(d.every(x=>x==null))continue;
  const past=valueNear(entries,e.time-15*MIN,3*MIN,3*MIN);
  slot=s;out.push({time:e.time,hr:mean(h.map(x=>x.bpm)),start:e.value,d,trend:past==null?null:(e.value-past)/15});
 }
 return out;
}
export function effortModel(samples){
 const groups=new Map();
 for(const s of samples){const k=`${zoneOf(s.hr)}:${bandOf(s.start)}`;if(!groups.has(k))groups.set(k,[]);groups.get(k).push(s);}
 const cells={};
 for(const [k,list] of groups)cells[k]=EFFORT.horizons.map((_,i)=>{const x=list.map(s=>s.d[i]).filter(v=>v!=null);
  return {n:x.length,median:r(median(x)),p25:r(quantile(x,.25)),p75:r(quantile(x,.75))};});
 return cells;
}
// Auf den älteren zwei Dritteln lernen, auf dem jüngsten Drittel (nur Puls ab 90) den mittleren Fehler vergleichen.
export function effortCheck(samples){
 const cut=samples[Math.floor(samples.length*2/3)]?.time;if(cut==null)return null;
 const model=effortModel(samples.filter(s=>s.time<cut)),test=samples.filter(s=>s.time>=cut&&s.hr>=EFFORT.zones[1][0]);
 return EFFORT.horizons.map((m,i)=>{
  const e={model:[],same:[],trend:[]};
  for(const s of test){
   const c=model[`${zoneOf(s.hr)}:${bandOf(s.start)}`]?.[i];if(s.d[i]==null||s.trend==null||!c||c.n<EFFORT.minN)continue;
   e.model.push(Math.abs(s.d[i]-c.median));e.same.push(Math.abs(s.d[i]));e.trend.push(Math.abs(s.d[i]-s.trend*m));
  }
  const n=e.model.length,model_=mae(e.model),same=mae(e.same),trend=mae(e.trend);
  return {minutes:m,n,model:model_,same,trend,better:n>=EFFORT.minN&&model_<Math.min(same,trend)};
 });
}
export function buildEffort(entries,hr,opts){const samples=effortSamples(entries,hr,opts);return {n:samples.length,cells:effortModel(samples),check:effortCheck(samples)};}

// Ausblick für den Puls jetzt (Mittel der letzten 10 min) und den aktuellen Wert; Ruhe im selben Startbereich zum Vergleich.
export function effortOutlook(model,{hr,glucose}){
 const z=zoneOf(hr),b=bandOf(glucose);if(!model||z<0||b<0)return null;
 const cells=model.cells[`${z}:${b}`],rest=model.cells[`0:${b}`],ok=c=>c&&c.n>=EFFORT.minN;
 return {zone:EFFORT.zones[z][2],band:{from:EFFORT.bands[b][0],to:Number.isFinite(EFFORT.bands[b][1])?EFFORT.bands[b][1]:null},
  horizons:EFFORT.horizons.map((m,i)=>{const c=cells?.[i];
   return {minutes:m,n:c?.n??0,change:ok(c)?c.median:null,low:ok(c)?c.p25:null,high:ok(c)?c.p75:null,value:ok(c)?Math.round(glucose+c.median):null,
    rest:ok(rest?.[i])?rest[i].median:null,check:model.check?.[i]??null};})};
}
