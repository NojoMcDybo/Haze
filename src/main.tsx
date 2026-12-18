import React,{useEffect,useId,useMemo,useRef,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {Icon} from './Icon';
import {category,statusText,format,freshness,widgetDelta,demo,defaults} from '../shared/model.mjs';
import './nojo/nojo-ui.css';
import './style.css';
import './motion.css';
import {glassLight,lightScroller,liquid,segments,windowControls} from './nojo/nojo-ui';
import {Widget} from './Widget';
import {GarminPanel,useGarminConnection} from './Garmin';
import {heartSegments,nearestHeartRate,liveHeartRate} from '../shared/garmin.mjs';
import {DockLab} from './DockLab';
import {Analysis,BodyPage} from './Analysis';
import {DataPanel} from './Data';
import {Pager,PageTabs,SwipeHint} from './Pager';
import {useForecastModel} from './Forecast';
import {useTween,useTweenArray,revealOnScroll} from './motion';
import {predict} from '../shared/analysis/forecast.mjs';
import {widgetDefaults,migrate} from '../shared/widget.mjs';
declare global {interface Window {nebel?:any;}}
const desktop=!!window.nebel;
const overlay=new URLSearchParams(location.search).has('overlay');
const taskbar=new URLSearchParams(location.search).has('taskbar');
const preview=new URLSearchParams(location.search).has('preview');
const demoState=()=>({config:{...migrate({},defaults()),configured:true},feed:{entries:demo(),error:null,checkedAt:Date.now(),future:0,rejected:0},systemDark:matchMedia('(prefers-color-scheme: dark)').matches,version:'1.1.0',shortcutError:null,update:{configured:false,message:'Noch keine Veröffentlichungsquelle eingerichtet.'}});
let previewState=demoState();
if(preview){try{previewState.config=migrate(JSON.parse(localStorage.getItem('nebel-demo-display')||'{}'),previewState.config);}catch{}}
const api={
 async getState(){if(desktop)return window.nebel.getState();if(preview)return previewState;const r=await fetch('/api/state');if(!r.ok)throw Error('Lokale Anwendung nicht erreichbar. Haze starten und die Webansicht erneut öffnen.');return r.json();},
 async action(type:string,payload:any={}){
  if(desktop)return window.nebel.action(type,payload);
  if(preview){
   if(type==='test')return payload.source==='demo'?{ok:true,entries:demo()}:{ok:false,error:'Die reine Designvorschau verbindet keine Gesundheitsdaten. Bitte die installierte Haze-App verwenden.'};
   if(type==='connect'&&payload.source==='nightscout')return {error:'Nightscout bitte in der installierten App verbinden.'};
   if(type==='settings'){
    if('autoStart' in payload||'shortcut' in payload||'clickThrough' in payload||'locked' in payload||'overFullscreen' in payload)return {error:'Diese Windows-Funktion ist in der installierten App verfügbar.'};
    Object.assign(previewState.config,payload);localStorage.setItem('nebel-demo-display',JSON.stringify(previewState.config));
   }
   if(type==='profile')Object.assign(previewState.config,previewState.config.profiles[payload.name],{profile:payload.name});
   if(type==='refresh')previewState.feed.entries=demo();
   if(type==='overlay')location.search='?preview=1&overlay=1';
   if(type==='hide-overlay'||type==='dashboard')location.href='?preview=1'+(payload.settings?'#settings':'');
   if(type==='updates')return {configured:false,message:'Keine Veröffentlichungsquelle eingerichtet.'};
   if(type==='save-profile')return {error:'Profile bitte in der installierten App speichern.'};
   if(type==='reset')return {error:'Das Zurücksetzen betrifft das native Fenster in der installierten App.'};
   dispatchEvent(new Event('preview-change'));return {ok:true};
  }
  const r=await fetch('/api/action',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({type,payload})});return r.json();
 },
 subscribe(fn:any){if(desktop)return window.nebel.subscribe(fn);if(preview){const cb=()=>fn({...previewState,config:{...previewState.config}});addEventListener('preview-change',cb);return()=>removeEventListener('preview-change',cb);}const e=new EventSource('/api/events');e.onmessage=m=>fn(JSON.parse(m.data));return()=>e.close();}
};
function ThemeSwitch({theme,onChange,glass}:any){return <div className={'theme-switch'+(glass?' n-liquid':'')} role="group" aria-label="Farbschema">{[['light','sun','Hell'],['dark','moon','Dunkel'],['system','auto','System']].map(([v,icon,label]:any)=><button key={v} className={theme===v?'selected':''} aria-label={label} title={label} aria-pressed={theme===v} onClick={()=>onChange(v)}><Icon name={icon} size={17}/></button>)}</div>}
// forecast: Prognose-Experiment (blass, gestrichelt, mit Band); verlängert die Zeitachse um bis zu 60 Minuten.
// sleep: letzte Nacht (Garmin) als dezentes Band hinter den Werten.
// Uhrzeiten zur vollen Stunde (Ortszeit), Abstand je nach Zeitraum wie in der iPhone-App.
function hourTicks(start:number,end:number,hours:number){const step=hours<=3.5?1:hours<=7?2:hours<=13?3:6,out:number[]=[],d=new Date(start);d.setMinutes(0,0,0);for(let t=d.getTime()+3600000;t<=end;t+=3600000)if(new Date(t).getHours()%step===0)out.push(t);return out;}
function Chart({entries,hours=3,unit,now,compact=false,heart=[],heartActive=false,forecast=null,sleep=null}:any){
 const [selected,setSelected]=useState<number|null>(null),[hover,setHover]=useState<number|null>(null);const svg=useRef<SVGSVGElement>(null);const [dimensions,setDimensions]=useState({width:900,height:compact?130:260});
 useEffect(()=>{if(!svg.current)return;const ro=new ResizeObserver(([entry])=>{setDimensions({width:Math.max(120,entry.contentRect.width),height:Math.max(70,entry.contentRect.height)});});ro.observe(svg.current);return()=>ro.disconnect();},[]);
 const goal=useMemo(()=>{const end0=Math.floor(now/60000)*60000+60000,start=end0-hours*3600000,end=Math.max(end0+15*60000,forecast?.length?forecast.at(-1).time+60000:0);return {end0,start,end};},[entries,hours,Math.floor(now/60000),forecast]);
 // Zeitachse gleitet beim Zeitraumwechsel (motion.ts). Glukose wie Nebel logarithmisch 40–400: Tiefs bekommen Platz, die Skala springt nie.
 const [start,end]=useTweenArray([goal.start,goal.end],600),low=70,high=180,fog='fog'+useId().replace(/[^a-zA-Z0-9_-]/g,'');
 const points=useMemo(()=>entries.filter((e:any)=>e.time>=Math.min(start,goal.start)&&e.time<=goal.end0),[entries,Math.min(start,goal.start),goal.end0]);
 const newest=points.at(-1)?.time;
 const segments=useMemo(()=>compact?[]:heartSegments(heart||[],start,end),[heart,start,end,compact]);
 const showHeart=!compact&&(segments.length>0||heartActive);
 const W=dimensions.width,H=dimensions.height,L=compact?6:14,R=compact?35:45,T=compact?8:20,B=compact?20:showHeart?10:30;
 const xp=(t:number)=>L+(t-start)/(end-start)*(W-L-R),yp=(v:number)=>T+(1-Math.log10(Math.min(400,Math.max(40,v))/40))*(H-T-B);
 useEffect(()=>{setSelected(null);setHover(null);},[hours,entries]);
 const time=(t:number)=>new Date(t).toLocaleTimeString('de-DE',{hour:'2-digit',minute:'2-digit'});
 // Shared time cursor: hover (pointer) or the selected glucose point drives both panels.
 const nearestPoint=(t:number)=>{let best=-1;points.forEach((p:any,i:number)=>{if(Math.abs(p.time-t)<=300000&&(best<0||Math.abs(p.time-t)<Math.abs(points[best].time-t)))best=i;});return best;};
 const cursorTime=hover??(selected==null?null:points[selected]?.time??null);
 const point=cursorTime==null?null:(hover!=null?points[nearestPoint(hover)]:points[selected!])||null;
 const pulse=cursorTime==null||!showHeart?null:nearestHeartRate(heart||[],point?.time??cursorTime);
 const move=(e:React.PointerEvent)=>{if(compact)return;const r=svg.current?.getBoundingClientRect();if(!r)return;const x=e.clientX-r.left;if(x<L||x>W-R){setHover(null);return;}setHover(start+(x-L)/(W-L-R)*(end-start));};
 const cursorX=cursorTime==null?null:xp(point?.time??cursorTime);
 const fcPoint=cursorTime!=null&&forecast?.length&&cursorTime>forecast[0].time-300000?forecast.reduce((a:any,b:any)=>Math.abs(b.time-cursorTime)<Math.abs(a.time-cursorTime)?b:a):null;
 const readout=cursorTime==null?'':fcPoint?`Prognose (Experiment, nicht belastbar) ${time(fcPoint.time)} · ${format(fcPoint.value,unit)} · 80 %: ${format(fcPoint.lo,unit)}–${format(fcPoint.hi,unit)} ${unit}`:[time(point?.time??cursorTime),point?`${format(point.value,unit)} ${unit}`:'kein Glukosewert',showHeart?(pulse?`♥ ${pulse.bpm} bpm`:'kein Puls'):null].filter(Boolean).join(' · ');
 return <div className={'chart '+(compact?'compact':'')} onPointerMove={move} onPointerLeave={()=>setHover(null)}>
 <svg ref={svg} viewBox={`0 0 ${W} ${H}`} role="group" aria-label={`Glukoseverlauf der letzten ${hours} Stunden. Messpunkte mit Tab auswählen, Pfeiltasten zum Wechseln.`} preserveAspectRatio="none">
 <rect x={L} y={yp(high)} width={W-L-R} height={yp(low)-yp(high)} fill="var(--range)"/>
 {!compact&&sleep&&sleep.end>start&&sleep.start<end&&(()=>{const a=xp(Math.max(start,sleep.start)),b=xp(Math.min(end,sleep.end));return <g className="sleep-band" aria-label={`Schlaf ${time(sleep.start)} bis ${time(sleep.end)}`}><rect x={a} y={T} width={Math.max(0,b-a)} height={H-B-T}/>{b-a>60&&<text x={a+8} y={T+12}>Schlaf</text>}</g>;})()}
 {([[low,'var(--low)',.9,''],[high,'var(--high)',.78,''],[250,'var(--high)',.3,'3 4']] as any[]).map(([v,color,o,dash])=><g key={v} opacity={o}><line x1={L} x2={W-R} y1={yp(v)} y2={yp(v)} stroke={color} strokeWidth="1.2" strokeDasharray={dash||undefined}/><text x={W-R+10} y={yp(v)+4} fill={color}>{format(v,unit)}</text></g>)}
 {(()=>{const xf=points.length?xp(points.at(-1).time):xp(Math.min(now,end)),xn=W-R;return xn-xf>1&&<g className="haze-fog" aria-hidden="true"><defs><linearGradient id={fog} x1="0" x2="1"><stop offset="0" stopColor="var(--card)" stopOpacity="0"/><stop offset=".5" stopColor="var(--card)" stopOpacity=".74"/><stop offset="1" stopColor="var(--card)" stopOpacity=".98"/></linearGradient></defs><rect x={xf} y={T-8} width={xn-xf} height={H-B-T+10} fill={`url(#${fog})`}/><line x1={xf+.5} x2={xf+.5} y1={T-6} y2={H-B} className="haze-now"/>{!compact&&xn-xf>14&&<text className="haze-label" transform={`translate(${(xf+xn)/2+4} ${T+34}) rotate(-90)`} textAnchor="middle">{forecast?.length?'PROGNOSE':'HAZE'}</text>}</g>;})()}
 {forecast?.length>0&&<g className="forecast" aria-label="Prognose-Experiment für die nächsten 60 Minuten, nicht belastbar"><line x1={xp(forecast[0].time-300000)} x2={xp(forecast[0].time-300000)} y1={T} y2={H-B} className="forecast-now"/>
  <path d={`M${forecast.map((f:any)=>`${xp(f.time).toFixed(1)} ${yp(f.hi).toFixed(1)}`).join('L')}L${[...forecast].reverse().map((f:any)=>`${xp(f.time).toFixed(1)} ${yp(f.lo).toFixed(1)}`).join('L')}Z`} className="forecast-band"/>
  <path d={'M'+forecast.map((f:any)=>`${xp(f.time).toFixed(1)} ${yp(f.value).toFixed(1)}`).join('L')} className="forecast-line"/>
  <text x={xp(forecast.at(-1).time)} y={T+12} textAnchor="end" className="forecast-label">Experiment · nicht belastbar</text></g>}
 {!showHeart&&hourTicks(start,Math.min(end,now),hours).map(t=>xp(t)>L+14&&xp(t)<W-R-8&&<text key={t} x={xp(t)} y={H-8} textAnchor="middle" fill="var(--muted)">{time(t)}</text>)}
 {cursorX!=null&&<line className="chart-cursor" x1={cursorX} x2={cursorX} y1={T} y2={H-B}/>}
 {!compact&&newest!=null&&points.length>0&&<circle key={'ring'+newest} className={'point-ring '+category(points.at(-1).value)} cx={xp(newest)} cy={yp(points.at(-1).value)} r={6}/>}
 {points.map((p:any,i:number)=><circle key={p.time} cx={xp(p.time)} cy={yp(p.value)} r={Math.max(1.2,Math.min(compact?2.6:4.1,(W-L-R)/Math.max(points.length,1)/2.6))} className={'point '+category(p.value)+(selected===i||point===p?' active':'')+(p.time===newest?' newest':'')} tabIndex={i===(selected??points.length-1)?0:-1} role="button" aria-label={`${time(p.time)}: ${format(p.value,unit)} ${unit}, ${statusText(p.value)}${showHeart?((h:any)=>h?`, Puls ${h.bpm} bpm`:'')(nearestHeartRate(heart||[],p.time)):''}`} onClick={()=>setSelected(i)} onFocus={()=>setSelected(i)} onKeyDown={e=>{if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();const n=Math.max(0,Math.min(points.length-1,i+(e.key==='ArrowLeft'?-1:1)));setSelected(n);(svg.current?.querySelectorAll('.point')[n] as SVGElement)?.focus();}if(e.key==='Escape')setSelected(null);}}/>)}</svg>
 {!points.length&&<div className="empty-chart">Keine Messungen in diesem Zeitraum</div>}
 {showHeart&&<HeartPanel segments={segments} start={start} end={end} W={W} L={L} R={R} cursorX={cursorX} pulse={pulse} time={time}/>}
 <div className={'chart-selection n-liquid'+(cursorTime!=null?' visible':'')} style={{'--x':cursorX==null?.5:cursorX/W} as any} aria-live="polite">{readout}</div>
 </div>;
}
// Pulse as its own panel under the glucose chart: same time axis, own bpm scale (never a second y-axis).
function HeartPanel({segments,start,end,W,L,R,cursorX,pulse,time}:any){
 const H=104,T=12,B=26,all=segments.flat(),lo=all.length?Math.min(...all.map((h:any)=>h.bpm)):60,hi=all.length?Math.max(...all.map((h:any)=>h.bpm)):100;
 const pad=Math.max(5,(20-(hi-lo))/2),min=Math.floor(lo-pad),max=Math.ceil(hi+pad);
 const xp=(t:number)=>L+(t-start)/(end-start)*(W-L-R),yp=(v:number)=>T+(max-v)/(max-min)*(H-T-B);
 const last=all.at(-1);
 return <div className="heart-panel">
  <div className="heart-head"><span className="eyebrow">PULS</span><span className="chart-label">bpm</span></div>
  <svg viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" role="img" aria-label={all.length?`Pulsverlauf: ${all.length} Minutenwerte zwischen ${lo} und ${hi} bpm, zuletzt ${last.bpm} bpm um ${time(last.time)}.`:'Noch kein Pulsverlauf in diesem Zeitraum.'}>
   <line x1={W-R} x2={W-R} y1={T} y2={H-B} stroke="var(--border)" strokeDasharray="3 5"/>
   {all.length>0&&[hi,lo].filter((v,i,a)=>a.indexOf(v)===i).map(v=><text key={v} x={W-R+14} y={yp(v)+4} fill="var(--muted)">{v}</text>)}
   {segments.map((seg:any[],i:number)=>seg.length>1?<path key={i} className="heart-line" d={seg.map((h:any,j:number)=>`${j?'L':'M'}${xp(h.time).toFixed(1)} ${yp(h.bpm).toFixed(1)}`).join(' ')}/>:<circle key={i} className="heart-dot" cx={xp(seg[0].time)} cy={yp(seg[0].bpm)} r="2.5"/>)}
   {cursorX!=null&&<line className="chart-cursor" x1={cursorX} x2={cursorX} y1={T} y2={H-B}/>}
   {cursorX!=null&&pulse&&<circle className="heart-marker" cx={xp(pulse.time)} cy={yp(pulse.bpm)} r="4"/>}
   {[0,.5,1].map(v=><text key={v} x={L+v*(W-L-R)} y={H-8} textAnchor={v===0?'start':v===1?'end':'middle'} fill="var(--muted)">{time(start+(end-start)*v)}</text>)}
  </svg>
  {!all.length&&<div className="empty-chart small">Pulsverlauf erscheint, sobald die Uhr Werte sendet</div>}
 </div>;
}
// Wert wie Nebel und die iPhone-App: Zahl mittig, rechts der Pfeil in sieben Stufen gedreht und die Änderung zum vorigen Wert.
const TREND:any={DoubleUp:[0,2,'steigt schnell'],SingleUp:[0,1,'steigt'],FortyFiveUp:[45,1,'steigt leicht'],Flat:[90,1,'gleichbleibend'],FortyFiveDown:[135,1,'fällt leicht'],SingleDown:[180,1,'fällt'],DoubleDown:[180,2,'fällt schnell']};
function Arrow({trend}:any){const t=TREND[trend];if(!t)return null;return <svg className="arw" viewBox="0 0 32 32" style={{transform:`rotate(${t[0]}deg)`}} role="img" aria-label={'Trend: '+t[2]}>{t[1]===2?<><path d="M10.5 26V7M10.5 7l-5 5M10.5 7l5 5"/><path d="M21.5 26V7M21.5 7l-5 5M21.5 7l5 5"/></>:<path d="M16 26V7M16 7l-6.5 6.5M16 7l6.5 6.5"/>}</svg>;}
function Value({state,now}:any){const c=state.config,f=freshness(state.feed.entries,now,c.staleMinutes),v=f.last?.value,tv=useTween(v,900),change=widgetDelta(state.feed.entries,c.unit,now,c.staleMinutes);return <>
 <div className={'reading '+(v!=null?category(v):'')+(f.stale?' stale':'')} title="Doppelklick: Widget ein- oder ausblenden" onDoubleClick={()=>void api.action(state.overlayVisible?'hide-overlay':'overlay')}><span className="number" key={f.last?.time} aria-label={v==null?'Kein Messwert':`${format(v,c.unit)} ${c.unit}, ${statusText(v)}`}>{format(v==null?v:tv,c.unit)}</span><span className="side">{!f.stale&&<Arrow trend={f.last?.trend}/>}{c.showDelta&&change&&<span className="delta" title={change.description}>{change.text}</span>}</span></div>
 <div className="eyebrow reading-unit">{c.unit} <span>·</span> {c.source==='demo'?'DEMO':'DEXCOM / NIGHTSCOUT'}</div>
 <div className={'age '+(f.stale?'warning':'')}>{f.last&&!f.stale?'letzter Messwert '+f.text:f.text}</div>
 {f.last&&<div className={'age-line'+(f.stale?' stale':'')} key={f.last.time} title={f.stale?'Messung veraltet':'Bis zum nächsten Messwert (etwa alle 5 Minuten)'} style={{['--p' as any]:Math.min(1,Math.max(0,(now-f.last.time)/300000))}}><i/></div>}
 </>}
