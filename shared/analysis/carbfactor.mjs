// KH-Faktor (g KH je Einheit), wie er sich aus den eingetragenen Mahlzeiten ergibt: gebolt (KH / Bolus) und laut Verlauf danach
// (KH / Insulin, das nach 3 h gebraucht war), getrennt nach Belastung des Tages wie der Basalbedarf je Tagesart.
// Nur Anzeige. Haze rechnet daraus keine Einheiten und gibt keinen Rat. Nur privat (Grenze zum Medizinprodukt, MDCG 2019-11).
import {MIN,HOUR,DAY,dayKey,minuteOfDay,addDays} from './time.mjs';
import {median} from './stats.mjs';
import {BASAL} from './basal.mjs';
export const FACTOR={days:14,after:3*HOUR,high:70,minMeals:3,tol:10*MIN};
const r1=x=>Math.round(x*10)/10;
const near=(glucose,t)=>{let best=null;for(const g of glucose)if(Math.abs(g.time-t)<=FACTOR.tol&&(!best||Math.abs(g.time-t)<Math.abs(best.time-t)))best=g;return best?.value??null;};

/** Belastung am Tag von t bis t: Garmin-Trainingslast der Aktivitäten; ohne Last zählen die Minuten (ab 30 wie ein Sporttag). */
export function loadAt(activities=[],t,tz){
 const day=dayKey(t,tz),acts=activities.filter(a=>a.start<=t&&dayKey(a.start,tz)===day);
 const loads=acts.map(a=>a.load).filter(x=>x>0),minutes=Math.round(acts.reduce((s,a)=>s+(a.end-a.start)/MIN,0));
 const load=loads.length?Math.round(loads.reduce((s,x)=>s+x,0)):null,top=acts.sort((a,b)=>(b.end-b.start)-(a.end-a.start))[0];
 const h=top?minuteOfDay(top.start,tz)/60:null;
 return {load,minutes,high:load!=null?load>=FACTOR.high:minutes>=BASAL.sport,
  top:top?{type:top.type??null,minutes:Math.round((top.end-top.start)/MIN),part:h<11?'Morgen':h<14?'Mittag':h<18?'Nachmittag':'Abend'}:null};
}

/**
 * Eine Mahlzeit: gebolt = KH / Bolus; laut Verlauf = KH / (Bolus + automatische Korrekturen in 3 h + (Glukose nach 3 h − davor) / ISF).
 * ISF aus der Bolusanfrage der Pumpe. Ohne ISF, Glukose oder bei weniger als 0,3 E Bedarf bleibt „laut Verlauf“ leer.
 */
export function mealFactor(m,glucose,treatments,{isf=null}={}){
 const b=m.bolus;if(!(m.kh>0)||!(b?.insulin>0))return null;
 const bolused=r1(m.kh/b.insulin),s=b.isf??isf,g0=near(glucose,m.time),g3=near(glucose,m.time+FACTOR.after);
 const auto=treatments.filter(t=>t.type==='bolus'&&t.event==='Automatische Korrektur'&&t.time>b.time&&t.time<=m.time+FACTOR.after).reduce((x,t)=>x+t.insulin,0);
 const need=s>0&&g0!=null&&g3!=null?b.insulin+auto+(g3-g0)/s:null;
 return {bolused,after:need>=.3?r1(m.kh/need):null,auto:Math.round(auto*100)/100};
}

/** Schätzung jetzt aus den letzten 14 Tagen, Gruppe nach heutiger Belastung (ab 3 Mahlzeiten, sonst alle), 7 Tagesbalken, Pumpenfaktor. */
export function carbFactor(meals,{glucose=[],treatments=[],activities=[],tz,now=Date.now()}={}){
 const pump=treatments.filter(t=>t.type==='bolus'&&t.ratio>0&&t.time<=now).at(-1)??null,isf=treatments.filter(t=>t.isf>0&&t.time<=now).at(-1)?.isf??null;
 const rows=meals.filter(m=>m.time>now-FACTOR.days*DAY&&m.time<=now-FACTOR.after).map(m=>{const f=mealFactor(m,glucose,treatments,{isf});
  return f&&{time:m.time,day:dayKey(m.time,tz),value:f.after??f.bolused,high:loadAt(activities,m.time,tz).high};}).filter(Boolean);
 const today=loadAt(activities,now,tz),group=rows.filter(r=>r.high===today.high),use=group.length>=FACTOR.minMeals?group:rows;
 const k=dayKey(now,tz),days=[];
 for(let i=6;i>=0;i--){const d=addDays(k,-i),v=rows.filter(r=>r.day===d).map(r=>r.value);
  days.push({day:d,value:v.length?r1(median(v)):null,high:i?rows.some(r=>r.day===d&&r.high):today.high,today:!i});}
 return {value:use.length>=FACTOR.minMeals?r1(median(use.map(r=>r.value))):null,n:use.length,split:use===group,load:today,
  pump:pump?r1(pump.ratio):null,isf:isf!=null,days};
}
