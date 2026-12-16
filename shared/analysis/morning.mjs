// Morgenmeldung: HRV, Ruhepuls, Schlaf der letzten Nacht und Insulin von gestern, je gegen den Median der 14 Tage davor.
// Nur Werte und Abweichungen, keine Bewertung oder Empfehlung. „deutlich“ = Abweichung ab der Schwelle je Größe.
import {HOUR,dayKey} from './time.mjs';
import {median} from './stats.mjs';

export const MORNING={base:14,week:7,off:{hrv:20,rhr:5,sleep:60,insulin:20}};
const sign=x=>x>0?'+':x<0?'−':'±';
const hm=m=>`${Math.floor(Math.abs(m)/60)}:${String(Math.round(Math.abs(m)%60)).padStart(2,'0')}`;

// Ein Eintrag je Größe: Wert heute, Vergleich mit den 14 davor, die letzten 7 im eigenen Bereich (0..1).
function row(key,series,{pct,format,unit}){
 if(series.length<2)return null;
 const today=series.at(-1),prev=series.slice(-1-MORNING.base,-1),base=median(prev);
 if(base==null||!(base>0))return null;
 const dev=Math.round((pct?(today/base-1)*100:today-base)*10)/10,lim=MORNING.off[key],off=Math.abs(dev)>=lim;
 const dir=Math.abs(dev)>=lim?(dev>0?'↑':'↓'):Math.abs(dev)>=lim/2?(dev>0?'↗':'↘'):'→';
 const span=series.slice(-1-MORNING.base),lo=Math.min(...span),hi=Math.max(...span);
 return {key,value:today,text:format(today),unit,dir,dev,devText:pct?`${sign(dev)}${Math.round(Math.abs(dev))} %`:key==='sleep'?`${sign(dev)}${hm(dev)}`:`${sign(dev)}${Math.round(Math.abs(dev))}`,
  off,week:series.slice(-MORNING.week).map(v=>hi>lo?(v-lo)/(hi-lo):.5)};
}

export function morning(data,{tz,now=Date.now(),maxAge=12*HOUR}={}){
 const sleeps=(data?.sleeps||[]).filter(s=>s.end<=now).sort((a,b)=>a.end-b.end),last=sleeps.at(-1);
 if(!last||now-last.end>maxAge)return null;
 const asleep=s=>(s.deep??0)+(s.light??0)+(s.rem??0);
 const hrv=sleeps.filter(s=>s.hrv>0).map(s=>s.hrv),rhr=(data.daily||[]).filter(d=>d.rhr>0&&d.date<=last.night).map(d=>d.rhr);
 // Insulin je Tag bis gestern: Bolus plus Basal (Rate × Dauer); nur Tage mit mindestens 20 h Basal-Aufzeichnung.
 const days=new Map(),day=k=>{if(!days.has(k))days.set(k,{u:0,min:0});return days.get(k);},todayKey=dayKey(now,tz);
 for(const t of data.treatments||[]){const k=dayKey(t.time,tz);if(k>=todayKey)continue;
  if(t.type==='bolus'&&t.insulin>0)day(k).u+=t.insulin;
  if(t.type==='basal'&&Number.isFinite(t.rate)&&t.duration>0){const d=day(k);d.u+=t.rate*t.duration/60;d.min+=t.duration;}}
 const insulin=[...days].filter(([,d])=>d.min>=20*60).sort((a,b)=>a[0]<b[0]?-1:1).map(([,d])=>Math.round(d.u*10)/10);
 const rows=[row('hrv',hrv,{pct:true,unit:'ms',format:v=>String(Math.round(v))}),row('rhr',rhr,{pct:false,unit:'bpm',format:v=>String(Math.round(v))}),
  row('sleep',sleeps.map(asleep).filter(m=>m>0),{pct:false,unit:'h',format:hm}),row('insulin',insulin,{pct:true,unit:'E',format:v=>String(Math.round(v))})].filter(Boolean);
 if(!rows.length)return null;
 // Eingeklappt zeigt iOS nur Text: Schriftzeichen statt Symbole; ♥ mit U+FE0E, damit es nicht als Emoji erscheint.
 const sym={hrv:'∿',rhr:'♥︎',sleep:'☾',insulin:'◆'};
 return {night:last.night,end:last.end,rows,
  body:rows.map(r=>`${sym[r.key]} ${r.text} ${r.dir}`).join('   ')+'\n'+rows.map(r=>r.devText).join('   ')};
}
