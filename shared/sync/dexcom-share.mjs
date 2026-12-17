// Dexcom Share (Antwort von ReadPublisherLatestGlucoseValues) → Messwerte wie aus Nightscout. Abruf und Anmeldung macht die iPhone-App.
// Einträge: {WT:'Date(1765800000000)', Value:123, Trend:'Flat' oder 4}. Ältere Konten liefern den Trend als Zahl 1–7.
import {normalize} from '../model.mjs';
const TRENDS=[null,'DoubleUp','SingleUp','FortyFiveUp','Flat','FortyFiveDown','SingleDown','DoubleDown'];
export function shareEntries(list,now=Date.now()){
 const raw=(Array.isArray(list)?list:[]).map(r=>({date:Number(/Date\((\d+)/.exec(r?.WT??r?.ST??'')?.[1]),sgv:r?.Value,direction:typeof r?.Trend==='number'?TRENDS[r.Trend]:r?.Trend}));
 return normalize(raw,now).entries.map(e=>({...e,source:'share'}));
}
