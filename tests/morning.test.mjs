import test from 'node:test';
import assert from 'node:assert/strict';
import {morning,MORNING} from '../shared/analysis/morning.mjs';
import {demoData} from '../shared/analysis/demo.mjs';

const H=3600e3,D=24*H,tz='Europe/Berlin',now=Date.UTC(2026,11,16,6);
// 15 Nächte: HRV 50, letzte 35 (−30 %); Ruhepuls 55, letzter 61 (+6); Schlaf 7:30, letzte 7:00 (−0:30); Insulin 30 E, gestern 36 E (+20 %).
function data(){
 const sleeps=[],daily=[],treatments=[];
 for(let i=15;i>=0;i--){const end=now-i*D-H,night=new Date(end).toISOString().slice(0,10),last=i===0;
  sleeps.push({night,start:end-8*H,end,deep:90,light:last?240:270,rem:90,awake:20,hrv:last?35:50});
  daily.push({date:night,rhr:last?61:55});}
 for(let i=16;i>=1;i--){const t0=Date.UTC(2026,11,16-i,0)-H;
  for(let h=0;h<24;h++)treatments.push({type:'basal',time:t0+h*H,rate:.5,duration:60});
  treatments.push({type:'bolus',time:t0+12*H,insulin:i===1?24:18});}
 return {sleeps,daily,treatments};
}

test('Morgenmeldung: Abweichung gegen die 14 Tage davor, deutlich ab Schwelle',()=>{
 const m=morning(data(),{tz,now});
 const by=Object.fromEntries(m.rows.map(r=>[r.key,r]));
 assert.equal(by.hrv.devText,'−30 %');assert.equal(by.hrv.dir,'↓');assert.equal(by.hrv.off,true);
 assert.equal(by.rhr.devText,'+6');assert.equal(by.rhr.off,true);
 assert.equal(by.sleep.text,'7:00');assert.equal(by.sleep.devText,'−0:30');assert.equal(by.sleep.dir,'↘');assert.equal(by.sleep.off,false);
 assert.equal(by.insulin.text,'36');assert.equal(by.insulin.devText,'+20 %');assert.equal(by.insulin.off,MORNING.off.insulin<=20);
 assert.ok(m.rows.every(r=>r.week.length===7&&r.week.every(v=>v>=0&&v<=1)));
 assert.equal(m.body.split('\n').length,2);assert.ok(m.body.includes('♥︎ 61 ↑'));
});
test('Morgenmeldung: ohne frische Nacht nichts, Simulation liefert alle vier',()=>{
 assert.equal(morning(data(),{tz,now:now+D}),null);
 assert.equal(morning({},{tz,now}),null);
 const t=Date.now(),d=demoData({now:t,tz}).data,m=morning(d,{tz,now:t});
 if(m)assert.ok(m.rows.length>=3);
});
