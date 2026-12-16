// Control-IQ-Schätzung: Was tut die Pumpe vermutlich gerade? Nach den veröffentlichten Regeln (Tandem-Kurzanleitungen
// „Control-IQ“ und „Exercise Activity“): Vorhersage 30 min voraus, Ziel 112,5–160 mg/dL; Basal runter unter 112,5,
// Stopp unter 70 (Sport 80), hoch über 160; automatische Korrektur über 180, höchstens einmal je Stunde, 60 % der Korrektur
// auf 110. Sport 140–160, Schlaf 112,5–120 ohne automatische Korrektur.
// Tandems eigene Vorhersage (mit aktivem Insulin) ist nicht öffentlich; hier nur der CGM-Trend. Deshalb wird die Schätzung
// rückwärts gegen die tatsächlich abgegebene Basalrate geprüft und nur als „vermutlich“ gezeigt.
import {MIN,HOUR} from './time.mjs';
import {valueNear} from './context.mjs';
export const CIQ={horizon:30,
 modes:{normal:{low:112.5,high:160,stop:70,auto:true,label:'Normal'},sleep:{low:112.5,high:120,stop:70,auto:false,label:'Schlaf'},exercise:{low:140,high:160,stop:80,auto:true,label:'Sport'}},
 autoAbove:180,autoEvery:HOUR,minN:100,show:.6};
export const ACTIONS={stop:'Basal gestoppt',decrease:'Basal gesenkt',profile:'Basal laut Profil',increase:'Basal erhöht'};

// 30-min-Vorhersage aus dem Trend der letzten 15 min.
export function predict30(entries,t){
 const now=valueNear(entries,t,6*MIN,1*MIN),past=valueNear(entries,t-15*MIN,4*MIN,4*MIN);
 return now==null||past==null?null:{now,predicted:Math.round(now+(now-past)/15*CIQ.horizon)};
}
export function modeAt(treatments,t){
 const on=type=>treatments.some(x=>x.type===type&&x.time<=t&&x.time+(x.duration||0)*MIN>t);
 return on('exercise_mode')?'exercise':on('sleep_mode')?'sleep':'normal';
}
export function decide(predicted,mode='normal'){
 const m=CIQ.modes[mode]??CIQ.modes.normal;
 return predicted<m.stop?'stop':predicted<m.low?'decrease':predicted>m.high?'increase':'profile';
}
// Was die Pumpe wirklich tat: abgegebene gegen Profilrate.
export function actual(rate,profile){
 if(!Number.isFinite(rate))return null;if(rate===0)return 'stop';if(!(profile>0))return null;
 return rate<profile*.95?'decrease':rate>profile*1.05?'increase':'profile';
}

// Rückwärtsprüfung an jedem Basal-Ereignis von Profil oder Control-IQ (temporäre Raten zählen nicht).
export function ciqCheck(entries,treatments){
 const keys=Object.keys(ACTIONS),confusion=Object.fromEntries(keys.map(k=>[k,Object.fromEntries(keys.map(j=>[j,0]))]));
 let n=0,hit=0;
 for(const b of treatments){
  if(b.type!=='basal'||!['Profil','Control-IQ','Pause'].includes(b.notes))continue;
  const truth=actual(b.rate,b.profile),p=predict30(entries,b.time);if(!truth||!p)continue;
  const guess=decide(p.predicted,modeAt(treatments,b.time));confusion[truth][guess]++;n++;if(truth===guess)hit++;
 }
 const autos=treatments.filter(t=>t.type==='bolus'&&t.event==='Automatische Korrektur').map(t=>predict30(entries,t.time)).filter(Boolean);
 return {n,agreement:n?Math.round(hit/n*100)/100:null,confusion,
  auto:{n:autos.length,predictedAbove:autos.filter(p=>p.predicted>CIQ.autoAbove).length},
  shown:n>=CIQ.minN&&hit/n>=CIQ.show};
}

// Schätzung für jetzt. lastAuto: Zeit der letzten automatischen Korrektur (ms) oder null.
export function ciqNow(entries,{now,mode='normal',lastAuto=null}){
 const p=predict30(entries,now);if(!p)return null;
 const m=CIQ.modes[mode]??CIQ.modes.normal,action=decide(p.predicted,mode);
 const autoDue=m.auto&&p.predicted>CIQ.autoAbove&&(lastAuto==null||now-lastAuto>=CIQ.autoEvery);
 return {now:p.now,predicted:p.predicted,mode,modeLabel:m.label,range:{low:m.low,high:m.high,stop:m.stop},action,text:ACTIONS[action],autoDue,
  autoText:autoDue?'automatische Korrektur fällig (60 % der Korrektur auf 110)':m.auto?null:'im Schlafmodus keine automatische Korrektur'};
}
