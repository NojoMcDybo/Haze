// Mahlzeit im Verlauf: Glukose ab 30 min vorher, Bolus aus dem Tandem-Export, Aufnahme-Schema, ähnliche Mahlzeiten, Kennzahlen.
// Zeigt nur, was war. Keine Dosis, keine Bewertung, keine Übergabe an Pumpe oder Rechner (MDCG 2019-11).
import {MIN,HOUR} from './time.mjs';
import {RANGES} from './glucose.mjs';

// Aufnahme-Schema wie Daedalos engine/curves.js (Gamma-Form; KH-Spitze später mit Fett und Eiweiß, Smart 2013;
// Eiweiß über 2–3 h, Boirie 1997; Fett flach über 3–5 h, Dauer ohne geprüfte Quelle). Schema zum Verstehen, keine Messung.
const shape=(t,tp,k)=>t<=0?0:Math.pow(t/tp,k)*Math.exp(k*(1-t/tp));
const K={kh:2.5,ew:3,f:4},area={};
const norm=(tp,k)=>(area[`${tp}:${k}`]??=Array.from({length:900},(_,t)=>shape(t,tp,k)).reduce((a,b)=>a+b,0));
const peakOf=m=>({kh:Math.min(90,30+.8*(m.f||0)+.3*(m.ew||0)),ew:75+(m.f||0),f:210});
/** Aufnahme in g/h, t in Minuten ab dem Essen. m: { kh, ew, f } in g. */
export function absorption(m,t){
 const tp=peakOf(m),out={kh:0,ew:0,f:0};
 for(const k of Object.keys(out))if(m[k]>0)out[k]=m[k]*shape(t,tp[k],K[k])/norm(tp[k],K[k])*60;
 return out;
}

export const BEFORE=30*MIN,STEP=5*MIN;
// Bolus gehört zur Mahlzeit, wenn er höchstens 45 min davor oder danach abgegeben wurde (Spritz-Ess-Abstand oder nachträglich).
export const BOLUS_WINDOW=45*MIN;
const isBolus=t=>t.type==='bolus'&&t.insulin>0;
const manual=t=>isBolus(t)&&t.event!=='Automatische Korrektur';

/**
 * Mahlzeiten aus Haze (eingetragen) und Pumpe (KH am Bolus), Pumpen-KH ohne eigenen Eintrag als eigene Mahlzeit.
 * logged: [{ id, time, name, kh, f, ew, kcal, items? }]. Ein Bolus wird höchstens einer Mahlzeit zugeordnet (der nächsten).
 */
export function mealList(treatments=[],logged=[],{from=-Infinity,to=Infinity}={}){
 const boluses=treatments.filter(manual).sort((a,b)=>a.time-b.time),used=new Set();
 const meals=logged.filter(m=>Number.isFinite(m?.time)).map(m=>({...m,source:'haze'}));
 // Pumpen-KH ohne Haze-Eintrag in der Nähe: eigene Mahlzeit; mit Eintrag: nur Bolus dazu.
 for(const b of boluses)if(b.carbs>0&&!meals.some(m=>m.source==='haze'&&Math.abs(m.time-b.time)<=BOLUS_WINDOW))
  meals.push({id:'pump:'+(b.id??b.time),time:b.time,name:'Mahlzeit',kh:b.carbs,f:null,ew:null,kcal:null,source:'pump'});
 meals.sort((a,b)=>a.time-b.time);
 for(const m of meals){
  // Pumpen-Mahlzeit: ihr eigener Bolus (kein Haze-Eintrag kann ihn greifen, gleiches Fenster); sonst der nächste freie, bevorzugt mit KH.
  const b=m.source==='pump'?boluses.find(b=>b.time===m.time&&!used.has(b))
   :boluses.filter(b=>!used.has(b)&&Math.abs(b.time-m.time)<=BOLUS_WINDOW).sort((a,b)=>((b.carbs>0)-(a.carbs>0))||Math.abs(a.time-m.time)-Math.abs(b.time-m.time))[0];
  if(b)used.add(b);
  m.bolus=b?{time:b.time,insulin:b.insulin,carbs:b.carbs??null,ratio:b.ratio??null,isf:b.isf??null}:null;
 }
 return meals.filter(m=>m.time>=from&&m.time<to);
}

