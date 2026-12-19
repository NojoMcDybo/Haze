// iPhone: Health-Umwandlung, Dexcom-Share-Antwort und das Bündel für JavaScriptCore (ohne Node-Globale).
import test from 'node:test';import assert from 'node:assert/strict';import vm from 'node:vm';
import {bundle} from '../ios/engine.mjs';
import {fromHealth,sleepNights,lastNight} from '../shared/sync/health.mjs';
import {shareEntries} from '../shared/sync/dexcom-share.mjs';
import {analyze} from '../shared/analysis/index.mjs';
import {synthetic} from '../shared/analysis/synthetic.mjs';
const H=3600e3,M=60e3,tz='Europe/Berlin',t0=Date.UTC(2026,11,10,22);

test('Schlaf: eine Quelle, Abschnitte zusammen, Nickerchen raus',()=>{
 const s=(a,b,stage,source='garmin')=>({start:t0+a*H,end:t0+b*H,stage,source});
 const n=sleepNights([s(0,2,'core'),s(2,3,'deep'),s(3,3.25,'awake'),s(3.25,4,'rem'),s(5.5,7,'core'),s(0,8,'asleep','iphone'),s(-9,-8,'core'),s(-1,9,'inBed')],tz);
 assert.equal(n.length,1);
 assert.deepEqual({...n[0]},{night:'2026-12-11',start:t0,end:t0+7*H,score:null,deep:60,light:210,rem:45,awake:15,hrv:null,rhr:null});
 const l=lastNight([s(0,2,'core'),s(2,3,'deep'),s(3,3.25,'awake'),s(3.25,4,'rem'),s(5.5,7,'core'),s(0,8,'asleep','iphone'),s(30,31,'core')]);
 assert.deepEqual(l,{start:t0,end:t0+7*H,stages:[[t0,t0+2*H,'light'],[t0+2*H,t0+3*H,'deep'],[t0+3*H,t0+3.25*H,'awake'],[t0+3.25*H,t0+4*H,'rem'],[t0+5.5*H,t0+7*H,'light']]});
 assert.equal(lastNight([]),null);
});
test('Health: Tage aus Schritten und Ruhepuls, Werte als Dexcom-Quelle',()=>{
 const d=fromHealth({glucose:[[t0,120],[t0+5*M,'x']],hr:[[t0+M,80],[t0,70]],steps:[[Date.UTC(2026,11,10,23),8000.4]],rhr:[[t0+9*H,52]],workouts:[{id:'a',start:t0,end:t0+H,type:'running'},{id:'b',start:t0,end:t0}]},{tz});
 assert.deepEqual(d.glucose,[{time:t0,value:120,source:'dexcom'}]);
 assert.deepEqual(d.hr.map(h=>h.bpm),[70,80]);
 assert.deepEqual(d.daily,[{date:'2026-12-11',steps:8000,rhr:52}]);
 assert.equal(d.activities.length,1);assert.equal(d.activities[0].id,'health:a');
});
test('Dexcom Share: Zeit aus WT, Trend als Text oder Zahl, Unsinn raus',()=>{
 const e=shareEntries([{WT:'Date(1765800000000)',Value:140,Trend:'FortyFiveUp'},{WT:'/Date(1765800300000)/',Value:150,Trend:3},{WT:'Date(1765800600000)',Value:900},{WT:'kaputt',Value:100}],1765900000000);
 assert.deepEqual(e,[{time:1765800000000,value:140,trend:'FortyFiveUp',source:'share'},{time:1765800300000,value:150,trend:'FortyFiveUp',source:'share'}]);
});
test('Bündel: eigenständig, Share vor Health, gleiche Auswertung',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),data=synthetic({days:30}),last=data.glucose.at(-1);
 const health={glucose:data.glucose.map(g=>[g.time,g.value]),hr:(data.hr||[]).map(h=>[h.time,h.bpm])};
 const share=[{WT:`Date(${last.time+60e3})`,Value:111,Trend:'Flat'}];
 const r=JSON.parse(E.load(JSON.stringify({health,share,zone:tz,now:last.time+2*M})));
 assert.equal(r.current.value,111);assert.equal(r.current.source,'share');assert.equal(r.current.arrow,'→');
 // G7 per Bluetooth: neuer als Share → wird der aktuelle Wert; widerspricht Share → fällt weg, Abweichung gemeldet.
 const g=JSON.parse(E.load(JSON.stringify({health,share,g7:[[last.time+60e3,112,0],[last.time+5*M,118,1.2]],zone:tz,now:last.time+6*M})));
 assert.equal(g.current.source,'g7');assert.equal(g.current.value,118);assert.equal(g.current.arrow,'↗');assert.equal(g.g7.matched,1);
 const b=JSON.parse(E.load(JSON.stringify({health,share,g7:[[last.time+60e3,160,0],[last.time+5*M,170,0]],zone:tz,now:last.time+6*M})));
 assert.equal(b.current.source,'share');assert.equal(b.g7.mismatch.g7,160);
 const a=JSON.parse(E.analyze(JSON.stringify({days:14,permutations:49})));
 const to=last.time+M+5*M,direct=JSON.parse(JSON.stringify(analyze({hr:data.hr,glucose:[...data.glucose.map(g=>({...g,source:'dexcom'})),{time:last.time+M,value:111,source:'share'}]},{from:to-14*864e5,to,tz,permutations:49})));
 assert.deepEqual(a.summary,direct.summary);assert.deepEqual(a.movement,direct.movement);assert.equal(a.agp.length,96);
});
test('Bündel: Tandem-Ereignisse werden Behandlungen und Pumpenstatus',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx);
 const tandem=[{eventCode:279,sequenceGroup:1,sequenceNumber:1,pumpDateTime:'2026-12-16T08:00:00',eventProperties:{commandedRateSource:3,commandedRate:900,profileBasalRate:800}},
  {eventCode:20,sequenceGroup:1,sequenceNumber:2,pumpDateTime:'2026-12-16T09:00:00',eventProperties:{bolusId:1,insulinDelivered:2,iob:2.5}}];
 const r=JSON.parse(E.load(JSON.stringify({health:{glucose:[[Date.UTC(2026,11,16,8),120]]},share:[],tandem,zone:tz,now:Date.UTC(2026,11,16,9)})));
 assert.equal(r.counts.treatments,2);assert.equal(r.pump.basal.source,'Control-IQ');assert.equal(r.pump.iob.value,2.5);
});
test('Bündel: Belastungs-Vorschau antwortet, auch ohne genug Daten',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx);
 assert.equal(E.outlook(JSON.stringify({hr:120,glucose:140})),'null');
 E.load(JSON.stringify({health:{glucose:[[Date.UTC(2026,11,16,8),120]],hr:[[Date.UTC(2026,11,16,8),120]]},share:[],zone:tz,now:Date.UTC(2026,11,16,9)}));
 const o=JSON.parse(E.outlook(JSON.stringify({hr:120,glucose:140})));
 assert.equal(o.zone,'zügig');assert.equal(o.horizons[1].change,null);
});
test('Bündel: Prognose erst nach load, nur wenn sie die Fortschreibung schlägt',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),t0=Date.UTC(2026,9,1),glucose=[];
 for(let t=t0;t<t0+40*864e5;t+=5*M)glucose.push([t,Math.round(150+50*Math.sin(2*Math.PI*(t-t0)/(3*3600e3)))]);
 assert.equal(E.forecast('{}'),'null');
 const now=glucose.at(-1)[0]+M;E.load(JSON.stringify({health:{glucose},share:[],zone:tz,now}));
 await new Promise(r=>setTimeout(r,0));
 const f=JSON.parse(E.forecast(JSON.stringify({now})));
 assert.notEqual(f.best,'naive');assert.equal(f.points.length,12);assert.ok(f.points.every(p=>p.lo<=p.value&&p.value<=p.hi));
});
test('Bündel: Control-IQ erst mit Pumpendaten, dann Schätzung und Prüfung',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),t=Date.UTC(2026,11,16,9);
 const health={glucose:[[t-15*M,150],[t,165]]};
 E.load(JSON.stringify({health,share:[],zone:tz,now:t+M}));
 assert.equal(E.controlIq(JSON.stringify({now:t+M})),'null');
 const tandem=[{eventCode:279,sequenceGroup:1,sequenceNumber:1,pumpDateTime:'2026-12-16T10:00:00',eventProperties:{commandedRateSource:3,commandedRate:1600,profileBasalRate:800}}];
 E.load(JSON.stringify({health,share:[],tandem,zone:tz,now:t+M}));
 const r=JSON.parse(E.controlIq(JSON.stringify({now:t+M})));
 assert.equal(r.estimate.action,'increase');assert.equal(r.check.n,1);assert.equal(r.check.confusion.increase.increase,1);assert.equal(r.check.shown,false);
});
test('Bündel: Entwicklermodus liefert alle Karten ohne Konten',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),now=Date.UTC(2026,11,16,15,2);
 const r=JSON.parse(E.demo(JSON.stringify({zone:tz,now})));
 assert.equal(r.current.source,'simulation');assert.ok(now-r.current.time<=5*M);assert.ok(r.current.arrow);
 assert.equal(r.pump.basal.source==='Control-IQ'||r.pump.basal.source==='Pause',true);assert.equal(r.counts.days,98);
 // Grafiken: Basal-Stufen der letzten 6 h (aufsteigend, ohne doppelte Stufen), HRV 14 Nächte, Body Battery und Stress seit Mitternacht.
 assert.ok(r.basal.length>=2&&r.basal.every((x,i)=>x.length===3&&x[0]>=now-6*60*M&&(!i||x[0]>r.basal[i-1][0])));
 assert.ok(r.basal.every((x,i)=>!i||x[1]!==r.basal[i-1][1]||x[2]!==r.basal[i-1][2]));
 assert.equal(r.body.hrvNights.length,14);assert.ok(r.body.hrvNights.every(([n,v])=>/^\d{4}-\d\d-\d\d$/.test(n)&&v>0));
 assert.ok(r.body.batteryToday.length>0&&r.body.batteryToday.every(([t])=>t<=now));
 assert.ok(r.body.stressToday.length>0&&r.body.stressToday.length<=24);
 // Widget Schlaf + Glukose: Phasen der letzten Nacht, Glukose nur in der Nacht; Ruhepuls mit Vergleich.
 const ln=r.body.lastNight;assert.ok(ln&&ln.stages.length>3&&ln.end>ln.start&&ln.end<=now);
 assert.ok(ln.glucose.length>20&&ln.glucose.every(([t])=>t>=ln.start&&t<=ln.end));
 assert.ok(r.body.rhr===null||r.body.rhr.value>0);
 // Verlauf auf „Jetzt“: 48 h, die letzte Nacht mit Phasen, Bolus und Essen aus der Simulation.
 const tl=JSON.parse(E.timeline(JSON.stringify({now})));
 assert.ok(tl.glucose.length>400&&tl.glucose.every(([t])=>t>=now-48*60*M&&t<=now+5*M));
 assert.ok(tl.nights.length>=1&&tl.nights.at(-1).stages.length>3&&tl.nights.at(-1).asleep>180);
 assert.ok(tl.boluses.length>0&&tl.boluses.every(b=>b.insulin>0&&typeof b.auto==='boolean'));
 assert.ok(Array.isArray(tl.meals)&&Array.isArray(tl.workouts));
 await new Promise(x=>setTimeout(x,0));
 const c=JSON.parse(E.controlIq(JSON.stringify({now})));assert.ok(c.check.shown);assert.ok(c.check.agreement<1);
 const o=JSON.parse(E.outlook(JSON.stringify({hr:140,glucose:150})));assert.ok(o.horizons[1].change<0);
 const a=JSON.parse(E.analyze(JSON.stringify({days:14,permutations:49})));assert.ok(a.movement.n>0);
});
test('Bündel: Basalbedarf aus der Simulation erkennt Ruhepuls-Tage und Wechsel',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),now=Date.UTC(2026,11,16,15,2);
 E.demo(JSON.stringify({zone:tz,now}));
 const b=JSON.parse(E.basalDays(JSON.stringify({now}))),by=Object.fromEntries(b.types.map(t=>[t.key,t]));
 assert.ok(by.rhr.diff>10);assert.ok(by.sport.diff<0);
 assert.ok(b.switches.some(s=>s.direction==='up'&&s.types.rhr>=2));assert.ok(b.today);
});
test('Bündel: Garmin-Plan, Tagesaufbereitung und Zusammenführung mit Health',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),now=Date.UTC(2026,11,16,9);
 assert.deepEqual(JSON.parse(E.garminPlan(JSON.stringify({now,zone:tz}))),[]);
 const plan=JSON.parse(E.garminPlan(JSON.stringify({now,zone:tz,displayName:'a b',budget:7,fetched:{'2026-12-10':{daily:now,sleep:now,stress:now,hrv:now,readiness:now,trainingStatus:now}}})));
 assert.deepEqual(plan.map(p=>p.date),['2026-12-16','2026-12-15','2026-12-14','2026-12-13','2026-12-12','2026-12-11','2026-12-09']);// 10. nach Abschluss abgerufen
 assert.equal(plan[0].paths.daily,'usersummary-service/usersummary/daily/a%20b?calendarDate=2026-12-16');
 const T=Date.UTC(2026,11,16,5),raw={daily:JSON.stringify({calendarDate:'2026-12-16',restingHeartRate:51,averageStressLevel:28,bodyBatteryHighestValue:90}),
  sleep:JSON.stringify({dailySleepDTO:{calendarDate:'2026-12-16',sleepStartTimestampGMT:T-7*H,sleepEndTimestampGMT:T,deepSleepSeconds:3600,sleepScores:{overall:{value:77}}}}),
  hrv:JSON.stringify({hrvSummary:{lastNightAvg:44}}),stress:JSON.stringify({stressValuesArray:[[T,20]],bodyBatteryValuesArray:[[T,'MEASURED',71,2]]}),readiness:'kaputt'};
 const day=JSON.parse(E.garminDay(JSON.stringify({date:'2026-12-16',raw})));
 assert.equal(JSON.parse(day.rows).sleep[0].hrv,44);assert.equal(JSON.parse(day.series).length,2);
 const r=JSON.parse(E.load(JSON.stringify({health:{glucose:[[now-10*M,120]],rhr:[[Date.UTC(2026,11,15,23),55]]},share:[],zone:tz,now,
  garmin:{rows:[day.rows],series:[day.series]}})));
 assert.deepEqual([r.body.hrv.value,r.body.bodyBattery.value,r.body.stress.value,r.body.sleepScore.value],[44,71,20,77]);
 assert.equal(r.counts.sleeps,1);
});
test('Bündel: Wochen und Monate, Muster sowie Schlaf und Tag aus der Simulation',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),now=Date.UTC(2026,11,16,15,2);
 assert.equal(JSON.parse(E.longterm('{}')),null);assert.equal(JSON.parse(E.body('{}')),null);
 E.demo(JSON.stringify({zone:tz,now}));
 const l=JSON.parse(E.longterm(JSON.stringify({permutations:19})));
 assert.ok(l.weeks.length>=13);assert.ok(l.months.length>=3);assert.ok(l.comparisons.length);assert.equal(l.patterns.dayTypes.status,'gefunden');
 const b=JSON.parse(E.body(JSON.stringify({now})));
 assert.equal(b.day,b.days[0]);assert.ok(b.night.hours>0);assert.equal(b.usual.days,14);assert.ok(b.trends.some(t=>t.key==='sleepScore'));
});
test('Bündel: Mahlzeiten aus Pumpen-KH und Eintrag, Ansicht, BLS und Barcode',async()=>{
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);
 const E=vm.runInContext('HazeEngine',ctx),now=Date.UTC(2026,11,18,21);
 E.demo(JSON.stringify({zone:tz,now}));
 const pump=JSON.parse(E.meals(JSON.stringify({now})));
 assert.ok(pump.length>10&&pump.every(m=>m.source==='pump'&&m.kh>0&&m.bolus));
 const t=pump[3].time,logged=[{id:'h1',time:t+5*M,name:'Nudeln',kh:80,f:30,ew:20,items:[{name:'Nudeln',suche:'Teigwaren'}]}];
 const l=JSON.parse(E.meals(JSON.stringify({logged,now})));
 assert.equal(l.length,pump.length);assert.equal(l.find(m=>m.id==='h1').bolus.carbs,pump[3].kh);
 const v=JSON.parse(E.meal(JSON.stringify({logged,id:'h1',hours:4})));
 assert.ok(v.points.length>40&&v.curves.length===55&&v.tiles.peak);
 assert.ok(v.factor.bolused>0&&v.factor.load);// Demo ohne ISF: nur gebolt
 const f=JSON.parse(E.factor(JSON.stringify({logged,now})));
 assert.equal(f.days.length,7);assert.ok(f.n>=3&&f.value>0);
 assert.equal(JSON.parse(E.foods(JSON.stringify({query:'Banane',n:1})))[0].name,'Banane roh');
 const n=JSON.parse(E.nutrients(JSON.stringify({items:[{name:'Banane',suche:'Banane',menge:120,einheit:'g',src:'gesagt'}]})));
 assert.equal(n.rows[0].food.name,'Banane roh');assert.ok(n.total.kh>15&&n.total.kh<25);
 assert.equal(JSON.parse(E.offFood(JSON.stringify({code:'1',json:{status:0}}))),null);
});