// „Dazu“ wie in der iPhone-App: was Haze zum Wert weiß, als Zeilen oder Kacheln (Wahl bleibt gespeichert).
function Facts({items,view,onView}:any){return <section className="facts-block" aria-label="Dazu"><div className="facts-head"><span className="eyebrow">DAZU</span><div className={'vt'+(view==='tiles'?' t2':'')} role="group" aria-label="Darstellung"><i className="knob"/><button aria-pressed={view!=='tiles'} title="Zeilen" aria-label="Zeilen" onClick={()=>onView('rows')}><Icon name="grip-h" size={16}/></button><button aria-pressed={view==='tiles'} title="Kacheln" aria-label="Kacheln" onClick={()=>onView('tiles')}><Icon name="apps" size={16}/></button></div></div>
 {view==='tiles'?<div className="fact-tiles swapping" key="t">{items.map((f:any)=><button key={f.key} className={'fact-tile'+(f.invite?' invite':'')} onClick={f.onClick}><span className="eyebrow">{f.title}</span><b>{f.value}</b><small>{f.sub}</small></button>)}</div>
 :<div className="facts swapping" key="r">{items.map((f:any)=><button key={f.key} className={'fact'+(f.invite?' invite':'')} onClick={f.onClick}><Icon name={f.icon} size={18}/><span className="k">{f.title}<small>{f.sub}</small></span><span className="v">{f.value}</span><Icon name="next" size={14}/></button>)}</div>}</section>;}
