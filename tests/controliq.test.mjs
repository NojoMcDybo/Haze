import test from 'node:test';
import assert from 'node:assert/strict';
import {decide,actual,predict30,ciqCheck,ciqNow,modeAt} from '../shared/analysis/controliq.mjs';
const M=60000,H=60*M,t0=Date.UTC(2026,11,1);

test('Regeln: Grenzen je Modus wie in Tandems Kurzanleitung',()=>{
 assert.deepEqual([60,100,130,170].map(v=>decide(v)),['stop','decrease','profile','increase']);
 assert.deepEqual([75,130,150,165].map(v=>decide(v,'exercise')),['stop','decrease','profile','increase']);
 assert.equal(decide(125,'sleep'),'increase');assert.equal(decide(118,'sleep'),'profile');
 assert.deepEqual([[0,.8],[.4,.8],[.8,.8],[1.6,.8],[1,null]].map(([r,p])=>actual(r,p)),['stop','decrease','profile','increase',null]);
});

test('Vorhersage aus 15 min Trend, Modus aus den Pumpenabschnitten',()=>{
 const e=[{time:t0,value:150},{time:t0+15*M,value:165}];
 assert.deepEqual(predict30(e,t0+15*M),{now:165,predicted:195});
 assert.equal(predict30(e,t0+60*M),null);
 const tr=[{type:'exercise_mode',time:t0,duration:60}];
 assert.equal(modeAt(tr,t0+30*M),'exercise');assert.equal(modeAt(tr,t0+61*M),'normal');
});

test('Rückwärtsprüfung zählt Treffer und zeigt erst ab 100 Fällen und 60 %',()=>{
 // Zucker steigt 1 mg/dL je Minute ab 150 → Vorhersage über 160 → „erhöht“; die Pumpe erhöht 120-mal, senkt 30-mal.
 const entries=[],treatments=[];
 for(let i=0;i<150;i++){const t=t0+i*H;entries.push({time:t-15*M,value:150},{time:t,value:165});
  treatments.push({type:'basal',time:t,rate:i<120?1.6:.4,profile:.8,notes:'Control-IQ',duration:5});}
 treatments.push({type:'basal',time:t0,rate:2,profile:.8,notes:'Temporär'});
 treatments.push({type:'bolus',event:'Automatische Korrektur',time:t0,insulin:.6});
 const c=ciqCheck(entries,treatments);
 assert.equal(c.n,150);assert.equal(c.agreement,.8);assert.equal(c.confusion.increase.increase,120);assert.equal(c.confusion.decrease.increase,30);
 assert.deepEqual(c.auto,{n:1,predictedAbove:1});assert.ok(c.shown);
 assert.equal(ciqCheck(entries.slice(0,20),treatments.slice(0,10)).shown,false);
});

test('Jetzt: Korrektur nur über 180, höchstens stündlich, nie im Schlaf',()=>{
 const e=[{time:t0,value:170},{time:t0+15*M,value:185}],now=t0+15*M;
 const a=ciqNow(e,{now});assert.equal(a.predicted,215);assert.equal(a.action,'increase');assert.ok(a.autoDue);
 assert.equal(ciqNow(e,{now,lastAuto:now-30*M}).autoDue,false);
 const s=ciqNow(e,{now,mode:'sleep'});assert.equal(s.autoDue,false);assert.match(s.autoText,/Schlaf/);
});
