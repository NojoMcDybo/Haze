import test from 'node:test';
import assert from 'node:assert/strict';
import {basalNeed,switches} from '../shared/analysis/basal.mjs';
import {dayStart,addDays} from '../shared/analysis/time.mjs';
const tz='Europe/Berlin',M=60000,H=60*M,first='2026-10-01';
// 40 Tage, Profil 0,8 E/h. Tage 20–23: Ruhepuls +6, ganztags 1,0 E/h (+25 %), 2–9 Uhr 1,2 E/h (+50 %). Jeder 5. Tag: Training 17 Uhr 60 min, 16–20 Uhr 0,4 E/h (−50 %).
function data(){
 const treatments=[],daily=[],activities=[];
 for(let d=0;d<40;d++){const k=addDays(first,d),t0=dayStart(k,tz),sick=d>=20&&d<24,sport=d%5===0&&!sick;
  daily.push({date:k,rhr:sick?58:52});
  if(sport)activities.push({start:t0+17*H,end:t0+18*H});
  for(let m=0;m<24*60;m+=5){const h=m/60;const rate=sick?(h>=2&&h<9?1.2:1):sport&&h>=16&&h<20?.4:.8;treatments.push({type:'basal',time:t0+m*M,rate,profile:.8,duration:5});}}
 return {treatments,daily,activities};
}
test('Tagesarten: erhöhter Ruhepuls braucht nachts mehr, Sporttage abends weniger',()=>{
 const r=basalNeed(data(),{tz,now:dayStart(addDays(first,40),tz)+10*H});
 const by=Object.fromEntries(r.types.map(t=>[t.key,t]));
 assert.equal(by.normal.median,0);
 assert.equal(by.rhr.n,4);// unter 5 Tagen: keine Werte
 assert.equal(by.rhr.median,undefined);
 assert.equal(by.sport.n,7);assert.equal(by.sport.diff,-8);assert.deepEqual(by.sport.window,{from:16,to:20});
 assert.equal(r.today,null);
});
test('Wechsel: vier Tage höher werden ein Abschnitt mit Ruhepuls-Tagen',()=>{
 const r=basalNeed(data(),{tz,now:dayStart(addDays(first,40),tz)});
 const up=r.switches.find(s=>s.direction==='up');
 assert.deepEqual([up.start,up.end,up.days,up.types.rhr],[addDays(first,20),addDays(first,23),4,4]);
 assert.equal(up.median,32);// 7 h +50 %, 17 h +25 %
});
test('Heute zählt nicht in die Statistik, aber mit Art und bisherigem Stand',()=>{
 const d=data(),today=addDays(first,39),r=basalNeed(d,{tz,now:dayStart(today,tz)+12*H});
 assert.equal(r.days.at(-1).date,addDays(first,38));assert.equal(r.today.type,'normal');assert.equal(r.today.hours,24);
 assert.equal(basalNeed({treatments:d.treatments.slice(0,288*10)},{tz}),null);
 assert.deepEqual(switches([]),[]);
});
test('Niedrige HRV der Nacht wird eigene Tagesart, Ruhepuls geht vor',()=>{
 const d=data(),sleeps=d.daily.map((x,i)=>({night:x.date,hrv:i===30||i===21?40:55}));
 const r=basalNeed({...d,sleeps},{tz,now:dayStart(addDays(first,40),tz)});
 assert.equal(r.days.find(x=>x.date===addDays(first,30)).type,'hrv');
 assert.equal(r.days.find(x=>x.date===addDays(first,21)).type,'rhr');
});