function ErrorNote({state}:any){return <>{state.widgetFrame?.shapeError&&<div className="notice warning n-liquid panel" role="status">{state.widgetFrame.shapeError}</div>}{state.feed.error&&<div role="status" className="notice warning n-liquid panel"><Icon name="wifi-off" size={16}/><span>{state.feed.error} Der letzte bekannte Wert bleibt sichtbar.</span></div>}{state.feed.future>0&&<div className="notice warning n-liquid panel">Zeitstempel in der Zukunft: {state.feed.future} Messung(en) ausgeblendet. Gerätezeit prüfen.</div>}{state.shortcutError&&<div className="notice warning n-liquid panel">{state.shortcutError}</div>}</>}
function Group({title,hint,open,children}:any){return <details className="settings-group" open={open}><summary><span>{title}</span>{hint&&<small>{hint}</small>}</summary><div className="group-body">{children}</div></details>}
function Segmented({label,value,options,onChange}:any){return <div className="field" role="group" aria-label={label}>{label}<div className="segmented compact">{options.map(([v,text]:any)=><button key={v} type="button" aria-pressed={value===v} className={value===v?'active':''} onClick={()=>onChange(v)}>{text}</button>)}</div></div>}
function Toggle({label,value,onChange,help,tip}:any){return <label className="toggle-row" title={tip}><span>{label}{help&&<small>{help}</small>}</span><input type="checkbox" checked={!!value} onChange={e=>onChange(e.target.checked)}/><span className="toggle" aria-hidden="true"/></label>}
function ConnectionForm({state,act,onDone,wizard=false}:any){const [source,setSource]=useState(state.config.source),[url,setUrl]=useState(state.config.url),[token,setToken]=useState(''),[tested,setTested]=useState<any>(null),[busy,setBusy]=useState(false);const c=state.config;return <>
 <div className="segmented wide">{[['demo','Demo erkunden'],['nightscout','Nightscout verbinden']].map(([v,label])=><button key={v} className={source===v?'active':''} onClick={()=>{setSource(v);setTested(null);}}>{label}</button>)}</div>
 {source==='nightscout'?<><label className="field">Nightscout-Adresse<input type="url" value={url} onChange={e=>{setUrl(e.target.value);setTested(null);}} placeholder="https://nightscout.example"/></label><label className="field">Lesetoken<input type="password" autoComplete="off" value={token} onChange={e=>{setToken(e.target.value);setTested(null);}} placeholder={c.hasToken?'Gespeicherten Token beibehalten':'Token mit Leserechten'}/><small>Verschlüsselt gespeichert · bei frei lesbarer Instanz leer lassen</small></label><button className="button secondary full" disabled={busy} onClick={async()=>{setBusy(true);try{setTested(await act('test',{source,url,...(token?{token}:{})}));}finally{setBusy(false);}}}><Icon name="refresh" size={16}/>{busy?'Verbindung wird geprüft …':'Verbindung testen'}</button>{tested&&<div className={'notice '+(!tested.ok?'warning':'')}>{tested.ok?(tested.entries?.length?`Server erreichbar · Letzter Wert: ${format(tested.entries.at(-1).value,c.unit)} ${c.unit}, ${new Date(tested.entries.at(-1).time).toLocaleString('de-DE')}${freshness(tested.entries,Date.now(),c.staleMinutes).stale?' · VERALTET':''}`:'Server erreichbar, aber keine gültigen Messwerte vorhanden.'):(tested.error||'Test fehlgeschlagen')}</div>}</>:<p className="muted">Beispieldaten, klar gekennzeichnet. Nightscout lässt sich jederzeit verbinden.</p>}
 <div className="two-columns"><label className="field">Einheit<select value={c.unit} onChange={e=>act('settings',{unit:e.target.value})}><option>mg/dL</option><option>mmol/L</option></select></label><div className="field">Darstellung<ThemeSwitch theme={c.theme} onChange={(theme:string)=>act('settings',{theme})}/></div></div>
 {wizard&&<><Toggle label="Mit Windows starten" value={c.autoStart} onChange={(v:boolean)=>act('settings',{autoStart:v})}/><Toggle label="Beim Start nur Widget anzeigen" value={c.overlayOnly} onChange={(v:boolean)=>act('settings',{overlayOnly:v})}/><p className="fine">Für Spiele: Fenster oder randloses Vollbild – exklusives Vollbild verdeckt das Widget.</p><p className="fine">Haze ist kein Medizinprodukt. Werte und Hinweise können verzögert, unvollständig oder falsch sein. Therapieentscheidungen nur mit deinem zugelassenen CGM-System oder einer Blutzuckermessung treffen.</p></>}
 <button className="button primary full" disabled={busy||(source==='nightscout'&&!tested?.ok)} onClick={async()=>{const result=await act('connect',{source,url,...(token?{token}:{})});if(!result?.error)onDone();}}>{wizard?'Dashboard öffnen':'Verbindung übernehmen'}<Icon name="open" size={18}/></button>
 </>}
