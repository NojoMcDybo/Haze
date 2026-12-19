// Verlauf auf „Jetzt“ (iPhone, Runde 7): 48 h Glukose, Nächte mit Phasen, Training, Essen und Bolus.
import test from 'node:test';import assert from 'node:assert/strict';
import {timeline} from '../shared/analysis/timeline.mjs';
import {sleepStages,lastNight} from '../shared/sync/health.mjs';
const M=60e3,H=3600e3,now=Date.UTC(2026,11,19,18);

test('Verlauf: nur die letzten 48 h, Bolus mit Automatik, Essen aus Eintrag und Pumpe, Training',()=>{
 const glucose=Array.from({length:60*24/5*3},(_,i)=>({time:now-72*H+i*5*M,value:100+i%40}));
 const treatments=[
  {id:'a',time:now-50*H,type:'bolus',event:'Bolus',insulin:3},
  {id:'b',time:now-5*H,type:'bolus',event:'Bolus',insulin:6.4,carbs:65},
  {id:'c',time:now-4*H,type:'bolus',event:'Automatische Korrektur',insulin:0.6},
  {id:'d',time:now-3*H,type:'basal',rate:0.8},
  {id:'e',time:now-2*H,type:'bolus',event:'Bolus',insulin:1.2},
 ];
 const logged=[{id:'m1',time:now-2*H-5*M,name:'Apfel',kh:14},{id:'m0',time:now-60*H,name:'alt',kh:30}];
 const activities=[{start:now-90*M,end:now-45*M,type:'running'},{start:now-60*H,end:now-59*H,type:'cycling'}];
 const t=timeline({glucose,treatments,activities},{logged,now});
 assert.ok(t.glucose.length>0&&t.glucose.every(([x])=>x>=now-48*H&&x<=now));
 assert.equal(t.glucose[0][0],now-48*H);
 assert.deepEqual(t.boluses,[{time:now-5*H,insulin:6.4,auto:false},{time:now-4*H,insulin:0.6,auto:true},{time:now-2*H,insulin:1.2,auto:false}]);
 // Pumpen-KH ohne Eintrag wird eigene Mahlzeit; der Eintrag „Apfel“ bekommt den Bolus daneben, die alte fällt raus.
 assert.deepEqual(t.meals.map(m=>[m.name,m.kh]),[['Mahlzeit',65],['Apfel',14]]);
 assert.deepEqual(t.workouts,[{start:now-90*M,end:now-45*M,type:'running'}]);
 assert.deepEqual(timeline(null,{now}),{glucose:[],nights:[],boluses:[],meals:[],workouts:[]});
});

test('Verlauf: Nächte mit Phasen und Schlafdauer ohne Wachphasen',()=>{
 const s=(a,b,stage)=>({start:now+a*H,end:now+b*H,stage,source:'watch'});
 const samples=[s(-43,-40,'core'),s(-40,-39.5,'awake'),s(-39.5,-37,'deep'),s(-19,-16,'core'),s(-16,-15,'rem'),s(-15,-14.75,'awake'),s(-14.75,-12,'deep'),s(-3,-2,'core')];
 const all=sleepStages(samples);
 assert.equal(all.length,2);assert.deepEqual(lastNight(samples),all[1]);
 const t=timeline({glucose:[]},{nights:all,now});
 assert.equal(t.nights.length,2);
 assert.equal(t.nights[1].asleep,(3+1+2.75)*60);
 assert.deepEqual(t.nights[1].stages[0],{start:now-19*H,end:now-16*H,stage:'light'});
 // Nacht, die vor dem Fenster endet, fällt weg.
 assert.equal(timeline({glucose:[]},{nights:all,now:now+30*H}).nights.length,1);
});
