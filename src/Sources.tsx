import React,{useEffect,useRef,useState} from 'react';
import {TandemCard} from './Data';
// Datenquellen oben auf der Auswertung: Was ist verbunden, was fehlt, und die nächste Handlung direkt hier
// (anmelden, einrichten, importieren). Details und seltene Einstellungen bleiben unter Einstellungen › Daten.
const day=(t:any)=>t?new Date(t).toLocaleDateString('de-DE',{day:'2-digit',month:'2-digit'}):'—';
const time=(t:any)=>t?new Date(t).toLocaleTimeString('de-DE',{hour:'2-digit',minute:'2-digit'}):'—';
// Ring mit Haken wie in der iPhone-App: schließt sich beim Verbinden, dann zeichnet sich der Haken.
function Ring({ok}:{ok:boolean}){return <svg className="ring" viewBox="0 0 40 40" aria-hidden="true"><circle cx="20" cy="20" r="17" className="track"/><circle cx="20" cy="20" r="17" className="arc" pathLength={1} style={{strokeDashoffset:ok?0:1}}/><path d="M13.5 20.5l4.5 4.5 8.5-9" className="chk" pathLength={1} style={{strokeDashoffset:ok?0:1}}/><path d="M20 14v12M14 20h12" className="add" style={{opacity:ok?0:1}}/></svg>;}
const PHASE:any={nightscout:'Nightscout',lücken:'Lücken',tandem:'Tandem',garmin:'Garmin',sicherung:'Sicherung'};
export function Sources({state,act,openSettings}:any){
 const d=state.data||{},c=state.config,st=d.stats,t=d.tandem||{},g=d.garmin||{},[open,setOpen]=useState<string|null>(null),[note,setNote]=useState('');
 const ns=c.source==='nightscout'&&!!c.url,gaps=(d.gaps||[]).length;
 const tandemOn=t.installed&&c.hasTandemAuth&&t.enabled,garminOn=!!g.loggedIn;
 const tiles=[
  {id:'dexcom',name:'Dexcom G7',ok:ns,detail:ns?(st?.glucose?.n?`seit ${day(st.glucose.first)} · ${st.glucose.n.toLocaleString('de-DE')} Werte`:'über Nightscout'):'Nightscout fehlt',
   action:ns?null:['Verbinden',()=>openSettings('connection')]},
  {id:'garmin',name:'Garmin',ok:garminOn,detail:garminOn?`${st?.sleep?.n??0} Nächte · ${st?.activity?.n??0} Trainings`:g.error||'Schlaf, Stress, Training',
   action:garminOn?null:['Anmelden',()=>act('garmin-login')]},
  {id:'tandem',name:'Tandem t:slim X2',ok:tandemOn,detail:tandemOn?(t.cursor?`bis ${t.cursor.split('-').reverse().slice(0,2).join('.')}.`:'aktiv'):!t.installed?'Insulin, Modi, Alarme':!c.hasTandemAuth?'Zugang fehlt':'Abgleich aus',
   action:tandemOn?null:[open==='tandem'?'Schließen':'Einrichten',()=>setOpen(open==='tandem'?null:'tandem')]},
  {id:'clarity',name:'Clarity-Export',ok:gaps===0&&!!st?.glucose?.n,optional:true,detail:gaps?`${gaps} Lücken füllbar`:'füllt Lücken bei Bedarf',
   action:['Importieren',async()=>{const r=await act('import-clarity');if(r?.ok)setNote(`${r.glucose.toLocaleString('de-DE')} Werte aus Clarity importiert.`);}]},
 ];
 // Neu verbunden seit dem letzten Zeichnen: Kachel und Leiste leuchten einmal auf.
 const prev=useRef<any>(null),won=(id:string,ok:boolean)=>!!prev.current&&ok&&!prev.current[id],n=tiles.filter(s=>s.ok).length;
 useEffect(()=>{prev.current=Object.fromEntries(tiles.map(s=>[s.id,s.ok]));});
 return <section className="sources" aria-label="Datenquellen">
  <div className="sources-head"><span className="eyebrow">DATENQUELLEN</span>
   <span className="chart-label" role="status">{d.running?`Abgleich läuft · ${PHASE[d.phase]||d.phase||'Start'}`:d.lastRun?`abgeglichen ${time(d.lastRun)}`:''}</span>
   <button className="link-button" disabled={d.running} onClick={()=>act('sync-now')}>Jetzt abgleichen</button></div>
  <div className="srcbar" aria-hidden="true">{tiles.map(s=><i key={s.id} className={(s.ok?'lit':'')+(won(s.id,s.ok)?' flash':'')}/>)}</div><span className="srcsum" role="status">{n} von {tiles.length} verbunden</span>
  <div className="source-tiles">{tiles.map(s=><article key={s.id} className={'source-tile'+(s.ok?' ok':'')+(open===s.id?' open':'')+(won(s.id,s.ok)?' won':'')}>
   <Ring ok={s.ok}/><div><b>{s.name}</b><small>{s.detail}</small></div>
   {s.action&&<button className={'button compact-button '+(s.ok||s.optional?'secondary':'primary')} onClick={s.action[1] as any} aria-expanded={s.id==='tandem'?open==='tandem':undefined}>{s.action[0] as string}</button>}
   <span className="sr-only">{s.ok?'verbunden':'nicht verbunden'}</span></article>)}</div>
  <div className={'source-panel'+(open==='tandem'?' open':'')}><div>{open==='tandem'&&<TandemCard state={state} act={act}/>}</div></div>
  {note&&<p className="fine tight" role="status">{note}</p>}
 </section>;
}
