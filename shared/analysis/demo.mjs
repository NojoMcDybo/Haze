// Simulierte Daten für den Entwicklermodus der iPhone-App: 98 Tage wie aus Health, Share und Tandem, bis jetzt.
// Baut auf synthetic.mjs auf und ergänzt, was die App zusätzlich zeigt: Ruhepuls je Tag mit zwei Infekt-Phasen (Ruhepuls +6,
// Glukose höher), Puls in Trainings, ein Spaziergang mittags (Puls um 100, Zucker sinkt leicht), Pfeile, und Basal alle 5 min
// nach den Control-IQ-Regeln auf einem Tagesprofil, mit etwa 15 % Abweichung (die echte Pumpe rechnet mit aktivem Insulin).
// Garmin-Werte wie aus Garmin Connect: HRV je Nacht (Infekt −12, nach langem Training −9), Stress und Body Battery der letzten 3 Tage.
// Keine echten Messwerte.
import {synthetic} from './synthetic.mjs';
import {MIN,HOUR,dayKey,dayStart,minuteOfDay} from './time.mjs';
import {rng} from './stats.mjs';
import {predict30,decide,CIQ} from './controliq.mjs';
const FACTOR={stop:0,decrease:.4,profile:1,increase:1.8};
export const profileAt=h=>h<3?.7:h<8?.95:h<22?.8:.75;
const trendOf=s=>s>3?'DoubleUp':s>2?'SingleUp':s>1?'FortyFiveUp':s>-1?'Flat':s>-2?'FortyFiveDown':s>-3?'SingleDown':'DoubleDown';

export function demoData({now=Date.now(),tz='Europe/Berlin',days=98,seed=42}={}){
 const s=synthetic({days,end:now,tz,seed,body:true,longterm:true});
 const keys=[...new Set(s.daily.map(d=>d.date))],sick=new Set([...keys.slice(-62,-57),...keys.slice(-12,-9)]);
 const r=rng(seed+5000),walkAt=k=>dayStart(k,tz)+(12.5+((k.charCodeAt(9)*7)%10)/20)*HOUR,WALK=25*MIN;
 const walk=t=>{const x=t-walkAt(dayKey(t,tz));return x>=0&&x<WALK+40*MIN?x:null;};
 const glucose=s.glucose.map(e=>{const k=dayKey(e.time,tz),x=walk(e.time);let v=e.value+(sick.has(k)?22:0);
  if(x!=null)v-=x<WALK?12*x/WALK:12*(1-(x-WALK)/(40*MIN));return {...e,value:Math.round(Math.max(40,Math.min(400,v))),source:'simulation'};});
 glucose.forEach((e,i)=>{const p=glucose[i-3];if(p&&e.time-p.time<=20*MIN)e.trend=trendOf((e.value-p.value)/((e.time-p.time)/MIN));});
 const daily=s.daily.map((d,i)=>({...d,rhr:52+((i*37)%5-2)+(sick.has(d.date)?6:0)}));
 const hr=s.hr.map(h=>{const a=s.activities.find(x=>h.time>=x.start&&h.time<x.end);
  const x=walk(h.time);if(x!=null&&x<WALK)return {time:h.time,bpm:96+Math.round(r()*10)};
  return a?{time:h.time,bpm:a.avgHr+((h.time/MIN)%9-4)}:sick.has(dayKey(h.time,tz))?{...h,bpm:h.bpm+7}:h;});
 const treatments=s.treatments.filter(t=>t.type!=='basal').map(t=>({...t,source:'pump',event:t.event??(t.type==='bolus'?'Bolus':null)}));
 const modes=treatments.filter(t=>t.type==='sleep_mode'||t.type==='exercise_mode');
 const modeAt=t=>{const m=modes.filter(x=>x.time<=t&&x.time+x.duration*MIN>t);return m.some(x=>x.type==='exercise_mode')?'exercise':m.length?'sleep':'normal';};
 let lastAuto=-Infinity,iob=0;
 for(let t=Math.ceil(glucose[0].time/(5*MIN))*5*MIN;t<=now;t+=5*MIN){
  const p=predict30(glucose,t);if(!p)continue;
  const mode=modeAt(t),order=['stop','decrease','profile','increase'],rule=order.indexOf(decide(p.predicted,mode)),profile=profileAt(minuteOfDay(t,tz)/60);
  const action=r()<.15?order[Math.max(0,Math.min(3,rule+(r()<.5?-1:1)))]:order[rule];
  treatments.push({type:'basal',time:t,rate:Math.round(profile*FACTOR[action]*100)/100,profile,duration:5,event:'Basal',notes:action==='stop'?'Pause':'Control-IQ',source:'pump'});
  if(mode!=='sleep'&&p.predicted>CIQ.autoAbove&&t-lastAuto>=CIQ.autoEvery){const u=Math.round((p.now-110)/40*.6*10)/10;
   if(u>0){treatments.push({type:'bolus',time:t,insulin:u,event:'Automatische Korrektur',source:'pump'});lastAuto=t;iob=u;}}
 }
 treatments.sort((a,b)=>a.time-b.time);
 const b=treatments.filter(t=>t.type==='basal').at(-1),m=modeAt(now);
 const status={time:b.time,iob:{value:Math.round((iob+1.1)*10)/10,time:b.time-40*MIN},basal:{rate:b.rate,profile:b.profile,source:b.notes,time:b.time},
  mode:{text:{sleep:'Schlaf',exercise:'Sport'}[m]??'Normal',since:now-2*HOUR},closedLoop:true};
 const sport=new Set(s.activities.filter(a=>a.end-a.start>=60*MIN).map(a=>dayKey(a.start,tz)));
 const sleeps=s.sleeps.map((x,i)=>{const prev=keys[keys.indexOf(x.night)-1];return {...x,source:'garmin',hrv:Math.round(55+((i*13)%7-3)-(sick.has(x.night)?12:0)-(sport.has(prev)?9:0))};});
 const series=s.series.filter(x=>(x.kind==='stress'||x.kind==='body_battery')&&x.time>=now-3*24*HOUR&&x.time<=now);
 return {data:{glucose,hr,daily,sleeps,series,activities:s.activities,treatments,deviceEvents:s.deviceEvents},status,sick:[...sick]};
}
