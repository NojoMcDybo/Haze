// Engine fürs iPhone: shared/ unverändert als ein Skript für JavaScriptCore (kein Modul-Lader, kein Node), Einstieg ios/engine-entry.mjs.
// Swift ruft HazeEngine.load(json) und HazeEngine.analyze(json). `node ios/engine.mjs` schreibt ios/Haze/engine.js (CI vor xcodegen).
import {build} from 'esbuild';
import {fileURLToPath} from 'node:url';
export async function bundle(){
 const r=await build({entryPoints:[fileURLToPath(new URL('./engine-entry.mjs',import.meta.url))],bundle:true,format:'iife',globalName:'HazeEngine',target:'safari18',write:false,legalComments:'none'});
 return r.outputFiles[0].text;
}
if(process.argv[1]&&fileURLToPath(import.meta.url)===process.argv[1]){
 const fs=await import('node:fs');const out=new URL('./Haze/engine.js',import.meta.url);
 fs.writeFileSync(out,await bundle());console.log('engine.js',fs.statSync(out).size,'Bytes');
}
