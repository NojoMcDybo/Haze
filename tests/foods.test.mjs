import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { searchFoods, perAmount, isDrink } from '../shared/food/foods.mjs';

const db = JSON.parse(readFileSync(new URL('../shared/food/bls.json', import.meta.url), 'utf8'));
const top = (q) => searchFoods(db, q, 1)[0]?.name;

test('Spalten richtig zugeordnet: kcal passt zur BLS-Formel aus Eiweiß, KH, Fett, Ballaststoffen, Alkohol', () => {
  const full = db.daten.map((r) => Object.fromEntries(db.felder.map((f, i) => [f, r[i]]))).filter((f) => f.ew != null && f.f != null && f.bst != null);
  const ok = full.filter((f) => Math.abs(f.kcal - (4 * f.ew + 4 * f.kh + 9 * f.f + 2 * f.bst + 7 * (f.alk ?? 0))) <= Math.max(6, f.kcal * 0.08));
  assert.ok(full.length > 6900 && ok.length / full.length > 0.95, `${ok.length}/${full.length}`);
});

test('Alltagswörter finden das Grundlebensmittel zuerst', () => {
  assert.equal(top('Banane'), 'Banane roh');
  assert.equal(top('Haferflocken'), 'Hafer Flocken');
  assert.match(top('Magerquark'), /^Speisequark Magerstufe/);
  assert.match(top('parmesan'), /^Parmesan/);
  assert.match(top('Spaghetti'), /Teigwaren/);
  assert.match(top('kase'), /Käse/); // ohne Umlaut getippt
  assert.deepEqual(searchFoods(db, '  '), []);
  assert.deepEqual(searchFoods(db, 'xyzqw'), []);
});

test('Eigenschaft: der genaue Name jedes Lebensmittels findet es unter den ersten fünf', () => {
  const miss = db.daten.filter((r, i) => i % 7 === 0 && !searchFoods(db, r[1], 5).some((f) => f.code === r[0])).map((r) => r[1]);
  assert.deepEqual(miss.slice(0, 5), [], `${miss.length} nicht gefunden`);
});

test('Getränke erkennen: Wasser, Saft, Milch, Kaffee, Bier ja; Pulver, Konzentrat, Obst, Joghurt nein', () => {
  const name = (q) => searchFoods(db, q, 1)[0];
  for (const q of ['Trinkwasser', 'Mineralwasser still', 'Orangensaft', 'Vollmilch frisch', 'Milch fettarm', 'Kaffee Getränk', 'Pilsner Bier', 'Ananassaftschorle']) assert.ok(isDrink(name(q)), `${q} → ${name(q)?.name}`);
  for (const q of ['Kaffeeersatzpulver', 'Limettensaft Konzentrat', 'Banane', 'Wassermelone', 'Joghurt', 'Haferflocken']) assert.ok(!isDrink(name(q)), `${q} → ${name(q)?.name}`);
});

test('Menge rechnet je 100 g, fehlende Werte als 0', () => {
  const quark = searchFoods(db, 'Magerquark', 1)[0];
  assert.equal(perAmount(quark, 150).ew, Math.round(quark.ew * 15) / 10);
  assert.equal(perAmount({ kcal: 41, ew: 0.8, f: null, kh: 8.5 }, 200).f, 0);
});

test('Runde 8: Alltagswörter treffen das Grundlebensmittel, nicht Sonderform oder Gericht', () => {
  const cases = {
    Brötchen: /^Weizenbrötchen$/, Reis: /^Reis gekocht/, Toastbrot: /toastbrot$/i, Chips: /^Kartoffelchips/, Erdbeeren: /^Erdbeere roh/,
    Tomaten: /^Tomate roh/, Blaubeeren: /^Heidelbeere roh/, Hafermilch: /^Haferdrink/, Gummibärchen: /^Fruchtgummi/, Hüttenkäse: /^Körniger Frischkäse/,
    Quark: /^Speisequark/, Ei: /^Hühnerei roh/, 'Cola Zero': /Süßungsmitteln/, 'Skyr Natur': /^Skyr/, 'Griechischer Joghurt': /^Joghurt/,
    Spätzle: /Spätzle/, Haferflocken: /^Hafer Flocken$/, Bier: /^Pilsner Bier$/, Ketchup: /^Tomatenketchup/,
  };
  for (const [q, re] of Object.entries(cases)) assert.match(top(q) ?? '', re, q);
  // Sonderformen, wenn danach gefragt wird
  assert.match(top('Toastbrot glutenfrei'), /glutenfrei/);
  assert.match(top('Brötchen mit Fleischkäse'), /Fleischkäse/);
});

test('Runde 8: passt nur ein Teil der Wörter, kommt ein Ersatz mit loose = true', () => {
  const [pizza] = searchFoods(db, 'Tiefkühlpizza', 1);
  assert.match(pizza.name, /Pizza/);
  assert.equal(pizza.loose, true);
  assert.equal(searchFoods(db, 'Banane', 1)[0].loose, undefined);
});
