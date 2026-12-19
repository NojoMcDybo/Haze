// Lebensmittelsuche im BLS 4.0 (shared/food/bls.json). Übernommen aus Daedalos engine/foods.js (eigenes Projekt, D:\Dev\tide), unverändert bis auf Pfade.
// Quelle muss in der App genannt werden: Max Rubner-Institut, BLS 4.0 (steht in der JSON unter „quelle“).

const norm = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/ß/g, 'ss');
// BLS nutzt Oberbegriffe; Alltagswörter darauf abbilden. shortcut: von Hand, mit echten Suchanfragen erweitern.
const SYN = { spaghetti: 'teigwaren', nudeln: 'teigwaren', pasta: 'teigwaren', penne: 'teigwaren', makkaroni: 'teigwaren', fusilli: 'teigwaren' };
const idx = new WeakMap();

function index(db) {
  if (!idx.has(db)) {
    const F = db.felder;
    idx.set(db, db.daten.map((r) => {
      const n = norm(r[1]), food = Object.fromEntries(F.map((f, i) => [f, r[i]]));
      // Wörter in Klammern („Kräuterquark (aus Magerquark)“) beschreiben Zutaten, nicht das Lebensmittel: zählen nur schwach
      return { food, words: n.replace(/\([^)]*\)/g, ' ').split(/[^a-z0-9]+/).filter(Boolean), all: n.split(/[^a-z0-9]+/), joined: n.replace(/[^a-z0-9]/g, '') };
    }));
  }
  return idx.get(db);
}

/** Sucht nach Wörtern; jedes Wort muss passen (ganz, als Wortanfang oder in einem zusammengesetzten Wort). Kurze, genaue Namen zuerst. */
export function searchFoods(db, query, n = 8) {
  const toks = norm(query).split(/[^a-z0-9]+/).filter(Boolean).flatMap((t) => (SYN[t] || t).split(' '));
  if (!toks.length) return [];
  const hits = [];
  for (const e of index(db)) {
    let s = 0;
    for (const t of toks) {
      if (e.words.includes(t) || e.joined.startsWith(t)) s += 3; // „haferflocken“ = „Hafer Flocken“
      else if (e.words.some((w) => w.startsWith(t))) s += 2;
      else if (e.all.some((w) => w.startsWith(t)) || (t.length >= 3 && e.joined.includes(t))) s += 1;
      else { s = -1; break; }
    }
    if (s < 0) continue;
    if (e.words[0].startsWith(toks[0]) || e.joined.startsWith(toks[0])) s += e.words[0] === toks[0] || e.joined === toks[0] ? 3 : 2;
    hits.push([s - e.joined.length * 0.02, e.food]);
  }
  return hits.sort((a, b) => b[0] - a[0]).slice(0, n).map((h) => h[1]);
}

// Getränk: BLS-Gruppen N (alkoholfrei) und P (alkoholisch) oder Name; Pulver, Konzentrat, Konserve nicht.
// shortcut: BLS-Werte gelten je 100 g, für Getränke als 100 ml genommen (Dichte ≈ 1); bei Sirup/Likör ungenauer.
const DRINK = /(saft|nektar|schorle|limonade|wasser|getränk|bier|wein|sekt|kefir|buttermilch)\b|^(h-)?(voll)?milch\b/i;
export const isDrink = (f) => (/^[NP]/.test(f.code ?? '') || DRINK.test(f.name ?? '')) && !/pulver|konzentrat|konserve|in fruchtsaft|sirup/i.test(f.name ?? '');

/** Nährwerte für eine Menge in g (BLS gilt je 100 g); fehlende Werte zählen als 0. */
export function perAmount(food, g) {
  const k = g / 100, v = (x) => Math.round((x ?? 0) * k * 10) / 10;
  return { kcal: Math.round((food.kcal ?? 0) * k), ew: v(food.ew), f: v(food.f), kh: v(food.kh), bst: v(food.bst), zu: v(food.zu), salz: v(food.salz) };
}
