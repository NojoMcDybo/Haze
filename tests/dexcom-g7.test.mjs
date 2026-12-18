import test from 'node:test';
import assert from 'node:assert/strict';
import {g7Direction,g7Entries,checkG7,G7} from '../shared/sync/dexcom-g7.mjs';
import {merge} from '../shared/analysis/glucose.mjs';

const M=60e3,now=Date.UTC(2026,11,16,20);
test('G7: Trend in Richtung, ungültige Werte raus',()=>{
 assert.deepEqual([-3.2,-2,-1.5,0.5,1,2.5,3].map(g7Direction),['DoubleDown','SingleDown','FortyFiveDown','Flat','FortyFiveUp','SingleUp','DoubleUp']);
 assert.equal(g7Direction(null),null);
 const e=g7Entries([[now-5*M,120,0.1],[now+M,120,0],[now,30,0],[now-M,'x',0],[now-10*M,118,null]],now);
 assert.deepEqual(e.map(x=>[x.time,x.value,x.trend,x.source]),[[now-10*M,118,null,'g7'],[now-5*M,120,'Flat','g7']]);
});
test('G7: Abgleich mit Share, Abweichung verwirft die letzten 2 h',()=>{
 const share=[{time:now-30*M,value:150},{time:now-25*M+20e3,value:140}];
 const g7=g7Entries([[now-30*M,152,0],[now-25*M,141,0],[now-5*M,120,0]],now);
 const ok=checkG7(share,g7,now);assert.equal(ok.matched,2);assert.equal(ok.mismatch,null);assert.equal(ok.entries.length,3);
 const bad=checkG7([{time:now-5*M+30e3,value:90}],g7,now);
 assert.deepEqual(bad.mismatch,{time:now-5*M,g7:120,share:90});assert.equal(bad.entries.length,0);
 // Grenze: 10 mg/dl oder 10 %, je nachdem was größer ist
 assert.equal(checkG7([{time:now,value:200}],g7Entries([[now,219,0]],now),now).mismatch,null);
 assert.ok(checkG7([{time:now,value:200}],g7Entries([[now,221,0]],now),now).mismatch);
 // Alte Abweichung (über 2 h) sperrt nicht mehr
 assert.equal(checkG7([{time:now-3*3600e3,value:90}],g7Entries([[now-3*3600e3,140,0],[now,120,0]],now),now).mismatch,null);
});
test('G7: Share hat Vorrang beim Zusammenführen, Sensor füllt die Lücke danach',()=>{
 const m=merge([{time:now-5*M,value:150,source:'share'},{time:now-5*M+10e3,value:151,source:'g7'},{time:now,value:148,source:'g7'}]);
 assert.deepEqual(m.map(x=>x.source),['share','g7']);
 assert.ok(G7.window<=150000);
});
