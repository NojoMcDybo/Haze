// Momente als Sätze und Themen zum Weiterlernen: vollständig, ohne Insulinmengen, im Bündel für die App abrufbar.
import test from 'node:test';import assert from 'node:assert/strict';import vm from 'node:vm';
import {explain,learnNow,topics,curve} from '../shared/learn/explain.mjs';
import {T,A,Q} from '../shared/learn/topics.mjs';
import {demoData} from '../shared/analysis/demo.mjs';
import {bundle} from '../ios/engine.mjs';
const DAY=864e5,now=Date.UTC(2026,11,20,11),tz='Europe/Berlin';
// Eine Insulinmenge wäre „3 E“, „1,5 Einheiten“ oder „mehr/weniger Insulin (spritzen)“ als Rat.
const DOSE=/\d\s?(E|IE|Einheiten)\b|(spritz|gib|nimm)\w*\s+(mehr|weniger)/i;

test('Themen: jedes mit Kurve, Grund, Anpassen und Beleg; keine Insulinmengen',()=>{
 const list=topics();assert.equal(list.length,Object.keys(T).length);assert.deepEqual(Object.keys(A).sort(),Object.keys(T).sort());
 for(const t of list){
  assert.ok(t.title&&t.sub&&t.why&&t.person&&t.tips.length&&t.sources.length&&t.level,t.id);
  assert.ok(t.sources.every(s=>s.url.startsWith('https://')),t.id);
  for(const o of t.options){assert.equal(o.points.length,59);assert.ok(o.points.every(([,v])=>v>=40&&v<=300),`${t.id} ${o.name}`);assert.ok(o.marks.every(m=>m.t>=t.from&&m.t<=t.to));}
  assert.doesNotMatch(JSON.stringify(t.tips),DOSE,t.id);
 }
 assert.ok(list.find(t=>t.id==='tief').emergency);
 for(const t of Object.values(T))for(const k of [...t.src,...(t.exp||[])])assert.ok(Q[k],k);
});
test('Kurve bleibt zwischen den Stützpunkten ohne Überschwinger',()=>{
 const f=curve([[0,100],[10,200],[20,200],[30,120]]);
 for(let t=0;t<=30;t+=.5)assert.ok(f(t)>=99.999&&f(t)<=200.001);assert.equal(f(10),200);
});
test('Jeder Grund wird ein Satz; ohne Grund bleibt er leer, Auswahl enthält nie den genannten Grund',()=>{
 const m={start:now-5*36e5,end:now-4*36e5,at:now-4*36e5,value:190,from:120,also:[{id:'kath',why:{days:4}}]},w={late:20,name:'Pizza',fat:38,after:290,low:58,gap:50,at:now-6*36e5,minutes:60,days:4};
 for(const cause of ['abstand','pizza','druck','auf','dawn','warten','stapel','lauf','kraft','kath'])for(const kind of ['rise','low']){
  const e=explain({...m,kind,cause,why:w},tz);
  assert.ok(e.why.endsWith('.')&&!/undefined|NaN|null/.test(JSON.stringify(e)),cause);assert.ok(!e.others.some(o=>o.id===cause)&&e.others.every(o=>T[o.id]&&o.label));
 }
 const none=explain({...m,kind:'rise',cause:null,why:null,also:[]},tz);
 assert.equal(none.cause,null);assert.equal(none.why,null);assert.equal(none.title,'Anstieg um 70');assert.equal(none.span,'07:00 bis 08:00');
});
test('Letzte 48 h mit Häufigkeit; im Bündel gleich',async()=>{
 const d=demoData({now,tz}).data,l=learnNow(d,{now,tz});
 assert.ok(l.length&&l.every(m=>m.end>=now-2*DAY&&m.end<now&&m.at>=m.start&&m.at<=m.end));
 assert.ok(l.some(m=>/Das war an \d+ von 14 Tagen so\.$/.test(m.why||'')));assert.ok(l.every(m=>m.cause||m.why===null));
 const ctx=vm.createContext({});vm.runInContext(await bundle(),ctx);const E=vm.runInContext('HazeEngine',ctx);
 assert.equal(E.learn('{}'),'[]');assert.equal(JSON.parse(E.topics()).length,18);
 E.demo(JSON.stringify({now,zone:tz}));const t0=performance.now(),r=JSON.parse(E.learn(JSON.stringify({now})));
 assert.ok(performance.now()-t0<1500);assert.ok(r.length);
});
