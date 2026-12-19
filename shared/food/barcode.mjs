// Barcode → Lebensmittel über Open Food Facts (Daten unter ODbL; Quelle in der App nennen). Rein bis auf fetch, das hereingereicht wird.
// Übernommen aus Daedalos engine/barcode.js; in Haze ruft Swift Open Food Facts ab und reicht die Antwort an foodFromOff.
// Ergebnis hat dieselbe Form wie ein BLS-Eintrag aus foods.js (Werte je 100 g bzw. 100 ml), damit die Erfassen-Karte beides gleich behandelt.

/** GTIN/EAN-8, UPC-A (12), EAN-13, GTIN-14 mit gültiger Prüfziffer (Gewichte 3/1 von rechts). */
export function validGtin(code) {
  const s = String(code ?? '').trim();
  if (!/^(\d{8}|\d{12,14})$/.test(s)) return false;
  let sum = 0;
  for (let i = s.length - 2, w = 3; i >= 0; i--, w = 4 - w) sum += +s[i] * w;
  return (10 - (sum % 10)) % 10 === +s[s.length - 1];
}

const num = (x) => (x === '' || x == null || Number.isNaN(+x) ? null : Math.round(+x * 10) / 10);

/** Antwort von /api/v2/product/<code>.json → Lebensmittel oder null (nicht gefunden oder ohne Nährwerte). */
export function foodFromOff(code, json) {
  const p = json?.status === 1 ? json.product : null;
  const n = p?.nutriments;
  if (!n) return null;
  const kj = num(n['energy-kj_100g'] ?? n.energy_100g);
  const kcal = num(n['energy-kcal_100g']) ?? (kj == null ? null : Math.round(kj / 4.184));
  const food = { code: 'off:' + code, name: '', kcal, ew: num(n.proteins_100g), f: num(n.fat_100g), kh: num(n.carbohydrates_100g), bst: num(n.fiber_100g), zu: num(n.sugars_100g), salz: num(n.salt_100g), alk: num(n.alcohol_100g) };
  if (food.kcal == null && food.ew == null && food.f == null && food.kh == null) return null;
  const name = (p.product_name_de || p.product_name || '').trim(), brand = (p.brands || '').split(',')[0].trim();
  food.name = (name && brand && !name.toLowerCase().includes(brand.toLowerCase()) ? `${name} (${brand})` : name || brand || `Produkt ${code}`).slice(0, 120);
  food.unit = (p.product_quantity_unit || '').toLowerCase() === 'ml' || /\d\s*(ml|cl|l)\b/i.test(p.quantity || '') ? 'ml' : 'g';
  const q = +p.product_quantity;
  if (q > 0 && q < 5000) food.pack = Math.round(q);
  return food;
}

const FIELDS = 'code,product_name,product_name_de,brands,quantity,product_quantity,product_quantity_unit,nutriments';

/** Fragt Open Food Facts ab. null = unbekannt oder ohne Nährwerte; wirft bei Netzfehler oder ungültigem Code. */
export async function lookupBarcode(code, fetchFn = fetch) {
  const s = String(code).trim();
  if (!validGtin(s)) throw new Error('ungültiger Barcode');
  const r = await fetchFn(`https://world.openfoodfacts.org/api/v2/product/${s}.json?fields=${FIELDS}`, { headers: { 'X-User-Agent': 'Haze/0.4 (iOS)' } });
  if (r.status === 404) return null;
  if (!r.ok) throw new Error(`Open Food Facts: HTTP ${r.status}`);
  return foodFromOff(s, await r.json());
}
