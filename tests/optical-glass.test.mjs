import {test} from 'node:test';import assert from 'node:assert/strict';import {createRequire} from 'node:module';
const require=createRequire(import.meta.url),Glass=require('../desktop/optical-glass.cjs');
test('Native glass lifecycle: geometry only, retries, off, hide, contrast, dispose',()=>{
 let visible=true,contrast=false,now=0,creates=0,destroys=0,sets=0,fail=false,last;
 const config={surface:'glass',nativeGlass:true,glassOpacity:.05,glassBlur:3};
 const native={create:()=>{creates++;return 0},configure:(...args)=>{sets++;last=args;return 0},tick:()=>({error:fail?-1:0,frames:3}),destroy:()=>destroys++};
 const g=new Glass({isDestroyed:()=>false,isVisible:()=>visible,on:()=>{},getNativeWindowHandle:()=>Buffer.alloc(8)},{screen:{dipToScreenRect:(_,b)=>({...b,width:b.width*2,height:b.height*2})},config:()=>config,highContrast:()=>contrast,load:()=>native,clock:()=>now});
 try{
 g.frame({x:10,y:10,width:100,height:100},{width:100,height:100,path:'test',polygon:[[0,0],[100,0],[100,100],[0,100]]});g.tick();
 assert.equal(g.status.active,true);assert.deepEqual(last.slice(4,5),[[0,0,200,0,200,200,0,200]]);g.tick();assert.equal(sets,1);
 config.glassBlur=4;g.tick();assert.equal(sets,2);
 fail=true;g.tick();assert.equal(g.status.active,false);assert.equal(destroys,1);g.tick();assert.equal(creates,1);
 now=5001;fail=false;g.tick();assert.equal(creates,2);
 visible=false;g.tick();assert.equal(destroys,2);visible=true;g.tick();
 contrast=true;g.tick();assert.equal(destroys,3);contrast=false;config.glassOpacity=1;g.tick();assert.equal(creates,3);
 config.glassOpacity=.05;g.tick();g.suspend(true);assert.equal(g.status.active,false);g.suspend(false);g.tick();
 config.nativeGlass=false;g.tick();assert.equal(g.status.active,false);
 }finally{g.dispose();}assert.equal(g.closed,true);
});
test('Vollbild-Anwendung: Glas pausiert und läuft danach weiter; Widget wird nicht nach vorn geholt',()=>{
 let now=0,creates=0,destroys=0;const config={surface:'glass',nativeGlass:true,glassOpacity:.05,glassBlur:3};
 const native={create:()=>{creates++;return 0},configure:()=>0,tick:()=>({error:0,frames:1}),destroy:()=>destroys++};
 const g=new Glass({isDestroyed:()=>false,isVisible:()=>true,on:()=>{},getNativeWindowHandle:()=>Buffer.alloc(8)},{screen:{dipToScreenRect:(_,b)=>b},config:()=>config,highContrast:()=>false,load:()=>native,clock:()=>now});
 try{g.frame({x:0,y:0,width:50,height:50},{width:50,height:50,path:'p',polygon:[[0,0],[50,0],[50,50]]});assert.equal(g.status.active,true);
  g.busy=true;g.tick();assert.equal(g.status.active,false);assert.match(g.status.message,/Vollbild/);assert.equal(destroys,1);
  g.busy=false;g.tick();assert.equal(g.status.active,true);assert.equal(creates,2);}finally{g.dispose();}
 const keep=require('../desktop/keep-visible.cjs');let raised=0;const w={isDestroyed:()=>false,isVisible:()=>true,isMinimized:()=>false,isFocusable:()=>false,isAlwaysOnTop:()=>true,setAlwaysOnTop(){},moveTop:()=>raised++};
 keep([w],false);assert.equal(raised,0);keep([w]);assert.equal(raised,1);
});
