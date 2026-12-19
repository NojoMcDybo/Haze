import test from 'node:test';
import assert from 'node:assert/strict';
import {loadAt,mealFactor,carbFactor,FACTOR} from '../shared/analysis/carbfactor.mjs';
import {mealList} from '../shared/analysis/meal.mjs';
const M=60000,H=3600000,D=86400000,tz='Europe/Berlin',now=Date.UTC(2026,11,19,18);
const flat=(from,to,v=120)=>{const g=[];for(let t=from;t<=to;t+=5*M)g.push({time:t,value:typeof v==='function'?v(t):v});return g;};

test('Belastung: Garmin-Last zählt, ohne Last die Minuten', ()=>{
 const run={start:now-10*H,end:now-10*H+52*M,type:'running',load:84};
 const l=loadAt([run],now,tz);assert.equal(l.load,84);assert.equal(l.high,true);assert.deepEqual(l.top,{type:'running',minutes:52,part:'Morgen'});
 assert.equal(loadAt([{...run,load:null}],now,tz).high,true);// 52 min ≥ 30
 assert.equal(loadAt([{...run,load:40}],now,tz).high,false);
 assert.equal(loadAt([run],now-11*H,tz).minutes,0);// Lauf erst danach
});

test('KH-Faktor einer Mahlzeit: gebolt und laut Verlauf mit ISF', ()=>{
 const t=now-5*H,m={time:t,kh:60,bolus:{time:t,insulin:6,isf:40}};
 // Glukose 120 → 160 nach 3 h: 1 E fehlte, also 60 g / 7 E
 const g=flat(t-H,t+4*H,x=>x<t+2.5*H?120:160);
 assert.deepEqual(mealFactor(m,g,[]),{bolused:10,after:8.6,auto:0});
 // Control-IQ gibt 0,5 E nach: zählt zum gebrauchten Insulin
 const auto=[{type:'bolus',event:'Automatische Korrektur',insulin:.5,time:t+H}];
 assert.equal(mealFactor(m,g,auto).after,r1(60/7.5));
 assert.equal(mealFactor({...m,bolus:{time:t,insulin:6}},g,[]).after,null);// ohne ISF nur gebolt
 assert.equal(mealFactor({...m,bolus:null},g,[]),null);
});
const r1=x=>Math.round(x*10)/10;

test('Schätzung jetzt: Gruppe nach Belastung, 7 Tagesbalken, Pumpe', ()=>{
 const treatments=[],activities=[];
 for(let d=1;d<=10;d++){const t=now-d*D;treatments.push({id:'b'+d,type:'bolus',event:'Bolus',time:t,insulin:6,carbs:d%2?60:72,ratio:10,isf:40});
  if(!(d%2))activities.push({start:t-3*H,end:t-2*H,type:'running',load:90});}
 const glucose=flat(now-11*D,now),meals=mealList(treatments,[]);
 const f=carbFactor(meals,{glucose,treatments,activities,tz,now});
 assert.equal(f.pump,10);assert.equal(f.isf,true);
 assert.equal(f.load.high,false);assert.equal(f.split,true);assert.equal(f.value,10);// heute ruhig: nur ruhige Tage (60 g / 6 E)
 const sport=carbFactor(meals,{glucose,treatments,activities:[...activities,{start:now-5*H,end:now-4*H,load:80}],tz,now});
 assert.equal(sport.value,12);assert.equal(sport.load.high,true);// Sporttage: 72 g / 6 E
 assert.equal(f.days.length,7);assert.equal(f.days.at(-1).today,true);assert.equal(f.days.at(-1).value,null);
 assert.deepEqual(f.days.slice(-3,-1).map(d=>[d.value,d.high]),[[12,true],[10,false]]);
 assert.equal(carbFactor([],{now}).value,null);
 assert.ok(FACTOR.minMeals>=3);
});
