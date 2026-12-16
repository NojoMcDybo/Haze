// Dexcom G7 direkt per Bluetooth (ios/Haze/DexcomBLE.swift liest mit, solange die Dexcom-App die Verbindung hält).
// Eingang [[Zeit ms, mg/dl, Trend mg/dl/min oder null]]. Abgleich mit Share: Werte zur selben Zeit (±150 s), die um mehr als
// 10 mg/dl und 10 % abweichen, sprechen für einen Lesefehler; dann gelten die Sensorwerte der letzten 2 h nicht, Share schon.
export const G7={window:150000,abs:10,rel:.1,recheck:2*3600000};

// Schwellen wie G7SensorKit (LoopKit, MIT): Trend in mg/dl je Minute → Richtung wie bei Share/Nightscout.
export function g7Direction(rate){
 if(!Number.isFinite(rate))return null;
 return rate<=-3?'DoubleDown':rate<=-2?'SingleDown':rate<=-1?'FortyFiveDown':rate<1?'Flat':rate<2?'FortyFiveUp':rate<3?'SingleUp':'DoubleUp';
}

export function g7Entries(list,now=Date.now()){
 return (Array.isArray(list)?list:[]).filter(r=>Array.isArray(r)&&Number.isFinite(r[0])&&r[0]<=now&&Number.isFinite(r[1])&&r[1]>=40&&r[1]<=400)
  .map(([time,value,rate])=>({time,value,trend:g7Direction(rate),source:'g7'})).sort((a,b)=>a.time-b.time);
}

// Ergebnis: Sensorwerte, die gelten, Zahl der bestätigten und die letzte Abweichung.
export function checkG7(share,g7,now=Date.now()){
 let matched=0,mismatch=null;
 for(const g of g7){
  const s=share.find(x=>Math.abs(x.time-g.time)<=G7.window);if(!s)continue;
  if(Math.abs(s.value-g.value)>Math.max(G7.abs,G7.rel*s.value))mismatch={time:g.time,g7:g.value,share:s.value};else matched++;
 }
 const bad=mismatch&&now-mismatch.time<=G7.recheck;
 return {entries:bad?g7.filter(g=>g.time<mismatch.time-G7.recheck):g7,matched,mismatch:bad?mismatch:null};
}
