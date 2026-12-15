// Rendert desktop/icon.svg zu desktop/icon.png (256), desktop/icon-1024.png und desktop/nebel.ico (16–256, PNG-Einträge).
// Aufruf: node_modules/electron/dist/electron.exe tools/render-icon.cjs
const {app,BrowserWindow}=require('electron');const fs=require('fs'),path=require('path');
const dir=path.join(__dirname,'..','desktop'),svg=fs.readFileSync(path.join(dir,'icon.svg'),'utf8');
async function render(w,size){
 await w.loadURL('data:text/html;charset=utf-8,'+encodeURIComponent(`<body style="margin:0;background:transparent">${svg.replace('width="1024" height="1024"',`width="${size}" height="${size}"`)}</body>`));
 await new Promise(r=>setTimeout(r,300));const img=await w.capturePage(),s=img.getSize(),k=s.width/1024;return img.crop({x:0,y:0,width:Math.round(size*k),height:Math.round(size*k)}).resize({width:size,height:size,quality:'best'});
}
// ICO: 256 als PNG, kleinere als 32-Bit-Bitmap (DIB), weil GDI+, NSIS und ältere Werkzeuge kleine PNG-Einträge nicht lesen.
function dib(img){const s=img.getSize().width,px=img.toBitmap(),mask=Math.ceil(s/32)*4*s,h=Buffer.alloc(40);h.writeUInt32LE(40,0);h.writeInt32LE(s,4);h.writeInt32LE(2*s,8);h.writeUInt16LE(1,12);h.writeUInt16LE(32,14);h.writeUInt32LE(s*s*4+mask,20);
 const rows=[];for(let y=s-1;y>=0;y--)rows.push(px.subarray(y*s*4,(y+1)*s*4));return Buffer.concat([h,...rows,Buffer.alloc(mask)]);}
function ico(pngs){
 const head=Buffer.alloc(6+16*pngs.length);head.writeUInt16LE(0,0);head.writeUInt16LE(1,2);head.writeUInt16LE(pngs.length,4);
 let off=head.length;pngs.forEach(([s,b],i)=>{const o=6+16*i;head[o]=s>=256?0:s;head[o+1]=s>=256?0:s;head.writeUInt16LE(1,o+4);head.writeUInt16LE(32,o+6);head.writeUInt32LE(b.length,o+8);head.writeUInt32LE(off,o+12);off+=b.length;});
 return Buffer.concat([head,...pngs.map(p=>p[1])]);
}
app.whenReady().then(async()=>{try{
 const w=new BrowserWindow({width:1024,height:1024,show:false,useContentSize:true,backgroundColor:'#121214',webPreferences:{offscreen:true}});
 const out={};for(const s of [1024,256,128,64,48,32,24,16])out[s]=await render(w,s);
 fs.writeFileSync(path.join(dir,'icon-1024.png'),out[1024].toPNG());fs.writeFileSync(path.join(dir,'icon.png'),out[256].toPNG());
 fs.writeFileSync(path.join(dir,'nebel.ico'),ico([256,128,64,48,32,24,16].map(s=>[s,s>=256?out[s].toPNG():dib(out[s])])));
 console.log('ok');app.quit();}catch(e){console.error(e);app.exit(1);}
});