function SettingsPanel({state,act,close,garmin,initial='connection'}:any){const bodyRef=useRef<HTMLDivElement>(null);useEffect(()=>{const el=bodyRef.current;if(!el)return;const s=lightScroller(el,{insetTop:8});return()=>s.dispose();},[]);const [tab,setTab]=useState(initial),[hotkey,setHotkey]=useState(state.config.shortcut);const c=state.config;
 return <div className="backdrop" onMouseDown={e=>{if(e.target===e.currentTarget)close();}}><section className="settings-panel n-liquid panel" data-refract="10" role="dialog" aria-modal="true" aria-label="Einstellungen"><div className="panel-head"><div><div className="eyebrow">DEIN ARBEITSPLATZ</div><h2>Einstellungen</h2></div><button className="icon-button" aria-label="Schließen" onClick={close}><Icon name="close"/></button></div><div className="panel-body" ref={bodyRef}><nav className="settings-tabs n-seg n-liquid panel">{[['connection','Verbindung'],['data','Daten'],['garmin','Garmin'],['display','Anzeige'],['overlay','Widget'],['app','App']].map(([v,label])=><button key={v} className={tab===v?'active':''} onClick={()=>setTab(v)}>{label}</button>)}</nav>
 {tab==='garmin'&&<GarminPanel state={state} connection={garmin}/>}
 {tab==='data'&&<DataPanel state={state} act={act}/>}
 {tab==='connection'&&<ConnectionForm state={state} act={act} onDone={close}/>}
 {tab==='display'&&<><ThemeSwitch theme={c.theme} onChange={(theme:string)=>act('settings',{theme})}/><label className="field">Einheit<select value={c.unit} onChange={e=>act('settings',{unit:e.target.value})}><option>mg/dL</option><option>mmol/L</option></select></label><Toggle label="Änderung zum vorherigen Wert" tip="Mit dem tatsächlichen Zeitabstand zwischen beiden Messungen" value={c.showDelta} onChange={(showDelta:boolean)=>act('settings',{showDelta})}/><label className="field">Als veraltet markieren nach (Minuten)<input type="number" min="1" max="60" value={c.staleMinutes} onChange={e=>{const v=Number(e.target.value);if(v>=1&&v<=60)act('settings',{staleMinutes:v});}}/></label><p className="fine">Niedrig bis 70 · hoch ab 180 mg/dL</p></>}
 {tab==='overlay'&&<>
 <div className="widget-preview"><Widget state={state} act={act} now={Date.now()} embedded/></div>
 <Toggle label="Widget anzeigen" tip="Doppelklick auf das Widget öffnet diese App" value={state.overlayVisible} onChange={(v:boolean)=>act(v?'overlay':'hide-overlay')}/>
 <Group title="Darstellung" hint={`${c.fontSize} px · ${({auto:'Automatisch',horizontal:'Horizontal',vertical:'Vertikal'} as any)[c.alignment]} · Schrift ${({auto:'wie Theme',light:'hell',dark:'dunkel'} as any)[c.widgetText||'auto']}`} open>
  <label className="field">Schriftgröße · {c.fontSize} px<div className="range-row"><input aria-label="Schriftgröße" type="range" min="20" max="120" step="1" value={c.fontSize} onChange={e=>act('settings',{fontSize:+e.target.value})}/><button className="link-button" disabled={c.fontSize===48} onClick={()=>act('settings',{fontSize:48})}>Standard</button></div></label>
  <Toggle label="Rahmen passt sich der Schrift an" help={c.autoSize!==false?undefined:'Größe an den Rändern ziehen'} value={c.autoSize!==false} onChange={(autoSize:boolean)=>act('settings',{autoSize})}/>
  <Segmented label="Ausrichtung" value={c.alignment} options={[['auto','Automatisch'],['horizontal','Horizontal'],['vertical','Vertikal']]} onChange={(alignment:string)=>act('settings',{alignment})}/>
  <Segmented label="Schriftfarbe" value={c.widgetText||'auto'} options={[['auto','Wie Theme'],['light','Hell'],['dark','Dunkel']]} onChange={(widgetText:string)=>act('settings',{widgetText})}/>
 </Group>
 <Group title="Oberfläche" hint={c.surface==='glass'?`Liquid Glass · ${Math.round((1-c.glassOpacity)*100)} % transparent`:'Klar'}>
  <Segmented label="Material" value={c.surface} options={[['clear','Klar'],['glass','Liquid Glass']]} onChange={(surface:string)=>act('settings',{surface})}/>
  {c.surface==='glass'&&<>
   <label className="field">Transparenz · {Math.round((1-c.glassOpacity)*100)} %<input aria-label="Transparenz" type="range" min="0" max="95" step="1" value={Math.round((1-c.glassOpacity)*100)} onChange={e=>act('settings',{glassOpacity:1-Number(e.target.value)/100})}/></label>
   <Toggle label="Echte Hintergrundbrechung" value={c.nativeGlass} onChange={(nativeGlass:boolean)=>act('settings',{nativeGlass})} help="Fehlt dann in Screenshots" tip="Bricht den Desktop lokal auf der Grafikkarte"/>
   {c.nativeGlass&&<label className="field">Weichzeichnung · {c.glassBlur} px<input aria-label="Weichzeichnung" type="range" min="0" max="18" step="1" value={c.glassBlur} onChange={e=>act('settings',{glassBlur:Number(e.target.value)})}/></label>}
   <p className="fine" role="status">{state.glassStatus?.message||'Glas startet mit dem Desktop-Widget.'}</p>
  </>}
 </Group>
 <Group title="Rand & Bewegung" hint={`${c.snap?'Andocken an':'Andocken aus'} · ${({fluid:'flüssig',direct:'direkt',locked:'gesperrt'} as any)[c.detach||'fluid']}${c.dock?' · angedockt':''}`}>
  <Toggle label="Am Bildschirmrand andocken" value={c.snap} onChange={(snap:boolean)=>act('settings',{snap})}/>
  {c.snap&&<><Segmented label="Ablösen vom Rand" value={c.detach||'fluid'} options={[['fluid','Flüssig'],['direct','Direkt'],['locked','Gesperrt']]} onChange={(detach:string)=>act('settings',{detach})}/>
  <p className="fine tight">{(c.detach||'fluid')==='locked'?'Gleitet nur am Rand entlang':(c.detach||'fluid')==='direct'?'Löst sich sofort; nah am Rand loslassen dockt an':'Ziehen dehnt die Verbindung, bis sie reißt'}</p>
  {(c.detach||'fluid')==='fluid'&&<label className="field">Haftstrecke · {c.adhesion??103} px<input aria-label="Haftstrecke" type="range" min="35" max="145" step="1" value={c.adhesion??103} onChange={e=>act('settings',{adhesion:Number(e.target.value)})}/></label>}</>}
  {!c.reduceMotion&&<label className="field">Flüssigkeitseffekt · {c.fluid??55} %<input aria-label="Flüssigkeitseffekt" type="range" min="0" max="100" step="1" value={c.fluid??55} onChange={e=>act('settings',{fluid:Number(e.target.value)})}/></label>}
  <Toggle label="Bewegung reduzieren" value={c.reduceMotion} tip="Ohne Federn und Animationen in der ganzen App; die Windows-Einstellung gilt ebenfalls" onChange={(reduceMotion:boolean)=>act('settings',{reduceMotion})}/>
  {c.dock&&<button className="button secondary full" onClick={()=>act('undock')}>Vom Rand lösen</button>}
 </Group>
 <Group title="Bedienung" hint={[c.locked&&'gesperrt',c.clickThrough&&'durchklickbar'].filter(Boolean).join(' · ')||'frei beweglich'}>
  <Toggle label="Position sperren" value={c.locked} onChange={(locked:boolean)=>act('settings',{locked})}/>
  <Toggle label="Durchklicken" help="Zurück per Tastenkürzel oder Infobereich" value={c.clickThrough} onChange={(clickThrough:boolean)=>act('settings',{clickThrough})}/>
  <Toggle label="Über Vollbild-Spielen anzeigen" help="Holt das Widget auch über Spiele im Vollbild nach oben. Wirft ein Spiel das aus dem Vollbild, hier ausschalten." value={!!c.overFullscreen} onChange={(overFullscreen:boolean)=>act('settings',{overFullscreen})}/>
  <label className="field">Tastenkombination für Durchklicken<div className="input-action"><input value={hotkey} onChange={e=>setHotkey(e.target.value)}/><button className="button secondary" onClick={()=>act('settings',{shortcut:hotkey})}>Setzen</button></div></label>
  <button className="button secondary full" onClick={()=>act('reset')}><Icon name="restart" size={17}/>Position und Größe zurücksetzen</button>
 </Group>
 <Group title="Weitere Anzeigen" hint={[c.notch!==false&&'Notch',c.taskbarVisible&&'Taskleiste'].filter(Boolean).join(' · ')||'keine'}>
  <Toggle label="Wert an Notch senden" tip="Nur lokal an die Notch-App (127.0.0.1:47800). Läuft sie nicht, passiert nichts." value={c.notch!==false} onChange={(notch:boolean)=>act('settings',{notch})}/>
  <Toggle label="Anzeige an der Taskleiste" tip="Schmale Anzeige direkt außerhalb der Taskleiste" value={c.taskbarVisible} onChange={(taskbarVisible:boolean)=>act('settings',{taskbarVisible})}/>
  {c.taskbarVisible&&<label className="field">Monitor<select value={c.taskbarMonitor??''} onChange={e=>act('settings',{taskbarMonitor:e.target.value?+e.target.value:null})}><option value="">Hauptmonitor</option>{(state.displays||[]).map((d:any)=><option key={d.id} value={d.id}>{d.label}</option>)}</select></label>}
 </Group>
 <div className="profile-card"><div><h3>Profil {c.profile}</h3></div><button className="button primary" title="Speichert Darstellung, Oberfläche, Rand-Verhalten, Größe, Sperre, Durchklicken und Vollbild-Verhalten" onClick={()=>act('save-profile')}>Im Profil speichern<Icon name="check" size={17}/></button></div>
 </>}
 {tab==='app'&&<><div className="version-card"><span className="brand">Haze</span><span className="eyebrow">VERSION {state.version}</span></div><Toggle label="Mit Windows starten" value={c.autoStart} onChange={(autoStart:boolean)=>act('settings',{autoStart})}/><Toggle label="Beim Start nur Widget anzeigen" value={c.overlayOnly} onChange={(overlayOnly:boolean)=>act('settings',{overlayOnly})}/><p className="fine">Schließen blendet das Dashboard nur aus – beenden über den Infobereich.</p><button className="button secondary full" onClick={()=>act('web')}><Icon name="external" size={17}/>Lokale Webansicht öffnen</button><div className="divider"/><h3>Updates</h3><p className="muted" role="status">{state.update.message}</p>{state.update.status==='available'?<button className="button primary full" onClick={()=>act('install-update')}><Icon name="download" size={17}/>Haze {state.update.version} installieren</button>:<button className="button secondary full" disabled={!state.update.configured||['checking','downloading','installing'].includes(state.update.status)} onClick={()=>act('updates')}><Icon name="refresh" size={17}/>Nach Updates suchen</button>}<p className="fine">Sucht beim Start und alle 6 Stunden – installiert nur auf deinen Klick; Einstellungen bleiben.</p><p className="fine">Haze ist kein Medizinprodukt. Werte und Hinweise können verzögert, unvollständig oder falsch sein. Therapieentscheidungen nur mit deinem zugelassenen CGM-System oder einer Blutzuckermessung treffen.</p></>}
 </div></section></div>;
}
const PAGES=['Jetzt','Auswertung','Körper'];
function App(){const garmin=useGarminConnection(),shown=useRef(true);// verstecktes Dashboard (Tray) rechnet nicht jede Sekunde neu
 const [page,setPage]=useState(0);const [state,setState]=useState<any>(null),[fatal,setFatal]=useState(''),[now,setNow]=useState(Date.now()),[hours,setHours]=useState(3),[settings,setSettings]=useState<string|null>(location.hash==='#settings'?'connection':null),[toast,setToast]=useState('');
 useEffect(()=>{api.getState().then(setState).catch(e=>setFatal(e.message));const unsub=api.subscribe(setState);const timer=setInterval(()=>{if(shown.current)setNow(Date.now());},1000),unsubVisible=window.nebel?.onVisible?.((v:boolean)=>{shown.current=v;document.documentElement.toggleAttribute('data-hidden',!v);if(v)setNow(Date.now());});const online=()=>api.action('refresh');addEventListener('online',online);const unsubSettings=window.nebel?.onSettings(()=>setSettings('connection'));return()=>{unsub();clearInterval(timer);removeEventListener('online',online);unsubSettings?.();unsubVisible?.();}},[]);
 useEffect(()=>{if(!state)return;const theme=state.config.theme==='system'?(state.systemDark?'dark':'light'):state.config.theme;document.documentElement.dataset.theme=theme;document.documentElement.classList.toggle('overlay-document',overlay||taskbar);document.body.classList.toggle('overlay-body',overlay||taskbar);document.body.classList.toggle('native-dashboard',desktop&&!overlay&&!taskbar);},[state?.config.theme,state?.systemDark]);
 useEffect(()=>{if(toast){const id=setTimeout(()=>setToast(''),5000);return()=>clearTimeout(id);}},[toast]);
 // „Bewegung reduzieren“ gilt für die ganze App (zusätzlich zur Windows-Einstellung); Karten erscheinen gestaffelt.
 useEffect(()=>{document.documentElement.dataset.motion=state?.config.reduceMotion?'reduced':'';},[state?.config.reduceMotion]);
 useEffect(()=>overlay||taskbar?undefined:revealOnScroll(),[]);
 // Letzte Nacht (Garmin) als Band im Verlauf auf „Jetzt“; stündlich bzw. nach jedem Abgleich neu.
 const [factView,setFactView]=useState(()=>localStorage.getItem('haze-now-view')==='tiles'?'tiles':'rows'),[sleepSpan,setSleepSpan]=useState<any>(null),garminOn=preview||!!state?.data?.garmin?.enabled;
 useEffect(()=>{if(!garminOn||overlay||taskbar)return;let live=true;loadBody(null).then((r:any)=>{if(live)setSleepSpan(r?.night?{start:r.night.start,end:r.night.end}:null);}).catch(()=>{});return()=>{live=false;};},[garminOn,state?.data?.lastRun]);
 const fc=useForecastModel(!!state?.config.forecastExperiment&&!overlay&&!taskbar,loadForecast,state?.data?.lastRun);
 // TTM rechnet im Analyse-Thread: neuer Pfad bei jedem neuen Messwert.
 const lastReading=state?.feed.entries.at(-1)?.time,[livePath,setLivePath]=useState<any>(null);
 useEffect(()=>{if(fc.model?.best!=='ttm'||preview)return;let live=true;api.action('analysis',{kind:'forecast-live'}).then((r:any)=>live&&setLivePath(r?.error?null:r)).catch(()=>live&&setLivePath(null));return()=>{live=false;};},[fc.model?.best,lastReading]);
 const forecast=useMemo(()=>fc.model&&state?predict(fc.model,state.feed.entries,now,livePath):null,[fc.model,state?.feed.entries,Math.floor(now/30000),livePath]);
 // gemeinsame Designsprache (src/nojo): Licht auf Glas, Perlen in Segmenten, Lichtleiste, Fensterknoepfe als Glaspille
 const loaded=!!state;
 useEffect(()=>{if(!loaded||overlay||taskbar)return;glassLight();liquid();const stopSeg=segments(document,'.n-seg, .segmented, .theme-switch');const sc=lightScroller(document.scrollingElement as HTMLElement,{insetTop:70});const wc=desktop?windowControls({minimize:()=>void api.action('window',{op:'minimize'}),toggleMaximize:()=>void api.action('window',{op:'maximize'}),close:()=>void api.action('window',{op:'close'})}):null;return()=>{stopSeg();sc.dispose();wc?.remove();};},[loaded]);
 useEffect(()=>{if(!settings)return;const old=document.activeElement as HTMLElement;const key=(e:KeyboardEvent)=>{if(e.key==='Escape')setSettings(null);if(e.key==='Tab'){const elements=[...document.querySelectorAll<HTMLElement>('[role="dialog"] button:not(:disabled), [role="dialog"] input, [role="dialog"] select')];const first=elements[0],last=elements.at(-1);if(e.shiftKey&&document.activeElement===first){e.preventDefault();last?.focus();}else if(!e.shiftKey&&document.activeElement===last){e.preventDefault();first?.focus();}}};const timeout=setTimeout(()=>document.querySelector<HTMLElement>('[role="dialog"] button')?.focus(),0);addEventListener('keydown',key);return()=>{clearTimeout(timeout);removeEventListener('keydown',key);old?.focus();};},[settings]);
 // Auswertung: in der App aus haze.db (Analyse im Hintergrund-Thread), in der Designvorschau aus künstlichen Daten.
 async function loadAnalysis(days:number){if(preview){const [{analyze},{synthetic}]=await Promise.all([import('../shared/analysis/index.mjs'),import('../shared/analysis/synthetic.mjs')]);const end=Date.now();return analyze(synthetic({days:days+2,end}),{from:end-days*86400000,to:end,permutations:299});}return api.action('analysis',{days});}
 async function loadForecast(){if(preview){const [{evaluate},{synthetic}]=await Promise.all([import('../shared/analysis/forecast.mjs'),import('../shared/analysis/synthetic.mjs')]);const end=Date.now(),d=synthetic({days:40,end,longterm:true});return evaluate(d.glucose,{to:end});}return api.action('analysis',{kind:'forecast'});}
 async function loadBody(day?:string|null,avg?:number){if(preview){const [B,{synthetic},T]=await Promise.all([import('../shared/analysis/body.mjs'),import('../shared/analysis/synthetic.mjs'),import('../shared/analysis/time.mjs')]);const end=Date.now(),d=synthetic({days:60,end,body:true}),days=B.bodyDays(d),k=day&&days.includes(day)?day:days[0],trends=B.bodyTrends(d,{day:k});
  if(avg)return {days,day:k,avg,average:B.bodyAverage(d,{days:days.filter((x:string)=>x<=k&&x>T.addDays(k,-avg))}),trends};
  return {days,...B.bodyDay(d,{day:k,now:end}),usual:B.bodyAverage(d,{days:days.filter((x:string)=>x<k&&x>=T.addDays(k,-14))}),trends};}
  return api.action('analysis',{kind:'body',day:day||undefined,avg});}
 async function loadLongterm(){if(preview){const [{longterm},{synthetic}]=await Promise.all([import('../shared/analysis/longterm.mjs'),import('../shared/analysis/synthetic.mjs')]);const end=Date.now();return longterm(synthetic({days:240,end,longterm:true,unusual:[228,200]}),{from:end-240*86400000,to:end,permutations:299});}return api.action('analysis',{kind:'longterm'});}
 async function act(type:string,payload:any={}){try{const r=await api.action(type,payload);if(r?.error&&!['test'].includes(type))setToast(r.error);else if(type==='save-profile')setToast('Profil gespeichert.');return r;}catch(e){setToast('Aktion fehlgeschlagen. Läuft Haze noch?');return {error:'Verbindung unterbrochen'};}}
 if(fatal)return <main className="fatal"><span className="brand">Haze</span><h1>Verbindung zur App fehlt.</h1><p>{fatal}</p><button className="button primary" onClick={()=>location.reload()}>Erneut versuchen</button></main>;
 if(!state)return <main className="loading"><span className="brand">Haze</span><p>Deine Ansicht wird geladen …</p></main>;
 if(overlay||taskbar)return <><Widget state={state} act={act} now={now} taskbar={taskbar}/>{toast&&<div role="status" className="toast n-liquid panel">{toast}</div>}</>;
 const c=state.config,f=freshness(state.feed.entries,now,c.staleMinutes),tirFor=(h:number)=>{const r=state.feed.entries.filter((e:any)=>e.time>=now-h*3600000);return r.length?Math.round(r.filter((e:any)=>category(e.value)==='normal').length/r.length*100):null;},tir=tirFor(hours);
 const dark=c.theme==='dark'||c.theme==='system'&&!!state.systemDark,hm=(t:number)=>new Date(t).toLocaleTimeString('de-DE',{hour:'2-digit',minute:'2-digit'}),bpm=state.garmin?.name&&liveHeartRate(state.garmin,now)?state.garmin.reading?.bpm:null;
 const facts=[
  {key:'range',icon:'drop',title:'Im Zielbereich',sub:`letzte ${hours} Std. · 70–180 mg/dL`,value:tir==null?'—':`${tir} %`,onClick:()=>setPage(1)},
  bpm!=null?{key:'pulse',icon:'heart',title:'Puls',sub:state.garmin.name,value:`${bpm} bpm`,onClick:()=>setSettings('garmin')}:{key:'pulse',icon:'heart',title:'Puls',sub:'Garmin-Uhr verbinden',value:'+',invite:true,onClick:()=>setSettings('garmin')},
  sleepSpan&&{key:'sleep',icon:'moon',title:'Letzte Nacht',sub:`${hm(sleepSpan.start)}–${hm(sleepSpan.end)} · Garmin`,value:`${((sleepSpan.end-sleepSpan.start)/3600000).toLocaleString('de-DE',{maximumFractionDigits:1})} h`,onClick:()=>setPage(2)},
  {key:'widget',icon:'widget',title:'Widget',sub:`Profil ${c.profile} · ${c.clickThrough?'durchklickbar, '+String(c.shortcut||'').replace('CommandOrControl','Strg').replace('Shift','Umschalt')+' löst':c.locked?'Position gesperrt':'frei verschiebbar'}`,value:state.overlayVisible?'sichtbar':'ausgeblendet',onClick:()=>act(state.overlayVisible?'hide-overlay':'overlay')},
  {key:'source',icon:state.feed.error?'wifi-off':'check',title:'Datenquelle',sub:c.source==='demo'?'Beispieldaten, keine echten Werte':state.feed.error?'Verbindung unterbrochen':'Nur lesender Zugriff',value:c.source==='demo'?'Demo':'Nightscout',onClick:()=>setSettings('connection')},
 ].filter(Boolean);
 return <><main className="dashboard"><header className="header" data-native={desktop}><div className="wordmark"><span className="brand">Haze</span></div><div className="header-right"><div className="clock">{new Date(now).toLocaleTimeString('de-DE',{hour:'2-digit',minute:'2-digit'})}<span>{new Date(now).toLocaleDateString('de-DE',{day:'2-digit',month:'short'})}</span></div><div className={'topbar'+(settings?' away':'')}><button className={'cog'+(settings?' on':'')} aria-label={state.update?.status==='available'?'Einstellungen – Update verfügbar':'Einstellungen'} title={state.update?.status==='available'?'Einstellungen · Update verfügbar':'Einstellungen'} onClick={()=>setSettings(settings?null:state.update?.status==='available'?'app':'connection')}><svg viewBox="0 0 20 20" fill="none" aria-hidden="true"><path d="M3 5.5h14M3 10h14M3 14.5h14" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round"/><g fill="var(--card)" stroke="currentColor" strokeWidth="1.8"><circle className="k1" cx="7" cy="5.5" r="2"/><circle className="k2" cx="13" cy="10" r="2"/><circle className="k3" cx="8.5" cy="14.5" r="2"/></g></svg>{state.update?.status==='available'&&<i className="n-dot"/>}</button>
 <button className="tgl" role="switch" aria-checked={dark} aria-label="Dunkelmodus" title={c.theme==='system'?'Hell oder dunkel (folgt sonst Windows; „System“ unter Einstellungen › Anzeige)':'Hell oder dunkel'} onClick={()=>act('settings',{theme:dark?'light':'dark'})}><span className="knob"/><svg className="sun" viewBox="0 0 20 20" fill="none" aria-hidden="true"><circle cx="10" cy="10" r="3.7" stroke="currentColor" strokeWidth="1.8"/><path d="M10 1.4v1.9M10 16.7v1.9M18.6 10h-1.9M3.3 10H1.4M16.1 3.9l-1.3 1.3M5.2 14.8l-1.3 1.3M16.1 16.1l-1.3-1.3M5.2 5.2L3.9 3.9" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round"/></svg><svg className="moon" viewBox="0 0 20 20" fill="none" aria-hidden="true"><path d="M16.8 12.4A7.3 7.3 0 017.6 3.2a7.3 7.3 0 109.2 9.2z" stroke="currentColor" strokeWidth="1.8" strokeLinejoin="round"/></svg></button></div></div></header>
 <div className="toolbar"><span className={'source-tag '+(c.source==='demo'?'demo':'')}><i/>{c.source==='demo'?'DEMODATEN':'NIGHTSCOUT'}{preview?' · VORSCHAU':''}</span><div className="toolbar-actions"><PageTabs page={page} onPage={setPage} labels={PAGES}/><label className="profile-select"><span>PROFIL</span><select aria-label="Profil wählen" value={c.profile} onChange={e=>act('profile',{name:e.target.value})}><option>Arbeit</option><option>Gaming</option></select></label><button className="button secondary compact-button" onClick={()=>act('overlay')}><Icon name="widget" size={16}/>Widget<Icon name="open" size={15}/></button></div></div>
 {['available','downloading','installing'].includes(state.update?.status)&&<div className="notice update-note n-liquid panel" role="status"><Icon name="download" size={16}/><span>{state.update.message}</span>{state.update.status==='available'&&<button className="button primary compact-button" onClick={()=>act('install-update')}>Installieren</button>}</div>}
 <Pager page={page} onPage={setPage} labels={PAGES}><div>
 <section className="hero" aria-label="Aktueller Glukosewert"><Value state={state} now={now}/></section><ErrorNote state={state}/>
 <section className="chart-card"><div className="card-top"><div><span className="eyebrow">DEIN VERLAUF</span></div><span className="chart-label">{c.unit}</span></div><Chart entries={state.feed.entries} hours={hours} unit={c.unit} now={now} heart={state.garmin?.history} heartActive={!!state.garmin?.connected} forecast={forecast} sleep={sleepSpan}/></section>
 <div className="range-picker segmented" role="group" aria-label="Zeitraum">{[3,6,12,24].map(h=>{const t=tirFor(h);return <button key={h} aria-pressed={hours===h} className={hours===h?'active':''} onClick={()=>setHours(h)} title={t==null?`${h} Stunden`:`${h} Stunden · ${t} % im Zielbereich`} aria-label={t==null?`${h} Stunden`:`${h} Stunden, ${t} Prozent im Zielbereich`}>{h}<span> Std.</span>{t!=null&&<i className="tir" style={{['--p' as any]:t/100}}/>}</button>})}</div>
 <Facts items={facts} view={factView} onView={(v:string)=>{setFactView(v);localStorage.setItem('haze-now-view',v);}}/>
 <SwipeHint title="Auswertung" text="Zeit im Bereich, Langzeit und Datenquellen · nach links wischen" onClick={()=>setPage(1)}/>
 </div><div><Analysis state={state} unit={c.unit} load={loadAnalysis} loadLong={loadLongterm} loadForecast={loadForecast} act={act} openSettings={setSettings} active={page===1}/><SwipeHint title="Körper" text="Schlaf, Body Battery, Stress und Schritte · nach links wischen" onClick={()=>setPage(2)}/></div><BodyPage state={state} load={loadBody} unit={c.unit} active={page===2}/></Pager>
 <footer><span>Haze <span className="muted">/</span> {state.version}</span><span>{c.source==='demo'?'Demomodus · frei erfundene Messwerte':'Zusätzliche Anzeige · Dexcom-Warnungen weiter verwenden'}</span><button onClick={()=>act('refresh')}><Icon name="refresh" size={13}/>Aktualisieren</button></footer>
 </main>{!c.configured&&!preview&&<div className="backdrop"><section className="setup n-liquid panel" data-refract="10" role="dialog" aria-modal="true" aria-label="Einrichtung"><span className="brand">Haze</span><div className="eyebrow">WILLKOMMEN IN DEINER ANSICHT</div><h1>Weniger suchen.<br/>Mehr im Blick.</h1><p className="muted">Deine Glukosewerte, ruhig und übersichtlich.</p><ConnectionForm wizard state={state} act={act} onDone={()=>{}}/></section></div>}{settings&&<SettingsPanel state={state} garmin={garmin} act={act} close={()=>setSettings(null)} initial={settings}/>} {toast&&<div role="status" className="toast n-liquid panel">{toast}</div>}</>;
}
createRoot(document.getElementById('root')!).render(preview&&new URLSearchParams(location.search).has('docklab')?<DockLab/>:<App/>);


