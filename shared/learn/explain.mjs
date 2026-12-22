// Momente und Themen für die App als fertige Sätze. Zwei Teile, die in der App getrennt aussehen: Fakten aus den eigenen
// Daten (title, span, why) und allgemeines Wissen (Thema, Tipps). Keine Mengen, keine Dosis.
import {MIN,addDays,dayKey,dayStart,minuteOfDay} from '../analysis/time.mjs';
import {moments,firstTopic} from '../analysis/moments.mjs';
import {T,Q,EV,A} from './topics.mjs';

const pad=n=>String(n).padStart(2,'0'),hhmm=m=>pad(Math.floor(m/60))+':'+pad(Math.round(m%60));
const clock=(t,tz)=>hhmm(minuteOfDay(t,tz));
const spell=m=>m<60?`${m} Minuten`:m<90?'gut einer Stunde':`${Math.round(m/60)} Stunden`;
// Was sonst infrage kommt, wenn der Grund nicht passt oder Haze keinen findet: nur Themen, die man selbst weiß.
const OTHER={rise:['kraft','krank','schlaf','pizza','kath','dawn'],low:['lauf','alk','stapel','sauna','druck']};
const ASK={kraft:'Hart trainiert',krank:'Ich werde krank',schlaf:'Kurz geschlafen',lauf:'Lange Sport gemacht',alk:'Alkohol getrunken',stapel:'Zweimal korrigiert',sauna:'Sauna oder heißes Bad',druck:'Auf dem Sensor gelegen',pizza:'Fettig gegessen',kath:'Katheter schon älter',dawn:'Im Schlaf gestiegen'};

const WHY={
 abstand:(w)=>`Der Bolus kam ${w.late} Minuten nach Beginn des Anstiegs.`,
 pizza:(w)=>`${w.name} mit ${w.fat} g Fett, ${spell(w.after)} vor der Spitze.`,
 druck:()=>'Es war Nacht. Der Wert fiel steil und sprang gleich wieder zurück.',
 auf:(w,m,tz)=>`Beginn um ${clock(m.start,tz)}, rund ums Aufwachen. Vier Stunden davor kein Essen eingetragen.`,
 dawn:(w,m,tz)=>`Beginn um ${clock(m.start,tz)}, vor dem Aufwachen. Vier Stunden davor kein Essen eingetragen.`,
 warten:(w)=>`Kurz davor warst du bei ${Math.round(w.low)} mg/dL.`,
 stapel:(w,m,tz)=>`Zweimal Insulin kurz hintereinander, um ${clock(w.at-w.gap*MIN,tz)} und um ${clock(w.at,tz)}.`,
 lauf:(w)=>w.after<30?`Du hattest gerade ${w.minutes} Minuten Sport gemacht.`:`${w.minutes} Minuten Sport, ${spell(w.after)} vorher beendet.`,
 kraft:()=>'Der Anstieg begann bei einem harten Training.',
 kath:(w)=>`Dein Katheter war an Tag ${w.days}.`,
};
export function explain(m,tz){
 const others=[...new Set([...m.also.map(a=>a.id),...OTHER[m.kind]])].filter(id=>id!==m.cause);
 return {id:`${m.kind}:${m.start}`,kind:m.kind,start:m.start,end:m.end,title:m.kind==='rise'?`Anstieg um ${Math.round(m.value-m.from)}`:`Tief bis ${Math.round(m.value)}`,
  span:`${clock(m.start,tz)} bis ${clock(m.end,tz)}`,cause:m.cause,why:m.cause?WHY[m.cause](m.why,m,tz):null,others:others.slice(0,5).map(id=>({id,label:ASK[id]??T[id].t}))};
}
/** Momente der letzten Stunden für „Jetzt“ und das häufigste Thema der letzten Tage für die Auswertung. */
export function learnNow(data,{logged=[],now=Date.now(),tz,hours=48,days=14}={}){
 const from=dayStart(addDays(dayKey(now,tz),1-days),tz),all=moments(data,{logged,from,now,tz}),first=firstTopic(all,tz);
 let often=null;
 if(first){
  const mine=all.filter(m=>m.cause===first.id),of=new Set(data.glucose.filter(g=>g.time>=from&&g.time<=now).map(g=>dayKey(g.time,tz))).size;
  const rises=mine.filter(m=>m.kind==='rise'),mean=rises.length?Math.round(rises.reduce((s,m)=>s+m.value-m.from,0)/rises.length):null;
  often={id:first.id,title:T[first.id].t,text:`An ${first.days} von ${of} Tagen${mean?`, im Mittel um ${mean} mg/dL`:''}`};
 }
 return {moments:all.filter(m=>m.end>=now-hours*60*MIN).map(m=>explain(m,tz)),often};
}

// Monotone kubische Interpolation (Fritsch-Carlson): keine erfundenen Überschwinger zwischen den Stützpunkten.
export function curve(P){
 const n=P.length,d=[],m=[];for(let i=0;i<n-1;i++)d[i]=(P[i+1][1]-P[i][1])/(P[i+1][0]-P[i][0]);
 m[0]=d[0];m[n-1]=d[n-2];for(let i=1;i<n-1;i++)m[i]=d[i-1]*d[i]<=0?0:2/(1/d[i-1]+1/d[i]);
 return t=>{if(t<=P[0][0])return P[0][1];if(t>=P[n-1][0])return P[n-1][1];
  let i=0;while(t>P[i+1][0])i++;const h=P[i+1][0]-P[i][0],s=(t-P[i][0])/h,a=s*s,b=a*s;
  return P[i][1]*(2*b-3*a+1)+m[i]*h*(b-2*a+s)+P[i+1][1]*(3*a-2*b)+m[i+1]*h*(b-a);};
}
const wrap=m=>hhmm(((m%1440)+1440)%1440);
const when=(x,t)=>x.ax?`Tag ${t}`:x.c!=null?wrap(x.c+t):t===0?'Start':(t<0?'−':'+')+(Math.abs(t)<60?`${Math.abs(t)} min`:`${Math.floor(Math.abs(t)/60)}${Math.abs(t)%60?':'+pad(Math.abs(t)%60):''} h`);
function ticks(x){
 if(x.ax)return x.ax.map(([t,label])=>({t,label}));
 const [a,b]=x.r,len=b-a,step=len>1000?360:len>500?180:len>=200?60:30,o=x.c||0,out=[];
 for(let t=Math.ceil((a+o)/step)*step-o;t<=b;t+=step)out.push({t,label:x.c!=null?wrap(t+o):t===0?'0':t%60?`${t} min`:`${t/60} h`});
 return out;
}
/** Alle Themen für die App: Kurven schon ausgerechnet, Quellen als Titel und Adresse. */
export function topics(){
 const link=k=>({title:Q[k][0],url:Q[k][1]});
 return Object.entries(T).map(([id,x])=>({id,title:x.t,sub:x.s,level:EV[x.ev],from:x.r[0],to:x.r[1],ticks:ticks(x),why:x.w,person:x.p,reports:x.x??null,
  options:x.o.map(o=>{const f=curve(o.v),n=58;return {name:o.n,points:Array.from({length:n+1},(_,i)=>{const t=x.r[0]+(x.r[1]-x.r[0])*i/n;return [Math.round(t*100)/100,Math.round(f(t)*10)/10];}),
   marks:o.m.map(([t,title,text])=>({t,value:Math.round(f(t)),at:when(x,t),title,text}))};}),
  sources:x.src.map(link),reportLinks:(x.exp||[]).map(link),tips:A[id].map(([title,text])=>({title,text})),emergency:!!x.sos}));
}
