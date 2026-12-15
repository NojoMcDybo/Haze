import test from 'node:test';
import assert from 'node:assert/strict';
import {buildEffort,effortOutlook} from '../shared/analysis/effort.mjs';
const M=60000,H=60*M,D=24*H;
// Jeden Tag 17:00–17:45 Puls 120; ab 17:15 fällt der Zucker 1 mg/dL je Minute bis 18:15, sonst 150 (nachts 90 bis 21 Uhr).
function day(base){
 const hr=[],glucose=[];
 for(let t=0;t<D;t+=2*M){const x=base+t;hr.push({time:x,bpm:t>=17*H&&t<=17*H+45*M?120:70});}
 for(let t=0;t<D;t+=5*M){const x=base+t;let v=150;if(t>=17*H+15*M&&t<=18*H+15*M)v=150-(t-17*H-15*M)/M;else if(t>18*H+15*M&&t<21*H)v=90;glucose.push({time:x,value:v});}
 return {hr,glucose};
}
function data(days){const hr=[],glucose=[];for(let i=0;i<days;i++){const d=day(Date.UTC(2026,9,1)+i*D);hr.push(...d.hr);glucose.push(...d.glucose);}return {hr,glucose};}

test('Ausblick: bei Puls 120 fällt der Zucker, in Ruhe bleibt er gleich; Rückwärtsprüfung schlägt die Fortschreibung',()=>{
 const {hr,glucose}=data(24),m=buildEffort(glucose,hr);
 const o=effortOutlook(m,{hr:120,glucose:140});
 assert.equal(o.zone,'zügig');assert.deepEqual(o.band,{from:120,to:180});
 assert.deepEqual(o.horizons.map(h=>[h.minutes,h.change,h.value,h.rest]),[[15,-15,125,0],[30,-30,110,0],[45,-45,95,0]]);
 assert.ok(o.horizons.every(h=>h.n===72));
 const c=o.horizons[1].check;assert.equal(c.model,0);assert.ok(c.better);assert.ok(c.same>c.trend);
});

test('Bolus davor nimmt den Tag heraus; zu wenige Fälle geben keinen Wert',()=>{
 const {hr,glucose}=data(24),base=Date.UTC(2026,9,1);
 const m=buildEffort(glucose,hr,{treatments:[{time:base+17*H,type:'bolus',insulin:2}]});
 assert.equal(effortOutlook(m,{hr:120,glucose:140}).horizons[0].n,69);
 const two=data(2),few=buildEffort(two.glucose,two.hr);
 assert.equal(effortOutlook(few,{hr:120,glucose:140}).horizons[0].change,null);
 assert.equal(effortOutlook(few,{hr:250,glucose:140})?.zone,'hart');
});
