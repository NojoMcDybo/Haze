// Nojo-Folio-Symbole aus den Vorlagen (docs/design/widget-vorschau.html und mahlzeit-vorschau.html, ICONS) als Swift-Pfade für App und Widget.
// Bögen, Kreise und runde Rechtecke werden zu kubischen Kurven, damit Swift nur noch nachzeichnet.
// Aufruf: node ios/icons.mjs  →  ios/Haze/FolioIcons.swift
import fs from 'node:fs';

export function parseIcons(html){
 const block=html.match(/const ICONS=\{([\s\S]*?)\n\};/)[1];
 const out={};
 for(const m of block.matchAll(/^\s*([a-z0-9]+):\['(glyph|line)','(.*)'\],?\s*$/gm))out[m[1]]={kind:m[2],svg:m[3]};
 return out;
}

// Pfaddaten → absolute Befehle M, L, C, Z.
export function pathOps(d){
 const t=[...d.matchAll(/[MmLlHhVvCcSsAaZz]|-?(?:\d*\.\d+|\d+\.?)(?:e[-+]?\d+)?/g)].map(x=>x[0]);
 const ops=[];let i=0,cmd='',x=0,y=0,sx=0,sy=0,lc=null;
 const num=()=>parseFloat(t[i++]);
 // Bogen-Schalter dürfen ohne Trenner stehen („01“): einzeln lesen
 const flag=()=>{const s=t[i];if(s.length>1&&/^[01]/.test(s)){t[i]=s.slice(1);return +s[0];}i++;return +s;};
 while(i<t.length){
  if(/[A-Za-z]/.test(t[i]))cmd=t[i++];
  const rel=cmd===cmd.toLowerCase(),C=cmd.toUpperCase();
  if(C==='Z'){ops.push(['Z']);x=sx;y=sy;lc=null;continue;}
  if(C==='M'){const nx=num()+(rel?x:0),ny=num()+(rel?y:0);ops.push(['M',nx,ny]);x=sx=nx;y=sy=ny;cmd=rel?'l':'L';lc=null;continue;}
  if(C==='L'){const nx=num()+(rel?x:0),ny=num()+(rel?y:0);ops.push(['L',nx,ny]);x=nx;y=ny;lc=null;continue;}
  if(C==='H'){const nx=num()+(rel?x:0);ops.push(['L',nx,y]);x=nx;lc=null;continue;}
  if(C==='V'){const ny=num()+(rel?y:0);ops.push(['L',x,ny]);y=ny;lc=null;continue;}
  if(C==='C'||C==='S'){
   let x1,y1;if(C==='S'){x1=lc?2*x-lc[0]:x;y1=lc?2*y-lc[1]:y;}else{x1=num()+(rel?x:0);y1=num()+(rel?y:0);}
   const x2=num()+(rel?x:0),y2=num()+(rel?y:0),nx=num()+(rel?x:0),ny=num()+(rel?y:0);
   ops.push(['C',x1,y1,x2,y2,nx,ny]);lc=[x2,y2];x=nx;y=ny;continue;}
  if(C==='A'){const rx=num(),ry=num(),rot=num(),la=flag(),sw=flag(),nx=num()+(rel?x:0),ny=num()+(rel?y:0);
   for(const c of arc(x,y,rx,ry,rot,la,sw,nx,ny))ops.push(['C',...c]);x=nx;y=ny;lc=null;continue;}
  throw new Error('Befehl '+cmd);
 }
 return ops;
}

