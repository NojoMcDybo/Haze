// Apple Health (von der iPhone-App gelesen) → Eingabeformat der Analyse-Engine. Reine Funktionen, läuft im iPhone in JavaScriptCore.
// raw (Zeiten UTC-ms): glucose:[[t,mg/dL]]  hr:[[t,bpm]]  rhr:[[t,bpm]]  steps:[[t,Anzahl]] (Tagessummen, t = Tagesbeginn)
//  sleep:[{start,end,stage,source}] mit stage inBed|asleep|core|deep|rem|awake  workouts:[{id,start,end,type,avgHr,maxHr,kcal}]
import {dayKey,HOUR,MIN} from '../analysis/time.mjs';
const pairs=a=>(Array.isArray(a)?a:[]).filter(x=>Array.isArray(x)&&Number.isFinite(x[0])&&Number.isFinite(x[1]));
export function fromHealth(raw={},{tz}={}){
 const glucose=pairs(raw.glucose).map(([time,value])=>({time,value,source:'dexcom'}));
 const hr=pairs(raw.hr).map(([time,bpm])=>({time,bpm})).sort((a,b)=>a.time-b.time);
 const days=new Map(),day=k=>{if(!days.has(k))days.set(k,{date:k,steps:null,rhr:null});return days.get(k);};
 for(const [t,n] of pairs(raw.steps))day(dayKey(t,tz)).steps=Math.round(n);
 for(const [t,bpm] of pairs(raw.rhr).sort((a,b)=>a[0]-b[0]))day(dayKey(t,tz)).rhr=Math.round(bpm);
 const activities=(raw.workouts||[]).filter(w=>Number.isFinite(w?.start)&&w.end>w.start).map(w=>({id:`health:${w.id}`,start:w.start,end:w.end,type:w.type||'sonstige',avgHr:w.avgHr??null,maxHr:w.maxHr??null,kcal:w.kcal??null}));
 return {glucose,hr,daily:[...days.values()].sort((a,b)=>a.date<b.date?-1:1),sleeps:sleepNights(raw.sleep,tz),activities,treatments:[],deviceEvents:[]};
}
// Schlafphasen zu Nächten: nur eine Quelle, sonst zählen iPhone und Uhr doppelt. Vorrang hat eine Quelle mit Phasen (Uhr),
// unter mehreren die mit dem meisten Schlaf.
// Abschnitte mit weniger als 2 h Abstand gehören zusammen, Nächte ab 3 h Schlaf. Minuten wie bei Garmin.
const STAGE={asleep:'light',core:'light',deep:'deep',rem:'rem',awake:'awake'};
function sleepGroups(samples){
 const valid=(Array.isArray(samples)?samples:[]).filter(s=>Number.isFinite(s?.start)&&s.end>s.start&&STAGE[s.stage]);
 const bySource=new Map();for(const s of valid)if(s.stage!=='awake'){const x=bySource.get(s.source)||{staged:false,ms:0};x.staged||=s.stage!=='asleep';x.ms+=s.end-s.start;bySource.set(s.source,x);}
 const source=[...bySource].sort((a,b)=>b[1].staged-a[1].staged||b[1].ms-a[1].ms)[0]?.[0];
 const list=valid.filter(s=>s.source===source).sort((a,b)=>a.start-b.start),groups=[];
 for(const s of list){const g=groups.at(-1);if(g&&s.start-g.end<=2*HOUR){g.items.push(s);g.end=Math.max(g.end,s.end);}else groups.push({start:s.start,end:s.end,items:[s]});}
 return groups;
}
// Nächte mit Phasen (ab 3 h Schlaf), älteste zuerst: [[start,end,deep|light|rem|awake]]. Für den Verlauf auf „Jetzt“.
export function sleepStages(samples=[]){
 return sleepGroups(samples).filter(g=>g.items.reduce((m,s)=>m+(s.stage!=='awake'?s.end-s.start:0),0)>=3*HOUR)
  .map(g=>({start:g.start,end:g.end,stages:g.items.map(s=>[s.start,s.end,STAGE[s.stage]])}));
}
// Phasen der letzten Nacht für das Widget Schlaf + Glukose.
export function lastNight(samples=[]){return sleepStages(samples).at(-1)??null;}
export function sleepNights(samples=[],tz){
 return sleepGroups(samples).map(g=>{
  const m={deep:0,light:0,rem:0,awake:0};for(const s of g.items)m[STAGE[s.stage]]+=(s.end-s.start)/MIN;
  return {night:dayKey(g.end,tz),start:g.start,end:g.end,score:null,deep:Math.round(m.deep),light:Math.round(m.light),rem:Math.round(m.rem),awake:Math.round(m.awake),hrv:null,rhr:null,asleep:m.deep+m.light+m.rem};
 }).filter(n=>n.asleep>=3*60).map(({asleep,...n})=>n);
}
