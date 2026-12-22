// Momente im Verlauf: auffällige Anstiege und Tiefs, zu denen Haze einen möglichen Grund in den Daten findet.
// Nur im Rückblick (der Moment muss vorbei sein), nie als Alarm. Haze nennt einen Grund und was dafür spricht, keine Dosis.
import {MIN,HOUR,DAY,dayKey,minuteOfDay} from './time.mjs';
import {episodes} from './glucose.mjs';
import {compressionLows,exclude} from './artifacts.mjs';
import {mealList} from './meal.mjs';

export const MOMENT={rise:45,peak:170,settle:30*MIN,fat:25,lateFrom:2.5*HOUR,lateTo:7*HOUR,afterSport:12*HOUR,stack:2*HOUR,site:3*DAY};
const HARD=/strength|kraft|gym|hiit|interval|cross/i;
const manual=t=>t.type==='bolus'&&t.insulin>0&&t.event!=='Automatische Korrektur';

// Anstiege: vom Tiefpunkt bis zur Spitze, beendet, sobald der Wert 20 mg/dL unter die Spitze fällt oder eine Lücke kommt.
export function rises(entries){
 const out=[];let lo=null,hi=null;
 const close=()=>{if(lo&&hi&&hi.value-lo.value>=MOMENT.rise&&hi.value>=MOMENT.peak)out.push({start:lo.time,from:lo.value,end:hi.time,value:hi.value});};
 let prev=null;
 for(const e of entries){
  if(prev&&e.time-prev.time>20*MIN){close();lo=hi=null;}
  if(!lo||(!hi&&e.value<=lo.value))lo=e;
  else if(!hi){if(e.value-lo.value>=15)hi=e;}
  else if(e.value>=hi.value)hi=e;
  else if(hi.value-e.value>=20){close();lo=e;hi=null;}
  prev=e;
 }
 close();return out;
}

/** data wie analyze(); logged: Mahlzeiten aus Haze. Ergebnis nach Zeit: {kind,at,start,end,value,cause,why:[…],also:[…]}; cause null = kein Grund gefunden. */
export function moments(data,{logged=[],from=-Infinity,now=Date.now(),tz}={}){
 const glucose=(data.glucose||[]).filter(g=>g.time>=from-DAY&&g.time<=now),treatments=data.treatments||[],sleeps=data.sleeps||[],activities=data.activities||[];
 const meals=mealList(treatments,logged),boluses=treatments.filter(manual).sort((a,b)=>a.time-b.time);
 const sites=(data.deviceEvents||[]).filter(d=>d.type==='site').map(d=>d.time).sort((a,b)=>a-b);
 const pressed=compressionLows(glucose,{sleeps,treatments,tz}),clean=exclude(glucose,pressed),lows=episodes(clean,{below:70});
 const out=pressed.map(p=>({kind:'low',at:p.nadirTime,start:p.start,end:p.end,value:p.nadir,found:[['druck',{minutes:Math.round((p.end-p.start)/MIN)}]]}));
 const asleep=t=>sleeps.find(s=>t>=s.start&&t<s.end);
 for(const l of lows){
  const found=[],act=activities.filter(a=>a.start<l.start&&l.start-a.end<=MOMENT.afterSport&&a.end-a.start>=30*MIN&&!HARD.test(a.type||'')).at(-1);
  const recent=boluses.filter(b=>b.time<l.start&&l.start-b.time<=5*HOUR),pair=recent.find((b,i)=>i&&b.time-recent[i-1].time<=MOMENT.stack&&b.time-recent[i-1].time>=15*MIN&&!meals.some(m=>m.bolus?.time===b.time));
  if(pair)found.push(['stapel',{gap:Math.round((pair.time-recent[recent.indexOf(pair)-1].time)/MIN),at:pair.time}]);
  if(act)found.push(['lauf',{type:act.type??null,minutes:Math.round((act.end-act.start)/MIN),after:Math.max(0,Math.round((l.start-act.end)/MIN))}]);
  out.push({kind:'low',at:l.extremeTime,start:l.start,end:l.end,value:l.extreme,found});
 }
 for(const r of rises(clean)){
  const found=[],near=meals.filter(m=>m.time>=r.start-45*MIN&&m.time<=r.start+45*MIN),low=lows.find(l=>r.start>=l.start-10*MIN&&r.start-l.end<=45*MIN);
  if(low)found.push(['warten',{low:low.extreme}]);
  const meal=near[0];
  if(meal){
   // Mahlzeit erklärt den Anstieg. Auffällig nur, wenn der Bolus erst nach dem Beginn des Anstiegs kam.
   const late=meal.bolus&&(meal.bolus.time-r.start)/MIN;
   if(late>=10)found.push(['abstand',{late:Math.round(late)}]);
   else if(!low)continue;
  }else{
   const fat=meals.filter(m=>m.f>=MOMENT.fat&&r.end-m.time>=MOMENT.lateFrom&&r.start-m.time<=MOMENT.lateTo&&r.start>m.time).at(-1);
   if(fat)found.push(['pizza',{name:fat.name,fat:Math.round(fat.f),after:Math.round((r.end-fat.time)/MIN)}]);
   const s=asleep(r.start),woke=sleeps.find(x=>r.start>=x.end-20*MIN&&r.start<=x.end+45*MIN),m=minuteOfDay(r.start,tz),fasting=!meals.some(x=>x.time<r.start&&r.start-x.time<4*HOUR);
   const act=activities.find(a=>r.start>=a.start-10*MIN&&r.start<=a.end+15*MIN&&HARD.test(a.type||''));
   if(act)found.push(['kraft',{type:act.type}]);
   if(woke&&fasting)found.push(['auf',{after:Math.round((r.start-woke.end)/MIN)}]);
   else if(m>=120&&m<480&&fasting&&(s||!sleeps.length))found.push(['dawn',{}]);
   const site=sites.filter(t=>t<=r.start).at(-1);
   if(site&&r.start-site>=MOMENT.site)found.push(['kath',{days:Math.floor((r.start-site)/DAY)+1}]);
  }
  out.push({kind:'rise',at:r.end,start:r.start,end:r.end,value:r.value,from:r.from,found});
 }
 return out.filter(x=>x.at>=from&&x.end+MOMENT.settle<=now).sort((a,b)=>a.at-b.at)
  .map(({found,...x})=>({...x,cause:found[0]?.[0]??null,why:found[0]?.[1]??null,also:found.slice(1).map(([id,why])=>({id,why}))}));
}

/** Womit anfangen: der Grund, der an den meisten Tagen vorkam (mindestens drei). */
export function firstTopic(list,tz){
 const by=new Map();for(const m of list)if(m.cause)by.set(m.cause,(by.get(m.cause)||new Set()).add(dayKey(m.at,tz)));
 const best=[...by].map(([id,d])=>({id,days:d.size})).sort((a,b)=>b.days-a.days)[0];
 return best&&best.days>=3?best:null;
}
