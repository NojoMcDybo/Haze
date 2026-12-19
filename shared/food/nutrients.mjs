// Bestandteile einer Mahlzeit → Nährwerte. Die KI liefert nur name, suche, menge, einheit (wie Daedalos /eintraege);
// die Werte kommen aus dem BLS 4.0 oder vom Barcode (Open Food Facts), je 100 g bzw. 100 ml.
import {searchFoods,perAmount} from './foods.mjs';
import {fpe} from '../analysis/meal.mjs';

// Spanne je Herkunft als Anteil der Menge. shortcut: feste Annahmen, nicht gemessen; ersetzen, sobald gewogene Vergleichsmahlzeiten da sind.
export const SPREAD={barcode:.05,gesagt:.1,getippt:0,video:.2,geschaetzt:.25};

/** items: [{ name, suche, menge, einheit, src, food? }] → Zeilen mit kh/f/ew/kcal und Summe. food fehlt → BLS-Suche; das gefundene
 * Lebensmittel kommt ganz mit zurück, damit die App es behält und beim Ändern der Menge nicht neu sucht. */
export function resolve(db,items){
 const rows=(items||[]).filter(i=>i&&Number.isFinite(i.menge)&&i.menge>0&&i.menge<=5000).map(i=>{
  const food=i.food??searchFoods(db,i.suche||i.name,1)[0]??null;
  // shortcut: ml wie g (Dichte 1), wie in Daedalos; bei Sirup, Öl, Sahne ungenauer.
  const v=food?perAmount(food,i.menge):{kcal:0,ew:0,f:0,kh:0},s=SPREAD[i.src]??SPREAD.geschaetzt;
  return {name:String(i.name||food?.name||'').slice(0,80),suche:String(i.suche||i.name||'').slice(0,80),menge:Math.round(i.menge),einheit:i.einheit==='ml'?'ml':'g',src:i.src||'geschaetzt',
   food,kh:v.kh,f:v.f,ew:v.ew,kcal:v.kcal,lo:round1(v.kh*(1-s)),hi:round1(v.kh*(1+s))};
 });
 const sum=k=>round1(rows.reduce((a,r)=>a+(r[k]||0),0));
 const total={kh:sum('kh'),f:sum('f'),ew:sum('ew'),kcal:Math.round(rows.reduce((a,r)=>a+(r.kcal||0),0)),lo:sum('lo'),hi:sum('hi')};
 return {rows,total:{...total,fpe:fpe(total.f,total.ew)}};
}
const round1=x=>Math.round(x*10)/10;
