// Verlauf auf „Jetzt“ (iPhone, Runde 7): Glukose der letzten 48 h zum Wischen, dazu Schlaf mit Phasen und Training
// (im Graphen) sowie Essen und Bolus (Spur darunter). Nur Anzeige: Haze zeigt, was war, und rechnet daraus nichts.
import {HOUR,MIN} from './time.mjs';
import {mealList} from './meal.mjs';

const AUTO='Automatische Korrektur';

export function timeline(data,{nights=[],logged=[],now=Date.now(),hours=48}={}){
 const from=now-hours*HOUR,treatments=data?.treatments||[];
 const glucose=(data?.glucose||[]).filter(g=>g.time>=from&&g.time<=now+5*MIN).map(g=>[g.time,Math.round(g.value)]);
 const sleep=(nights||[]).filter(n=>n&&n.end>from&&n.start<now).map(n=>({start:n.start,end:n.end,
  asleep:Math.round(n.stages.reduce((m,[a,b,st])=>m+(st!=='awake'?b-a:0),0)/MIN),stages:n.stages.map(([a,b,st])=>({start:a,end:b,stage:st}))}));
 const boluses=treatments.filter(t=>t.type==='bolus'&&t.insulin>0&&t.time>=from&&t.time<=now)
  .sort((a,b)=>a.time-b.time).map(t=>({time:t.time,insulin:Math.round(t.insulin*100)/100,auto:t.event===AUTO}));
 const meals=mealList(treatments,logged,{from,to:now+HOUR}).map(m=>({id:m.id,time:m.time,name:m.name,kh:m.kh??null}));
 const workouts=(data?.activities||[]).filter(a=>a.end>from&&a.start<now).sort((a,b)=>a.start-b.start).map(a=>({start:a.start,end:a.end,type:a.type??null}));
 return {glucose,nights:sleep,boluses,meals,workouts};
}
