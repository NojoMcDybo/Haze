// Tandem Source direkt (ohne PC): Der Server liefert die Pumpenereignisse schon entschlüsselt (GET api/reports/bff/pump-logs).
// Hier werden daraus Haze-Behandlungen. Codes und Feldnamen aus tconnectsync 3.0.3 (eventparser/events.py), Schlüssel normalisiert wie dort.
import {offset,MIN} from '../analysis/time.mjs';
const norm=o=>Object.fromEntries(Object.entries(o||{}).map(([k,v])=>[k.toLowerCase().replace(/[^a-z0-9]/g,''),v]));
// Die Pumpe schreibt Ortszeit ohne Zone ("2026-12-16T10:05:00").
export function localToUtc(s,tz){const g=Date.parse(String(s).replace(/(Z|[+-]\d\d:?\d\d)$/,'')+'Z');return Number.isFinite(g)?g-offset(g-offset(g,tz),tz):null;}
export const CODES={suspend:11,resume:12,bolus:20,cartridge:33,cannula:61,bolusRequest:64,bolusRequest2:65,userMode:229,pcm:230,basal:279,bolusDelivery:280};
const BASAL_SOURCE=['Pause','Profil','Temporär','Control-IQ','Temporär + Control-IQ'];
const MODE=[null,'sleep_mode','exercise_mode','eating_soon'],MODE_TEXT=['Normal','Schlaf','Sport','Bald essen'];
const num=v=>v==null||v===''?null:Number.isFinite(Number(v))?Number(v):null;
const r2=x=>Math.round(x*100)/100;

export function pumpData(events,{tz}={}){
 const seen=new Set(),list=[];
 for(const e of events||[]){
  const key=`${e?.sequenceGroup}:${e?.sequenceNumber}`,time=e&&localToUtc(e.pumpDateTime,tz);
  if(time==null||seen.has(key))continue;seen.add(key);list.push({code:Number(e.eventCode),seq:e.sequenceNumber,time,p:norm(e.eventProperties)});
 }
 list.sort((a,b)=>a.time-b.time||a.seq-b.seq);
 const end=list.at(-1)?.time??null,treatments=[],deviceEvents=[],of=c=>list.filter(e=>e.code===c);
 const id=e=>`tandem:${e.code}:${e.seq}`;
 // Zeitabschnitte (Basal, Modus) laufen bis zum nächsten Ereignis derselben Art, der letzte bis zum Datenende.
 const spans=(rows,f)=>rows.forEach((e,i)=>{const to=rows[i+1]?.time??end;f(e,Math.max(0,Math.round((to-e.time)/MIN)));});
 spans(of(CODES.basal),(e,duration)=>{const src=num(e.p.commandedratesource),rate=num(e.p.commandedrate);
  if(rate!=null)treatments.push({id:id(e),time:e.time,type:'basal',event:'Basal',rate:r2(rate/1000),duration,profile:num(e.p.profilebasalrate)!=null?r2(e.p.profilebasalrate/1000):null,notes:BASAL_SOURCE[src]??null,source:'pump'});});
 spans(of(CODES.userMode),(e,duration)=>{const type=MODE[num(e.p.currentusermode)];if(type)treatments.push({id:id(e),time:e.time,type,event:MODE_TEXT[e.p.currentusermode],duration,source:'pump'});});
 const carbs=new Map(of(CODES.bolusRequest).filter(e=>num(e.p.carbamount)>0).map(e=>[e.p.bolusid,num(e.p.carbamount)]));
 // Faktor und ISF, mit denen die Pumpe den Bolus gerechnet hat (LidBolusRequestedMsg1/2); am echten Export ungeprüft.
 // shortcut: Tandem speichert den Faktor vermutlich ×1000 (wie die Basalrate); Werte über 200 werden geteilt, bis ein echter Export das klärt.
 const ratio=new Map(of(CODES.bolusRequest).filter(e=>num(e.p.carbratio)>0).map(e=>{const v=num(e.p.carbratio);return [e.p.bolusid,v>200?v/1000:v];}));
 const isf=new Map(of(CODES.bolusRequest2).filter(e=>num(e.p.isf)>0).map(e=>[e.p.bolusid,num(e.p.isf)]));
 const auto=new Set(of(CODES.bolusDelivery).filter(e=>num(e.p.bolussource)===7).map(e=>e.p.bolusid));
 for(const e of of(CODES.bolus)){const u=num(e.p.insulindelivered);if(!(u>0))continue;
  treatments.push({id:id(e),time:e.time,type:'bolus',event:auto.has(e.p.bolusid)?'Automatische Korrektur':'Bolus',insulin:r2(u),carbs:carbs.get(e.p.bolusid)??null,ratio:ratio.get(e.p.bolusid)??null,isf:isf.get(e.p.bolusid)??null,source:'pump'});}
 for(const e of of(CODES.suspend))treatments.push({id:id(e),time:e.time,type:'suspend',event:'Pause',source:'pump'});
 for(const e of of(CODES.resume))treatments.push({id:id(e),time:e.time,type:'resume',event:'Fortgesetzt',source:'pump'});
 for(const [c,type] of [[CODES.cartridge,'cartridge'],[CODES.cannula,'site']])for(const e of of(c))deviceEvents.push({id:id(e),time:e.time,type,source:'pump'});
 treatments.sort((a,b)=>a.time-b.time);
 const last=c=>of(c).at(-1),b=last(CODES.basal),m=last(CODES.userMode),iob=of(CODES.bolus).filter(e=>num(e.p.iob)!=null).at(-1),pcm=last(CODES.pcm);
 const status=end==null?null:{time:end,
  iob:iob?{value:r2(num(iob.p.iob)),time:iob.time}:null,
  basal:b?{rate:r2(num(b.p.commandedrate)/1000),profile:num(b.p.profilebasalrate)!=null?r2(b.p.profilebasalrate/1000):null,source:BASAL_SOURCE[num(b.p.commandedratesource)]??null,time:b.time}:null,
  mode:m?{text:MODE_TEXT[num(m.p.currentusermode)]??null,since:m.time}:null,
  closedLoop:pcm?num(pcm.p.currentpcm)===3:null};
 return {treatments,deviceEvents,status};
}
