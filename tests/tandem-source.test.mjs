import test from 'node:test';
import assert from 'node:assert/strict';
import {pumpData,localToUtc,CODES} from '../shared/sync/tandem-source.mjs';
const tz='Europe/Berlin';
let seq=0;
const ev=(code,at,props)=>({deviceAssignmentId:'p',eventCode:code,sequenceGroup:1,sequenceNumber:++seq,pumpDateTime:at,estimatedDateTime:at+'Z',eventProperties:props});

test('Ortszeit der Pumpe wird zu UTC, auch über die Sommerzeit', ()=>{
 assert.equal(localToUtc('2026-12-16T10:00:00',tz),Date.UTC(2026,11,16,9));
 assert.equal(localToUtc('2026-07-01T10:00:00',tz),Date.UTC(2026,6,1,8));
 assert.equal(localToUtc('kaputt',tz),null);
});

test('Pumpenereignisse werden zu Basal, Bolus, Modus und Geräteereignissen', ()=>{
 const events=[
  ev(CODES.basal,'2026-12-16T08:00:00',{commandedRateSource:1,commandedRate:800,profileBasalRate:800,algorithmRate:0,tempRate:0}),
  ev(CODES.basal,'2026-12-16T09:00:00',{commandedRateSource:3,commandedRate:1250,profileBasalRate:800,algorithmRate:1250}),
  ev(CODES.bolusRequest,'2026-12-16T09:10:00',{bolusId:7,carbAmount:45,BG:140,carbRatio:10000}),
  ev(CODES.bolusRequest2,'2026-12-16T09:10:00',{bolusId:7,ISF:40,targetBG:110}),
  ev(CODES.bolus,'2026-12-16T09:12:00',{completionStatus:3,bolusId:7,insulinDelivered:4.5,insulinRequested:4.5,iob:5.1}),
  ev(CODES.bolusDelivery,'2026-12-16T10:00:00',{bolusId:8,bolusSource:7,deliveredTotal:600}),
  ev(CODES.bolus,'2026-12-16T10:00:00',{completionStatus:3,bolusId:8,insulinDelivered:0.6,iob:4.2}),
  ev(CODES.bolus,'2026-12-16T10:05:00',{completionStatus:0,bolusId:9,insulinDelivered:0,iob:4.1}),
  ev(CODES.userMode,'2026-12-16T10:30:00',{currentUserMode:2,previousUserMode:0,requestedAction:3}),
  ev(CODES.userMode,'2026-12-16T11:30:00',{currentUserMode:0,previousUserMode:2,requestedAction:4}),
  ev(CODES.cartridge,'2026-12-16T11:40:00',{}),
  ev(CODES.cannula,'2026-12-16T11:45:00',{primeSize:0.3}),
  ev(CODES.pcm,'2026-12-16T11:50:00',{currentPcm:3,previousPcm:1}),
  ev(CODES.basal,'2026-12-16T12:00:00',{commandedRateSource:3,commandedRate:0,profileBasalRate:800}),
 ];
 const d=pumpData([...events,events[3]],{tz});// Doppeltes Ereignis aus überlappenden Fenstern zählt einmal.
 const basal=d.treatments.filter(t=>t.type==='basal');
 assert.deepEqual(basal.map(t=>[t.rate,t.duration,t.notes]),[[0.8,60,'Profil'],[1.25,180,'Control-IQ'],[0,0,'Control-IQ']]);
 const bolus=d.treatments.filter(t=>t.type==='bolus');
 assert.deepEqual(bolus.map(t=>[t.insulin,t.carbs,t.event]),[[4.5,45,'Bolus'],[0.6,null,'Automatische Korrektur']]);
 assert.equal(bolus[0].time,Date.UTC(2026,11,16,8,12));
 assert.deepEqual([bolus[0].ratio,bolus[0].isf,bolus[1].ratio],[10,40,null]);// Faktor ×1000 aus der Bolusanfrage, ISF aus Teil 2
 assert.deepEqual(d.treatments.filter(t=>t.type==='exercise_mode').map(t=>t.duration),[60]);
 assert.deepEqual(d.deviceEvents.map(e=>e.type),['cartridge','site']);
 assert.ok(d.treatments.every(t=>t.source==='pump'));
 assert.equal(new Set(d.treatments.map(t=>t.id)).size,d.treatments.length);
 assert.deepEqual(d.status,{time:Date.UTC(2026,11,16,11),iob:{value:4.1,time:Date.UTC(2026,11,16,9,5)},
  basal:{rate:0,profile:0.8,source:'Control-IQ',time:Date.UTC(2026,11,16,11)},mode:{text:'Normal',since:Date.UTC(2026,11,16,10,30)},closedLoop:true});
});

test('ohne Ereignisse: leer und ohne Status', ()=>{
 assert.deepEqual(pumpData([],{tz}),{treatments:[],deviceEvents:[],status:null});
 assert.deepEqual(pumpData(null,{tz}).treatments,[]);
});
