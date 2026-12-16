// Einstieg für JavaScriptCore: load() nimmt Health-, Share- und Tandem-Daten, analyze() rechnet einen Zeitraum. Ein- und Ausgabe als JSON-Text.
import {analyze as run} from '../shared/analysis/index.mjs';
import {merge} from '../shared/analysis/glucose.mjs';
import {DAY,MIN} from '../shared/analysis/time.mjs';
import {fromHealth} from '../shared/sync/health.mjs';
import {shareEntries} from '../shared/sync/dexcom-share.mjs';
import {pumpData} from '../shared/sync/tandem-source.mjs';
import {buildEffort,effortOutlook} from '../shared/analysis/effort.mjs';
import {evaluate,predict} from '../shared/analysis/forecast.mjs';
import {ciqCheck,ciqNow} from '../shared/analysis/controliq.mjs';
import {basalNeed} from '../shared/analysis/basal.mjs';
import {demoData} from '../shared/analysis/demo.mjs';
import {arrows,freshness,delta,statusText,category} from '../shared/model.mjs';
let data=null,tz,effort=null,fc=null,ciq=null,pumpStatus=null,basal;
export function load(input){
 const {health,share,tandem,zone,now=Date.now()}=JSON.parse(input);tz=zone||undefined;
 const d=fromHealth(health,{tz}),pump=pumpData(tandem,{tz});
 d.treatments=pump.treatments;d.deviceEvents=pump.deviceEvents;d.glucose=merge([...d.glucose,...shareEntries(share,now)]);
 return publish(d,pump.status,now);
}
// Entwicklermodus: dieselben Ausgaben aus simulierten Daten (shared/analysis/demo.mjs), ohne Konten.
export function demo(input){
 const {zone,now=Date.now()}=JSON.parse(input||'{}');tz=zone||undefined;
 const d=demoData({now,tz});return publish(d.data,d.status,now);
}
function publish(d,status,now){
 data=d;pumpStatus=status;effort=null;ciq=null;fc=null;basal=undefined;
 const glucose=data.glucose;
 // Prognose rückwärts prüfen (ohne JIT etwa 50 ms); das Ergebnis liegt nach diesem Aufruf bereit (Microtask).
 evaluate(glucose).then(m=>{fc=m;},()=>{fc=null;});
 const last=glucose.at(-1),f=freshness(glucose,now);
 return JSON.stringify({
  current:last?{time:last.time,value:last.value,source:last.source,arrow:arrows[last.trend]??null,status:statusText(last.value),category:category(last.value),age:f.text,stale:f.stale,delta:delta(glucose,'mg/dL')}:null,
  recent:glucose.filter(e=>e.time>=now-24*60*MIN).map(e=>[e.time,Math.round(e.value)]),
  pump:status,
  counts:{treatments:data.treatments.length,glucose:glucose.length,hr:data.hr.length,sleeps:data.sleeps.length,activities:data.activities.length,days:data.daily.length},
 });
}
// Bis zum letzten Messwert rechnen: Health liefert Glukose etwa 3 h verzögert.
export function analyze(input){
 if(!data?.glucose.length)return JSON.stringify(null);
 const {days=14,permutations=999}=JSON.parse(input),to=data.glucose.at(-1).time+5*MIN;
 return JSON.stringify(run(data,{from:to-days*DAY,to,tz,permutations}));
}
// Belastungs-Vorschau für den Live-Puls: Modell einmal je load() aus allen Health-Daten, danach nur noch nachschlagen.
export function outlook(input){
 const {hr,glucose}=JSON.parse(input);if(!data||!(hr>0)||!(glucose>0))return JSON.stringify(null);
 effort??=buildEffort(data.glucose,[...data.hr].sort((a,b)=>a.time-b.time),{treatments:data.treatments});
 return JSON.stringify(effortOutlook(effort,{hr,glucose}));
}
// Prognose 5–60 min nur aus CGM, gezeigt nur, wenn ein Modell die einfache Fortschreibung rückwärts schlägt. Nicht belastbar.
export function forecast(input){
 const {now=Date.now()}=JSON.parse(input||'{}');if(!fc||!data||fc.best==='naive')return JSON.stringify(null);
 const points=predict(fc,data.glucose,now);if(!points)return JSON.stringify(null);
 return JSON.stringify({best:fc.best,label:fc.best==='ar'?'Gelernt aus deinen Daten':'Gedämpfter Trend',gain:Math.round(fc.gain*100)/100,points:points.map(p=>({time:p.time,value:Math.round(p.value),lo:Math.round(p.lo),hi:Math.round(p.hi)}))});
}
// Control-IQ vermutlich jetzt: veröffentlichte Regeln auf den Live-Trend, rückwärts geprüft an den abgegebenen Basalraten.
export function controlIq(input){
 const {now=Date.now()}=JSON.parse(input||'{}');if(!data?.treatments.some(t=>t.type==='basal'))return JSON.stringify(null);
 ciq??=ciqCheck(data.glucose,data.treatments);
 const mode={Schlaf:'sleep',Sport:'exercise'}[pumpStatus?.mode?.text]??'normal';
 const lastAuto=data.treatments.filter(t=>t.event==='Automatische Korrektur').at(-1)?.time??null;
 return JSON.stringify({estimate:ciqNow(data.glucose,{now,mode,lastAuto}),check:ciq});
}
// Basalbedarf je Tagesart (Ruhepuls erhöht, Sport, Tag danach, normal) und Wechsel; einmal je load(), danach nachgeschlagen.
export function basalDays(input){
 const {now=Date.now()}=JSON.parse(input||'{}');if(!data)return JSON.stringify(null);
 basal??=basalNeed(data,{tz,now});return JSON.stringify(basal);
}
