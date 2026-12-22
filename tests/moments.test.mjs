// Momente im Verlauf: auffällige Anstiege und Tiefs mit möglichem Grund, nur im Rückblick.
import test from 'node:test';import assert from 'node:assert/strict';
import {moments,rises,firstTopic} from '../shared/analysis/moments.mjs';
import {demoData} from '../shared/analysis/demo.mjs';
const M=60e3,H=3600e3,D=24*H,tz='UTC',day=Date.UTC(2026,11,1),at=(h,d=0)=>day+d*D+h*H;
// Kurve aus Stützpunkten [Stunde, Wert], alle 5 min.
const line=p=>{const out=[];for(let t=p[0][0]*60;t<=p.at(-1)[0]*60;t+=5){const i=Math.max(1,p.findIndex(([h])=>h*60>=t)),[a,v]=p[i-1],[b,w]=p[i];out.push({time:day+t*M,value:Math.round(v+(w-v)*(t/60-a)/(b-a))});}return out;};
const run=(p,x={},o={})=>moments({glucose:line(p),...x},{tz,now:at(p.at(-1)[0]),...o});
const bolus=(h,x={})=>({type:'bolus',event:'Bolus',insulin:4,time:at(h),...x});
const sleep=[{night:'2026-12-01',start:at(0),end:at(7)}];
const morning=[[0,120],[7,120],[8.5,190],[10,125],[12,125]];

test('Aufstehen, Dawn und Mahlzeit werden auseinandergehalten',()=>{
 const [m,...rest]=run(morning,{sleeps:sleep});
 assert.equal(rest.length,0);assert.equal(m.cause,'auf');assert.equal(m.kind,'rise');assert.equal(m.value,190);
 assert.equal(run([[0,120],[4,120],[6,190],[8,125],[12,125]],{sleeps:sleep})[0].cause,'dawn');
 // Eine Mahlzeit mit rechtzeitigem Bolus erklärt den Anstieg: kein Zeichen.
 assert.deepEqual(run(morning,{sleeps:sleep,treatments:[bolus(7,{carbs:50})]}),[]);
});
test('Später Bolus und spätes Fett',()=>{
 const logged=[{id:'a',time:at(12.9),name:'Nudeln',kh:60,f:10}],p=[[10,120],[13,120],[14.2,210],[16,125],[18,125]];
 const late=run(p,{treatments:[bolus(13.4)]},{logged})[0];
 assert.equal(late.cause,'abstand');assert.ok(late.why.late>=20);
 const fat=run([[18,130],[23,130],[24.8,200],[27,125],[28,125]],{treatments:[bolus(20)]},{logged:[{id:'p',time:at(20),name:'Pizza',kh:80,f:38}]})[0];
 assert.equal(fat.cause,'pizza');assert.equal(fat.why.name,'Pizza');assert.equal(fat.why.fat,38);
});
test('Anstieg nach Tief, Druck auf den Sensor, Tief nach langem Sport',()=>{
 const l=run([[10,110],[11,60],[11.5,60],[12.5,190],[14,130],[16,130]]);
 assert.deepEqual(l.map(m=>[m.kind,m.cause]),[['low',null],['rise','warten']]);
 assert.equal(run([[0,120],[3,120],[3.25,58],[3.5,118],[6,118],[8,118]],{sleeps:sleep})[0].cause,'druck');
 const run1={start:at(17),end:at(18.2),type:'running'},night=[[16,140],[22,120],[25,62],[26,62],[28,110],[30,110]];
 assert.equal(run(night,{activities:[run1]})[0].cause,'lauf');
 assert.equal(run(night,{activities:[{...run1,type:'strength_training'}]})[0].cause,null);
});
test('Nachgelegte Korrektur zählt, Mahlzeitenbolus und Automatik nicht',()=>{
 const p=[[10,220],[12,200],[14,62],[14.6,62],[15.5,110],[17,110]];
 const two=x=>run(p,{treatments:[bolus(11),bolus(12,x)]})[0];
 assert.equal(two({}).cause,'stapel');assert.equal(two({}).why.gap,60);
 assert.equal(two({carbs:40}).cause,null);assert.equal(two({event:'Automatische Korrektur'}).cause,null);
});
test('Ohne Hinweis in den Daten bleibt der Grund offen; laufende Momente und Lücken melden nichts',()=>{
 const p=[[14,120],[16,120],[17,190],[19,125],[20,125]];
 assert.equal(run(p)[0].cause,null);
 assert.equal(run(p,{deviceEvents:[{type:'site',time:at(10,-4)}]})[0].cause,'kath');
 assert.deepEqual(run(p,{},{now:at(17.2)}),[]);
 assert.deepEqual(rises([{time:at(1),value:100},{time:at(4),value:220}]),[]);
 assert.deepEqual(moments({},{now:at(1),tz}),[]);
});
test('Womit anfangen: häufigster Grund an mindestens drei Tagen',()=>{
 const m=(cause,d)=>({cause,at:at(8,d)});
 assert.equal(firstTopic([m('auf',0),m('auf',0),m('auf',1),m(null,2)],tz),null);
 assert.deepEqual(firstTopic([m('auf',0),m('auf',1),m('auf',2),m('dawn',1)],tz),{id:'auf',days:3});
});
test('Simulierte Tage: Zeichen bleiben selten, keine Mengen im Ergebnis',()=>{
 const now=at(12),l=moments(demoData({now,tz}).data,{from:now-30*D,now,tz});
 assert.ok(l.length>10&&l.length/30<4,`${l.length} in 30 Tagen`);
 assert.ok(l.every(m=>m.end+30*M<=now)&&!/insulin|units|dose/i.test(JSON.stringify(l)));
});
