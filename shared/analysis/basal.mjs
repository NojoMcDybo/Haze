// Basalbedarf je Tagesart: Wie viel Basal hat Control-IQ tatsächlich gegeben, gemessen am Profil? Getrennt nach Tagen mit
// erhöhtem Ruhepuls (Infekt, schlechte Erholung), niedriger HRV der Nacht davor (Garmin), Sporttagen, Tagen nach Sport und normalen Tagen, mit der Tageszeit, in der
// der Unterschied liegt, und den Wechseln (ab wann mehr, ab wann wieder weniger). Beschreibt, empfiehlt keine Profiländerung.
import {MIN,dayKey,addDays,minuteOfDay} from './time.mjs';
import {median,quantile} from './stats.mjs';
export const BASAL={rhr:4,hrv:.85,sport:30,after:45,minHours:20,minDays:5,minRows:14,step:.15,windowPP:.1,baseline:14};
export const TYPES={rhr:'Ruhepuls erhöht',hrv:'HRV niedrig',sport:'Sporttag',after:'Tag nach Sport',normal:'Normal'};
const pct=x=>x==null||!Number.isFinite(x)?null:Math.round(x*100);

// shortcut: ein Basal-Ereignis zählt ganz zur Stunde seines Beginns; Tandem schreibt etwa alle 5 min, länger laufende Raten verschieben sich leicht.
export function basalDays(treatments,tz){
 const days=new Map();
 for(const t of treatments){
  if(t.type!=='basal'||!Number.isFinite(t.rate)||!(t.profile>0)||!(t.duration>0))continue;
  const k=dayKey(t.time,tz),h=Math.floor(minuteOfDay(t.time,tz)/60),u=t.duration/60;
  let d=days.get(k);if(!d)days.set(k,d={date:k,minutes:0,given:0,profile:0,hg:new Array(24).fill(0),hp:new Array(24).fill(0)});
  d.minutes+=t.duration;d.given+=t.rate*u;d.profile+=t.profile*u;d.hg[h]+=t.rate*u;d.hp[h]+=t.profile*u;
 }
 return [...days.values()].sort((a,b)=>a.date<b.date?-1:1)
  .map(d=>({date:d.date,minutes:d.minutes,ratio:d.given/d.profile-1,hours:d.hp.map((p,h)=>p>0?d.hg[h]/p-1:null)}));
}
// Tagesart aus Ruhepuls (gegen den Median der 28 Tage davor), HRV der Nacht (höchstens 85 % des Medians der 28 Nächte davor) und Trainingsminuten.
export function classify(rows,{daily=[],activities=[],sleeps=[],tz}={}){
 const hrv=new Map(sleeps.filter(s=>s.hrv>0).map(s=>[s.night,s.hrv])),nights=[...hrv.keys()].sort();
 const rhr=new Map(daily.filter(d=>d.rhr>0).map(d=>[d.date,d.rhr])),dates=[...rhr.keys()].sort(),sport=new Map();
 for(const a of activities){const k=dayKey(a.start,tz);sport.set(k,(sport.get(k)||0)+(a.end-a.start)/MIN);}
 return rows.map(d=>{
  const prev=dates.filter(x=>x<d.date&&x>=addDays(d.date,-28)).map(x=>rhr.get(x)),base=prev.length>=7?median(prev):null;
  const rhrDelta=rhr.has(d.date)&&base!=null?rhr.get(d.date)-base:null,min=Math.round(sport.get(d.date)||0),before=Math.round(sport.get(addDays(d.date,-1))||0);
  const hb=nights.filter(x=>x<d.date&&x>=addDays(d.date,-28)).map(x=>hrv.get(x)),hrvBase=hb.length>=7?median(hb):null;
  const hrvRatio=hrv.has(d.date)&&hrvBase?hrv.get(d.date)/hrvBase:null;
  const type=rhrDelta!=null&&rhrDelta>=BASAL.rhr?'rhr':hrvRatio!=null&&hrvRatio<=BASAL.hrv?'hrv':min>=BASAL.sport?'sport':before>=BASAL.after?'after':'normal';
  return {...d,rhrDelta,hrvRatio,sport:min,type};
 });
}
// Längster Stundenblock, in dem die Tagesart mindestens 10 Prozentpunkte in Richtung ihres Unterschieds vom Normalen abweicht.
function window(hours,base,sign){
 let best=null,start=null;
 for(let h=0;h<=24;h++){
  const ok=h<24&&hours[h]!=null&&(hours[h]-(base[h]??0))*sign>=BASAL.windowPP;
  if(ok&&start==null)start=h;
  if(!ok&&start!=null){if(!best||h-start>best.to-best.from)best={from:start,to:h};start=null;}
 }
 return best;
}
// Wechsel: mindestens 2 Tage in Folge 15 Prozentpunkte über oder unter dem Median der 14 Tage davor.
export function switches(rows){
 const out=[];let cur=null;
 const close=()=>{if(cur&&cur.days.length>=2)out.push({direction:cur.dir,start:cur.days[0].date,end:cur.days.at(-1).date,days:cur.days.length,
  median:pct(median(cur.days.map(d=>d.ratio))),base:pct(cur.base),types:Object.fromEntries(Object.keys(TYPES).map(k=>[k,cur.days.filter(d=>d.type===k).length]))});cur=null;};
 rows.forEach((d,i)=>{
  const prev=rows.slice(Math.max(0,i-BASAL.baseline),i),base=prev.length>=7?median(prev.map(x=>x.ratio)):null;
  const dev=base==null?0:d.ratio-base,dir=dev>=BASAL.step?'up':dev<=-BASAL.step?'down':null;
  if(dir&&cur?.dir===dir&&addDays(cur.days.at(-1).date,1)===d.date)cur.days.push(d);
  else{close();if(dir)cur={dir,base,days:[d]};}
 });
 close();return out;
}
export function basalNeed({treatments=[],daily=[],activities=[],sleeps=[]},{tz,now=Date.now()}={}){
 const all=classify(basalDays(treatments,tz),{daily,activities,sleeps,tz}),todayKey=dayKey(now,tz);
 const rows=all.filter(d=>d.minutes>=BASAL.minHours*60&&d.date!==todayKey);if(rows.length<BASAL.minRows)return null;
 const sum=list=>{const r=list.map(d=>d.ratio);return {n:list.length,median:median(r),low:quantile(r,.25),high:quantile(r,.75),
  hours:Array.from({length:24},(_,h)=>median(list.map(d=>d.hours[h]).filter(v=>v!=null)))};};
 const normal=sum(rows.filter(d=>d.type==='normal'));
 const types=Object.keys(TYPES).map(key=>{const list=rows.filter(d=>d.type===key);if(list.length<BASAL.minDays)return {key,label:TYPES[key],n:list.length};
  const s=sum(list),diff=key==='normal'||normal.median==null?null:s.median-normal.median;
  return {key,label:TYPES[key],n:s.n,median:pct(s.median),low:pct(s.low),high:pct(s.high),diff:pct(diff),
   window:diff==null||Math.abs(diff)<.05?null:window(s.hours,normal.hours,Math.sign(diff)),hours:s.hours.map(pct)};});
 const t=all.find(d=>d.date===todayKey);
 return {days:rows.map(d=>({date:d.date,ratio:pct(d.ratio),type:d.type,rhrDelta:d.rhrDelta,sport:d.sport})),types,switches:switches(rows).slice(-6),
  today:t?{type:t.type,label:TYPES[t.type],ratio:t.minutes>=180?pct(t.ratio):null,hours:Math.round(t.minutes/60),rhrDelta:t.rhrDelta}:null};
}