// Glukose nahe t (± halber Abstand + 2,5 min), sonst null; glucose sortiert.
function at(glucose,t,tol=7.5*MIN){
 let lo=0,hi=glucose.length-1,best=null;
 while(lo<=hi){const mid=(lo+hi)>>1;if(glucose[mid].time<t)lo=mid+1;else hi=mid-1;}
 for(const i of [lo-1,lo])if(glucose[i]&&Math.abs(glucose[i].time-t)<=tol&&(!best||Math.abs(glucose[i].time-t)<Math.abs(best.time-t)))best=glucose[i];
 return best?.value??null;
}
const words=m=>new Set((m.items||[]).flatMap(i=>String(i.suche||i.name||'').toLowerCase().split(/[^a-zäöüß0-9]+/)).filter(w=>w.length>=3));
/** Ähnlich: teilt ein Wort der Bestandteile; ohne Bestandteile (Pumpe) KH ± 25 %. */
export function similarTo(m,o){
 if(o.id===m.id)return false;
 const a=words(m),b=words(o);
 if(a.size&&b.size)return [...a].some(w=>b.has(w));
 return !a.size&&!b.size&&m.kh>0&&o.kh>0&&Math.abs(o.kh-m.kh)<=.25*m.kh;
}

/**
 * Eine Mahlzeit über hours Stunden (2–4): Punkte, Bolusse im Fenster, Schema-Kurven, Mittel ähnlicher Mahlzeiten, Kennzahlen.
 * glucose: [{ time, value }] sortiert; meals: mealList(); id: Mahlzeit.
 */
export function mealView(glucose,treatments,meals,id,hours=3){
 const m=meals.find(x=>x.id===id);if(!m)return null;
 const h=Math.min(4,Math.max(2,hours)),from=m.time-BEFORE,to=m.time+h*HOUR;
 const points=glucose.filter(g=>g.time>=from&&g.time<=to).map(g=>[g.time,Math.round(g.value)]);
 const boluses=treatments.filter(t=>isBolus(t)&&t.time>=from&&t.time<=to).map(t=>({time:t.time,insulin:t.insulin,auto:t.event==='Automatische Korrektur'}));
 const grid=[];for(let t=-BEFORE;t<=h*HOUR;t+=STEP)grid.push(t);
 const macros={kh:m.kh||0,ew:m.ew||0,f:m.f||0};
 const curves=grid.map(t=>{const a=absorption(macros,t/MIN);return [m.time+t,r1(a.kh),r1(a.ew),r1(a.f)];});
 // Mittel aus ähnlichen Mahlzeiten mit Glukose, je Rasterpunkt mindestens zwei Werte.
 const sims=meals.filter(o=>similarTo(m,o)&&at(glucose,o.time)!=null);
 const ghost=sims.length>=2?grid.map(t=>{const v=sims.map(o=>at(glucose,o.time+t)).filter(x=>x!=null);return v.length>=2?[m.time+t,Math.round(v.reduce((s,x)=>s+x,0)/v.length)]:null;}).filter(Boolean):[];
 return {meal:m,hours:h,points,boluses,curves,similar:{n:ghost.length?sims.length:0,names:sims.slice(-3).map(o=>o.name),points:ghost,
  // Kennzahlen des Mittels: für die Ansicht direkt nach dem Eintragen, bevor eigene Werte da sind (Spitze, später, im Ziel „ähnliche“).
  tiles:ghost.length?tiles(ghost.map(([time,value])=>({time,value})),m.time,h):null},tiles:tiles(glucose,m.time,h)};
}

// Anstieg und Spitze in den ersten 2,5 h; späterer Anstieg danach nur, wenn er sich vom Tal davor um ≥ 15 mg/dl abhebt.
export const LATE=150*MIN;
export function tiles(glucose,t0,h){
 const start=at(glucose,t0,10*MIN),end=t0+h*HOUR,win=glucose.filter(g=>g.time>=t0&&g.time<=end);
 if(start==null||win.length<3)return {start,rise:null,peak:null,late:null,inRange:null};
 const early=win.filter(g=>g.time<=t0+LATE),peak=early.reduce((a,g)=>g.value>a.value?g:a,early[0]);
 let late=null;
 if(end>t0+LATE){
  const after=win.filter(g=>g.time>peak.time&&g.time>t0+LATE);
  if(after.length){
   const top=after.reduce((a,g)=>g.value>a.value?g:a,after[0]),valley=Math.min(...win.filter(g=>g.time>peak.time&&g.time<top.time).map(g=>g.value),top.value);
   if(top.value-valley>=15)late={value:Math.round(top.value),after:Math.round((top.time-t0)/MIN)};
  }
 }
 const n=win.filter(g=>g.value>=RANGES.low&&g.value<=RANGES.high).length;
 return {start:Math.round(start),rise:Math.round(peak.value-start),peak:{value:Math.round(peak.value),after:Math.round((peak.time-t0)/MIN)},late,inRange:Math.round(n/win.length*100)};
}
const r1=x=>Math.round(x*10)/10;

/** Fett-Protein-Einheiten als reine Nährwertgröße: (Fett·9 + Eiweiß·4) / 100 kcal. Kein Insulin- oder Zeitbezug. */
export const fpe=(f,ew)=>Math.round(((f||0)*9+(ew||0)*4)/10)/10;