// SVG-Bogen (Endpunkt-Form) → kubische Kurven, höchstens 90° je Stück (SVG 1.1, F.6.5).
export function arc(x1,y1,rx,ry,phi,fa,fs,x2,y2){
 if(rx===0||ry===0)return [[x1,y1,x2,y2,x2,y2]];
 const p=phi*Math.PI/180,cp=Math.cos(p),sp=Math.sin(p);
 const dx=(x1-x2)/2,dy=(y1-y2)/2,x1p=cp*dx+sp*dy,y1p=-sp*dx+cp*dy;
 rx=Math.abs(rx);ry=Math.abs(ry);const l=x1p*x1p/(rx*rx)+y1p*y1p/(ry*ry);if(l>1){rx*=Math.sqrt(l);ry*=Math.sqrt(l);}
 const num=rx*rx*ry*ry-rx*rx*y1p*y1p-ry*ry*x1p*x1p,den=rx*rx*y1p*y1p+ry*ry*x1p*x1p;
 const co=(fa===fs?-1:1)*Math.sqrt(Math.max(0,num/den)),cxp=co*rx*y1p/ry,cyp=-co*ry*x1p/rx;
 const cx=cp*cxp-sp*cyp+(x1+x2)/2,cy=sp*cxp+cp*cyp+(y1+y2)/2;
 const ang=(ux,uy,vx,vy)=>Math.atan2(ux*vy-uy*vx,ux*vx+uy*vy);
 let t1=ang(1,0,(x1p-cxp)/rx,(y1p-cyp)/ry),dt=ang((x1p-cxp)/rx,(y1p-cyp)/ry,(-x1p-cxp)/rx,(-y1p-cyp)/ry);
 if(!fs&&dt>0)dt-=2*Math.PI;if(fs&&dt<0)dt+=2*Math.PI;
 const n=Math.ceil(Math.abs(dt)/(Math.PI/2)-1e-9),seg=dt/n,k=4/3*Math.tan(seg/4),out=[];
 const pt=(a)=>[cx+rx*Math.cos(a)*cp-ry*Math.sin(a)*sp,cy+rx*Math.cos(a)*sp+ry*Math.sin(a)*cp];
 const dv=(a)=>[-rx*Math.sin(a)*cp-ry*Math.cos(a)*sp,-rx*Math.sin(a)*sp+ry*Math.cos(a)*cp];
 for(let j=0;j<n;j++){const a=t1+j*seg,b=a+seg,[ax,ay]=pt(a),[bx,by]=pt(b),[dax,day]=dv(a),[dbx,dby]=dv(b);
  out.push([ax+k*dax,ay+k*day,bx-k*dbx,by-k*dby,bx,by]);}
 out[out.length-1][4]=x2;out[out.length-1][5]=y2;
 return out;
}

const attrs=s=>Object.fromEntries([...s.matchAll(/([a-z-]+)="([^"]*)"/g)].map(m=>[m[1],m[2]]));
export function shapeOps(svg){
 const ops=[];
 for(const m of svg.matchAll(/<(path|circle|rect)\b([^>]*)\/>/g)){const a=attrs(m[2]);
  if(m[1]==='path')ops.push(...pathOps(a.d));
  else if(m[1]==='circle'){const cx=+a.cx,cy=+a.cy,r=+a.r;
   ops.push(...pathOps(`M${cx+r} ${cy}A${r} ${r} 0 0 1 ${cx-r} ${cy}A${r} ${r} 0 0 1 ${cx+r} ${cy}Z`));}
  else{const x=+a.x,y=+a.y,w=+a.width,h=+a.height,r=Math.min(+(a.rx||0),w/2,h/2);
   ops.push(...pathOps(`M${x+r} ${y}H${x+w-r}A${r} ${r} 0 0 1 ${x+w} ${y+r}V${y+h-r}A${r} ${r} 0 0 1 ${x+w-r} ${y+h}H${x+r}A${r} ${r} 0 0 1 ${x} ${y+h-r}V${y+r}A${r} ${r} 0 0 1 ${x+r} ${y}Z`));}
 }
 return ops;
}

// Flach als Zahlenfolge (0 M, 1 L, 2 C, 3 Z), damit der Swift-Compiler schnell bleibt.
export function flat(ops){const code={M:0,L:1,C:2,Z:3},r=v=>Math.round(v*1000)/1000;return ops.flatMap(([c,...v])=>[code[c],...v.map(r)]);}

if(import.meta.url===`file:///${process.argv[1].replace(/\\/g,'/')}`||process.argv[1]?.endsWith('icons.mjs')){
 // Grundsatz aus der Widget-Vorlage, dazu neue Symbole der Mahlzeit-Vorlage (gleiche Namen behalten die Widget-Fassung).
 const read=f=>parseIcons(fs.readFileSync(new URL('../docs/design/'+f,import.meta.url),'utf8')),icons={...read('mahlzeit-vorschau.html'),...read('widget-vorschau.html')};
 const lines=Object.entries(icons).map(([k,v])=>`        .${k}: (${v.kind==='glyph'}, [${flat(shapeOps(v.svg)).join(', ')}]),`);
 const swift=`import SwiftUI

// Erzeugt von ios/icons.mjs aus docs/design/widget-vorschau.html (ICONS), nicht von Hand ändern.
// Nojo-Folio: 24er Raster, Linien 1,6 stark mit runden Enden, Glyphen gefüllt.
enum Folio: String, CaseIterable {
    case ${Object.keys(icons).join(', ')}

    // (gefüllt, Befehle: 0 M x y, 1 L x y, 2 C x1 y1 x2 y2 x y, 3 Z)
    static let data: [Folio: (Bool, [Double])] = [
${lines.join('\n')}
    ]
}
`;
 fs.writeFileSync(new URL('./Haze/FolioIcons.swift',import.meta.url),swift);
 console.log('FolioIcons.swift',Object.keys(icons).length,'Symbole');
}
