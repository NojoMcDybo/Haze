// Mahlzeit im Verlauf: Bolus-Zuordnung, Pumpen-KH, Kennzahlen, ähnliche Mahlzeiten, Aufnahme-Schema; Nährwerte aus dem BLS.
import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';
import {mealList,mealView,tiles,absorption,similarTo,fpe} from '../shared/analysis/meal.mjs';
import {resolve} from '../shared/food/nutrients.mjs';
const M=60e3,H=3600e3,t0=Date.UTC(2026,11,18,18);
const bolus=(dt,insulin,carbs=null,event='Bolus')=>({id:'b'+dt,time:t0+dt*M,type:'bolus',event,insulin,carbs});
// Kurve: 116 vor dem Essen, Spitze 190 nach 70 min, Tal, später Anstieg nach ~195 min.
const curve=(base=0)=>Array.from({length:60},(_,i)=>{const t=(i-6)*5;return {time:t0+base+t*M,value:Math.round(116+74*Math.exp(-(((t-70)/34)**2))*(t>0?1:0)+34*Math.exp(-(((t-195)/42)**2)))};});

test('Bolus: nächster manueller im Fenster ± 45 min, Automatik nie, jeder nur einmal',()=>{
 const tr=[bolus(-5,7.5),bolus(2,1.2,null,'Automatische Korrektur'),bolus(60,2)];
 const l=mealList(tr,[{id:'a',time:t0,name:'Nudeln',kh:76}]);
 assert.deepEqual(l[0].bolus,{time:t0-5*M,insulin:7.5,carbs:null,ratio:null,isf:null});
 // zwei Mahlzeiten, ein Bolus: nur die erste bekommt ihn
 const two=mealList([bolus(10,4)],[{id:'a',time:t0,kh:30},{id:'b',time:t0+20*M,kh:20}]);
 assert.ok(two[0].bolus);assert.equal(two[1].bolus,null);
});
test('Pumpen-KH: ohne Haze-Eintrag eigene Mahlzeit, mit Eintrag nur Bolus dazu',()=>{
 const own=mealList([bolus(0,5,54)],[]);
 assert.equal(own.length,1);assert.equal(own[0].source,'pump');assert.equal(own[0].kh,54);assert.equal(own[0].bolus.insulin,5);
 const merged=mealList([bolus(-10,5,54)],[{id:'h',time:t0,name:'Pizza',kh:80}]);
 assert.equal(merged.length,1);assert.equal(merged[0].kh,80);assert.equal(merged[0].bolus.carbs,54);
 // KH-Bolus zieht vor reinem Korrektur-Bolus
 assert.equal(mealList([bolus(-2,1),bolus(20,6,60)],[{id:'h',time:t0,kh:60}])[0].bolus.insulin,6);
});
test('Kennzahlen: Anstieg, Spitze, später Anstieg erst ab 3 h, Zeit im Ziel',()=>{
 const g=curve(),two=tiles(g,t0,2),four=tiles(g,t0,4);
 assert.equal(two.start,116);assert.equal(two.peak.value,190);assert.equal(two.peak.after,70);assert.equal(two.rise,74);
 assert.equal(two.late,null);
 assert.ok(four.late&&four.late.after>=180&&four.late.after<=210&&four.late.value>=140,JSON.stringify(four.late));
 assert.ok(four.inRange>0&&four.inRange<100);
 assert.deepEqual(tiles([],t0,3),{start:null,rise:null,peak:null,late:null,inRange:null});
});
test('Ansicht: 30 min davor bis Fenster, Bolus im Fenster, Schema und Mittel ähnlicher Mahlzeiten',()=>{
 const D=24*H,g=[...curve(-2*D),...curve(-D),...curve()].sort((a,b)=>a.time-b.time);
 const items=[{name:'Nudeln',suche:'Teigwaren gekocht'}];
 const meals=mealList([bolus(-5,7.5)],[{id:'x',time:t0-2*D,name:'Nudeln',kh:70,items},{id:'y',time:t0-D,name:'Pasta',kh:72,items},{id:'z',time:t0,name:'Nudeln mit Sahne',kh:76,f:39,ew:21,items}]);
 const v=mealView(g,[bolus(-5,7.5)],meals,'z',3);
 assert.equal(v.points[0][0],t0-30*M);assert.ok(v.points.at(-1)[0]<=t0+3*H);
 assert.deepEqual(v.boluses,[{time:t0-5*M,insulin:7.5,auto:false}]);
 assert.equal(v.similar.n,2);assert.equal(v.similar.points.find(p=>p[0]===t0+70*M)[1],190);
 assert.equal(v.similar.tiles.peak.value,190);// Kennzahlen des Mittels für die Ansicht vor dem Bolus
 // Schema: vor dem Essen 0, KH-Spitze mit Fett später als ohne
 assert.deepEqual(v.curves[0].slice(1),[0,0,0]);
 const peakAt=f=>{let best=0,bt=0;for(let t=0;t<300;t++){const a=absorption({kh:60,f},t).kh;if(a>best){best=a;bt=t;}}return bt;};
 assert.ok(peakAt(40)>peakAt(0));
 assert.equal(mealView(g,[],meals,'nichts'),null);
});
test('Aufnahme-Schema: Fläche ergibt die Gramm (KH, Eiweiß, Fett)',()=>{
 const sum=k=>{let s=0;for(let t=0;t<900;t++)s+=absorption({kh:60,ew:20,f:30},t)[k]/60;return s;};
 assert.ok(Math.abs(sum('kh')-60)<.5);assert.ok(Math.abs(sum('ew')-20)<.5);assert.ok(Math.abs(sum('f')-30)<.5);
});
test('Ähnlich: gemeinsames Wort der Bestandteile, ohne Bestandteile KH ± 25 %',()=>{
 assert.ok(similarTo({id:1,items:[{suche:'Teigwaren gekocht'}]},{id:2,items:[{suche:'teigwaren'}]}));
 assert.ok(!similarTo({id:1,items:[{suche:'Banane'}]},{id:2,items:[{suche:'Apfel'}]}));
 assert.ok(similarTo({id:1,kh:60},{id:2,kh:70}));assert.ok(!similarTo({id:1,kh:60},{id:2,kh:80}));
 assert.ok(!similarTo({id:1,kh:60},{id:1,kh:60}));
});
test('FPE nur als Nährwert: (Fett·9 + Eiweiß·4) / 100',()=>{assert.equal(fpe(39,21),4.4);assert.equal(fpe(0,0),0);});

const db=JSON.parse(readFileSync(new URL('../shared/food/bls.json',import.meta.url),'utf8'));
test('Nährwerte: Suche im BLS, Barcode-Lebensmittel direkt, Summe mit Spanne und FPE',()=>{
 const sahne={code:'off:1',name:'Schlagsahne 30 %',kcal:292,ew:2.4,f:30,kh:3.2};
 const r=resolve(db,[{name:'Haferflocken',suche:'Haferflocken',menge:60,einheit:'g',src:'gesagt'},{name:'Sahne',menge:100,einheit:'ml',src:'barcode',food:sahne},{name:'kaputt',menge:-3},{name:'xyzqw',suche:'xyzqw',menge:10}]);
 assert.equal(r.rows.length,3);
 assert.equal(r.rows[0].food.name,'Hafer Flocken');assert.equal(r.rows[0].kh,32);
 assert.equal(r.rows[1].f,30);assert.equal(r.rows[1].lo,3);
 assert.equal(r.rows[2].food,null);assert.equal(r.rows[2].kh,0);
 assert.equal(r.total.kh,35.2);assert.ok(r.total.lo<r.total.kh&&r.total.hi>r.total.kh);
 assert.equal(r.total.fpe,fpe(r.total.f,r.total.ew));
});
