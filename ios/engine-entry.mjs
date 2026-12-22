// Einstieg für JavaScriptCore: load() nimmt Health-, Share- und Tandem-Daten, analyze() rechnet einen Zeitraum. Ein- und Ausgabe als JSON-Text.
import {analyze as run} from '../shared/analysis/index.mjs';
import {longterm as runLongterm} from '../shared/analysis/longterm.mjs';
import {bodyDay,bodyDays,bodyTrends,bodyAverage} from '../shared/analysis/body.mjs';
import {merge} from '../shared/analysis/glucose.mjs';
import {DAY,HOUR,MIN} from '../shared/analysis/time.mjs';
import {fromHealth,sleepStages} from '../shared/sync/health.mjs';
import {shareEntries} from '../shared/sync/dexcom-share.mjs';
import {g7Entries,checkG7} from '../shared/sync/dexcom-g7.mjs';
import {pumpData} from '../shared/sync/tandem-source.mjs';
import {ENDPOINTS,planFetch,normalizeDay} from '../shared/sync/garmin-connect.mjs';
import {addDays,dayKey,dayStart} from '../shared/analysis/time.mjs';
import {median} from '../shared/analysis/stats.mjs';
import {morning} from '../shared/analysis/morning.mjs';
import {buildEffort,effortOutlook} from '../shared/analysis/effort.mjs';
import {evaluate,predict} from '../shared/analysis/forecast.mjs';
import {ciqCheck,ciqNow} from '../shared/analysis/controliq.mjs';
import {basalNeed} from '../shared/analysis/basal.mjs';
import {demoData} from '../shared/analysis/demo.mjs';
import {mealList,mealView} from '../shared/analysis/meal.mjs';
import {timeline as buildTimeline} from '../shared/analysis/timeline.mjs';
import {learnNow,topics as buildTopics} from '../shared/learn/explain.mjs';
import {carbFactor,mealFactor,loadAt} from '../shared/analysis/carbfactor.mjs';
import {searchFoods} from '../shared/food/foods.mjs';
import {foodFromOff,validGtin} from '../shared/food/barcode.mjs';
import {resolve} from '../shared/food/nutrients.mjs';
import BLS from '../shared/food/bls.json';
import {arrows,freshness,delta,statusText,category} from '../shared/model.mjs';
let data=null,tz,effort=null,fc=null,ciq=null,pumpStatus=null,basal,night=null,nights=[],g7check=null;
export function load(input){
 const {health,share,tandem,garmin,g7,zone,now=Date.now()}=JSON.parse(input);tz=zone||undefined;
 const d=fromHealth(health,{tz}),pump=pumpData(tandem,{tz});nights=sleepStages(health?.sleep);night=nights.at(-1)??null;
 // G7 per Bluetooth nur, soweit Share nicht widerspricht (shared/sync/dexcom-g7.mjs); Share hat beim Zusammenführen Vorrang.
 const sh=shareEntries(share,now),c=checkG7(sh,g7Entries(g7,now),now);g7check={matched:c.matched,mismatch:c.mismatch};
 d.treatments=pump.treatments;d.deviceEvents=pump.deviceEvents;d.glucose=merge([...d.glucose,...sh,...c.entries]);
 withGarmin(d,garmin);
 return publish(d,pump.status,now);
}
// Entwicklermodus: dieselben Ausgaben aus simulierten Daten (shared/analysis/demo.mjs), ohne Konten.
export function demo(input){
 const {zone,now=Date.now()}=JSON.parse(input||'{}');tz=zone||undefined;
 const d=demoData({now,tz});nights=d.data.sleeps.slice(-3).map(demoNight).filter(Boolean);night=nights.at(-1)??null;g7check=null;
 // Verlauf auf „Jetzt“ zeigt 48 h: die Simulation endet mit Trainings Tage vorher, also eins von gestern Nachmittag dazu.
 const y=new Date(now-24*3600e3);y.setHours(17,15,0,0);
 if(!d.data.activities.some(a=>a.end>now-48*3600e3))d.data.activities.push({id:'demo-run',start:+y,end:+y+40*60e3,type:'running',avgHr:148,maxHr:171,load:71,trainingEffect:3.1});
 return publish(d.data,d.status,now);
}
// Simulation hat nur Minuten je Phase: vier Zyklen leicht → tief → leicht → REM (→ wach) über die Nacht verteilen.
function demoNight(n){
 if(!n)return null;const parts=[['light',n.light/8],['deep',n.deep/4],['light',n.light/8],['rem',n.rem/4],['awake',n.awake/4]],total=(n.light+n.deep+n.rem+n.awake)*MIN,k=(n.end-n.start)/total;
 const stages=[];let t=n.start;for(let c=0;c<4;c++)for(const [st,m] of parts){const e=t+m*MIN*k;if(m>0)stages.push([t,e,st]);t=e;}
 return {start:n.start,end:n.end,stages};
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
  g7:g7check,
  basal:basalSteps(now),
  body:bodyNow(now),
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

// Garmin Connect (HRV, Stress, Body Battery, Schlafwert, Bereitschaft): Garmin gibt das nicht an Apple Health weiter.
// Die App ruft die Web-API im angemeldeten Web-Fenster ab (ios/Haze/Garmin.swift); Plan und Aufbereitung kommen von hier,
// dieselben Funktionen wie am Desktop (shared/sync/garmin-connect.mjs). Puls, Schritte und Trainings kommen weiter aus Health.
export const GARMIN_KINDS=['daily','sleep','stress','hrv','readiness','trainingStatus'];
export function garminPlan(input){
 const {now=Date.now(),zone,fetched={},displayName,days=98,budget=10}=JSON.parse(input),z=zone||undefined;
 if(!displayName)return JSON.stringify([]);
 return JSON.stringify(planFetch({today:dayKey(now,z),backfillDays:days,overlap:2,budget,addDays,kinds:GARMIN_KINDS,fetched:(k,d)=>fetched[d]?.[k]??null,settledAt:d=>dayStart(addDays(d,3),z)})
  .map(p=>({date:p.date,paths:Object.fromEntries(p.kinds.map(k=>[k,ENDPOINTS[k](encodeURIComponent(displayName),p.date)]))})));
}
// Rohantworten eines Tages (Text je Art) → Tageszeile und Schlaf; Stress und Body Battery getrennt, die App reicht nur die letzten Tage weiter.
export function garminDay(input){
 const {date,raw={}}=JSON.parse(input),parsed={};
 for(const [k,t] of Object.entries(raw)){try{parsed[k]=t==null?null:JSON.parse(t);}catch{parsed[k]=null;}}
 const r=normalizeDay(date,parsed);
 return JSON.stringify({rows:JSON.stringify({daily:r.daily,sleep:r.sleep}),series:JSON.stringify(r.series.filter(s=>s.kind==='stress'||s.kind==='body_battery'))});
}
// Garmin-Tage in die Health-Daten: Tageswerte feldweise (Garmin gewinnt), Schlaf je Nacht ersetzt, Stress/Body Battery dazu.
function withGarmin(d,garmin){
 if(!garmin)return;
 const rows=(garmin.rows||[]).map(t=>{try{return JSON.parse(t);}catch{return null;}}).filter(Boolean);
 const daily=new Map(d.daily.map(x=>[x.date,x])),sleeps=new Map(d.sleeps.map(s=>[s.night,s]));
 for(const r of rows){
  for(const x of r.daily||[])daily.set(x.date,{...daily.get(x.date),...Object.fromEntries(Object.entries(x).filter(([,v])=>v!=null))});
  for(const s of r.sleep||[])sleeps.set(s.night,s);
 }
 d.daily=[...daily.values()].sort((a,b)=>a.date<b.date?-1:1);d.sleeps=[...sleeps.values()].sort((a,b)=>a.start-b.start);
 d.series=[...(d.series||[]),...(garmin.series||[]).flatMap(t=>{try{return JSON.parse(t);}catch{return [];}})].sort((a,b)=>a.time-b.time);
}
// Basal der letzten 6 Stunden als Stufen [Zeit, Rate, Profil] für die Grafik unter „Pumpe“; Stufen gleicher Rate zusammengefasst.
function basalSteps(now){
 const from=now-6*60*MIN,all=data.treatments.filter(t=>t.type==='basal'&&t.rate!=null&&t.time<=now).sort((a,b)=>a.time-b.time);
 const before=all.filter(t=>t.time<from).at(-1),out=[];
 for(const t of [...(before?[{...before,time:from}]:[]),...all.filter(t=>t.time>=from)]){
  const prev=out.at(-1);if(prev&&prev[1]===t.rate&&prev[2]===(t.profile??null))continue;
  out.push([t.time,t.rate,t.profile??null]);
 }
 return out;
}
// Mittel je Zeitfenster (ms) für Tageskurven: ein Punkt je Fenster statt Rohwerte alle paar Minuten.
function buckets(points,size){
 const m=new Map();for(const p of points){const k=Math.floor(p.time/size)*size,b=m.get(k)??[0,0];b[0]+=p.value;b[1]++;m.set(k,b);}
 return [...m].sort((a,b)=>a[0]-b[0]).map(([t,[s,n]])=>[t,Math.round(s/n)]);
}
// Körper jetzt: HRV der letzten Nacht gegen den Median der 28 Nächte davor, letzter Body-Battery- und Stresswert, Bereitschaft.
function bodyNow(now){
 const nights=data.sleeps.filter(s=>s.hrv>0),last=nights.at(-1);
 const base=last?median(nights.filter(s=>s.night<last.night&&s.night>=addDays(last.night,-28)).map(s=>s.hrv)):null;
 const latest=k=>{const x=(data.series||[]).filter(s=>s.kind===k&&s.time<=now).at(-1);return x?{value:x.value,time:x.time}:null;};
 const today=data.daily.filter(x=>x.readiness!=null).at(-1),sleep=data.sleeps.at(-1);
 const out={hrv:last?{value:last.hrv,base:base??null,night:last.night}:null,bodyBattery:latest('body_battery'),stress:latest('stress'),
  readiness:today?{value:today.readiness,date:today.date}:null,sleepScore:sleep?.score!=null?{value:sleep.score,night:sleep.night}:null};
 // Für die Grafiken unter „Erholung“: HRV der letzten 14 Nächte, Body Battery (15 min) und Stress (je Stunde) seit Mitternacht.
 const midnight=dayStart(dayKey(now,tz),tz),since=k=>(data.series||[]).filter(s=>s.kind===k&&s.time>=midnight&&s.time<=now);
 if(out.hrv||out.bodyBattery||out.stress)Object.assign(out,{hrvNights:nights.slice(-14).map(s=>[s.night,s.hrv]),
  batteryToday:buckets(since('body_battery'),15*MIN),stressToday:buckets(since('stress'),60*MIN)});
 // Ruhepuls des letzten Tages mit dem Median der 28 Tage davor; letzte Nacht mit Phasen und Glukose (Widget Schlaf + Glukose).
 const rd=data.daily.filter(x=>x.rhr>0),lr=rd.at(-1);
 out.rhr=lr?{value:lr.rhr,base:median(rd.slice(-29,-1).map(x=>x.rhr))??null,date:lr.date}:null;
 out.lastNight=night&&night.end>now-36*HOUR?{...night,glucose:data.glucose.filter(g=>g.time>=night.start&&g.time<=night.end).map(g=>[g.time,g.value])}:null;
 return Object.values(out).some(Boolean)?out:null;
}
// Morgenmeldung (Schritt 7): nur frisch nach dem Aufstehen, zum Ausprobieren auch ältere Nächte.
export function morningNote(input){
 const {now=Date.now(),test=false}=JSON.parse(input||'{}');
 return JSON.stringify(data?morning(data,{tz,now,maxAge:test?30*DAY:12*HOUR}):null);
}
// Wochen und Monate, Vergleiche, Wendepunkte, Muster (Tagestypen, Regeln, ungewöhnliche Tage) über alles Geladene, wie am Desktop.
export function longterm(input){
 if(!data?.glucose.length)return JSON.stringify(null);
 const {permutations=199}=JSON.parse(input||'{}'),to=data.glucose.at(-1).time+5*MIN,from=data.glucose[0].time;
 return JSON.stringify(runLongterm(data,{from,to,tz,permutations}));
}
// Schlaf und Tag: ein Tag (sonst der neueste mit Schlafdaten) mit „üblich“ = Durchschnitt der 14 Tage davor.
export function body(input){
 if(!data)return JSON.stringify(null);
 const {day,now=Date.now()}=JSON.parse(input||'{}'),days=bodyDays(data,tz),d=days.includes(day)?day:days[0];
 if(!d)return JSON.stringify({days:[]});
 return JSON.stringify({days,...bodyDay(data,{day:d,tz,now}),usual:bodyAverage(data,{days:days.filter(k=>k<d&&k>=addDays(d,-14)),tz}),trends:bodyTrends(data,{day:d,tz})});
}

// Mahlzeiten: eingetragene (bleiben in der App, MealLog) plus KH am Pumpen-Bolus; Bolus wird zugeordnet, nie vorgeschlagen.
export function meals(input){
 const {logged=[],days=14,now=Date.now()}=JSON.parse(input);if(!data)return JSON.stringify([]);
 return JSON.stringify(mealList(data.treatments,logged,{from:now-days*DAY,to:now+HOUR}).reverse());
}
export function meal(input){
 const {logged=[],id,hours=3}=JSON.parse(input);if(!data)return JSON.stringify(null);
 const v=mealView(data.glucose,data.treatments,mealList(data.treatments,logged),id,hours);
 if(v){const isf=data.treatments.filter(t=>t.isf>0&&t.time<=v.meal.time).at(-1)?.isf??null,f=mealFactor(v.meal,data.glucose,data.treatments,{isf});
  v.factor=f&&{...f,load:loadAt(data.activities,v.meal.time,tz)};}
 return JSON.stringify(v);
}
// KH-Faktor jetzt (nur Anzeige, nur privat): eingetragene Mahlzeiten und Pumpen-KH der letzten 14 Tage, getrennt nach Belastung.
export function factor(input){
 const {logged=[],now=Date.now()}=JSON.parse(input);if(!data)return JSON.stringify(null);
 return JSON.stringify(carbFactor(mealList(data.treatments,logged),{glucose:data.glucose,treatments:data.treatments,activities:data.activities,tz,now}));
}
// Nährwerte: BLS 4.0 (Max Rubner-Institut) im Bündel, Barcode-Antwort von Open Food Facts kommt aus Swift.
export function foods(input){const {query,n=8}=JSON.parse(input);return JSON.stringify(searchFoods(BLS,query||'',n));}
export function nutrients(input){return JSON.stringify(resolve(BLS,JSON.parse(input).items));}
export function offFood(input){const {code,json}=JSON.parse(input);return JSON.stringify(validGtin(code)?foodFromOff(code,json):null);}
// Verlauf auf „Jetzt“: 48 h Glukose, Schlafphasen, Training, Essen (eingetragen und Pumpen-KH) und Bolus.
export function timeline(input){
 const {logged=[],now=Date.now(),hours=48}=JSON.parse(input||'{}');if(!data)return JSON.stringify(null);
 return JSON.stringify(buildTimeline(data,{nights,logged,now,hours}));
}
// Momente (nur Rückblick): sichtbar erst beim Halten im Verlauf; dazu das häufigste Thema der letzten 14 Tage und die Themen selbst.
export function learn(input){
 const {logged=[],now=Date.now()}=JSON.parse(input||'{}');
 return JSON.stringify(data?learnNow(data,{logged,now,tz}):{moments:[],often:null});
}
export function topics(){return JSON.stringify(buildTopics());}
