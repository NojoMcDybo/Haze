import test from 'node:test';
import assert from 'node:assert/strict';
import { validGtin, foodFromOff, lookupBarcode } from '../shared/food/barcode.mjs';

// Prüfziffer selbst berechnen, um Zufallscodes zu bauen (unabhängig von validGtin geschrieben)
const withCheck = (body) => { const d = [...body].reverse().map(Number); const s = d.reduce((a, x, i) => a + x * (i % 2 ? 1 : 3), 0); return body + ((10 - (s % 10)) % 10); };
let seed = 7; const rnd = (n) => ((seed = (seed * 1103515245 + 12345) % 2 ** 31), seed % n);
const digits = (n) => Array.from({ length: n }, () => rnd(10)).join('');

test('bekannte Codes: Nutella (EAN-13), EAN-8, UPC-A gültig; falsche Prüfziffer, Buchstaben, Länge ungültig', () => {
  for (const c of ['3017620422003', '96385074', '036000291452', ' 3017620422003 ']) assert.ok(validGtin(c), c);
  for (const c of ['3017620422004', '301762042200a', '12345', '', null, '1234567890123456']) assert.ok(!validGtin(c), String(c));
});

test('Eigenschaft: jeder Code mit richtiger Prüfziffer ist gültig, jede geänderte Einzelziffer macht ihn ungültig', () => {
  for (let k = 0; k < 400; k++) {
    const len = [8, 12, 13, 14][k % 4], code = withCheck(digits(len - 1));
    assert.ok(validGtin(code), code);
    const i = rnd(len), wrong = code.slice(0, i) + ((+code[i] + 1 + rnd(9)) % 10) + code.slice(i + 1);
    assert.ok(!validGtin(wrong), `${code} → ${wrong}`);
  }
});

const NUTELLA = { status: 1, product: { product_name: 'Nutella', brands: 'Ferrero,Nutella', quantity: '400 g', product_quantity: '400', product_quantity_unit: 'g',
  nutriments: { 'energy-kcal_100g': 539, 'energy-kj_100g': 2252, proteins_100g: 6.3, fat_100g: 30.9, carbohydrates_100g: 57.5, fiber_100g: 0, sugars_100g: 56.3, salt_100g: 0.107 } } };

test('Open-Food-Facts-Antwort wird zum Eintrag wie aus dem BLS (je 100 g)', () => {
  const f = foodFromOff('3017620422003', NUTELLA);
  assert.deepEqual(f, { code: 'off:3017620422003', name: 'Nutella (Ferrero)', kcal: 539, ew: 6.3, f: 30.9, kh: 57.5, bst: 0, zu: 56.3, salz: 0.1, alk: null, unit: 'g', pack: 400 });
});

test('Getränk in ml, kcal aus kJ, fehlende Werte bleiben leer, nicht gefunden = null', () => {
  const saft = foodFromOff('1', { status: 1, product: { product_name_de: 'Orangensaft', quantity: '1 l', nutriments: { energy_100g: 180, carbohydrates_100g: 9 } } });
  assert.equal(saft.unit, 'ml'); assert.equal(saft.kcal, 43); assert.equal(saft.ew, null); assert.equal(saft.name, 'Orangensaft');
  assert.equal(foodFromOff('1', { status: 0 }), null);
  assert.equal(foodFromOff('1', { status: 1, product: { product_name: 'Ohne Werte', nutriments: {} } }), null);
});

test('Abfrage: richtige Adresse, 404 = null, ungültiger Code wirft vor dem Netz', async () => {
  let url = '';
  const f = await lookupBarcode('3017620422003', async (u) => { url = u; return { ok: true, status: 200, json: async () => NUTELLA }; });
  assert.match(url, /^https:\/\/world\.openfoodfacts\.org\/api\/v2\/product\/3017620422003\.json\?fields=/);
  assert.equal(f.kcal, 539);
  assert.equal(await lookupBarcode('96385074', async () => ({ ok: false, status: 404 })), null);
  await assert.rejects(lookupBarcode('123', async () => assert.fail('kein Netz bei ungültigem Code')), /ungültiger Barcode/);
});
