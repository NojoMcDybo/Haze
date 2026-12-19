// Lebensmittelsuche im BLS 4.0 (shared/food/bls.json). Übernommen aus Daedalos engine/foods.js (eigenes Projekt, D:\Dev\tide), unverändert bis auf Pfade.
// Quelle muss in der App genannt werden: Max Rubner-Institut, BLS 4.0 (steht in der JSON unter „quelle“).

const norm = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/ß/g, 'ss');
// BLS nutzt Oberbegriffe; Alltagswörter darauf abbilden. shortcut: von Hand, mit echten Suchanfragen erweitern.
const SYN = {
  spaghetti: 'teigwaren', nudeln: 'teigwaren', pasta: 'teigwaren', penne: 'teigwaren', makkaroni: 'teigwaren', fusilli: 'teigwaren',
  // Haze Runde 8: häufige Wörter, die im BLS anders heißen
  hafermilch: 'haferdrink', sojamilch: 'sojadrink', mandelmilch: 'mandeldrink', reismilch: 'reisdrink',
  blaubeeren: 'heidelbeere', blaubeere: 'heidelbeere', gummibarchen: 'fruchtgummi', gummibaren: 'fruchtgummi', weingummi: 'fruchtgummi',
  nutella: 'nuss nougat creme', huttenkase: 'korniger frischkase', cottage: 'korniger frischkase',
  basmatireis: 'reis', jasminreis: 'reis', basmati: 'reis', wrap: 'weizentortilla', wraps: 'weizentortilla', tortilla: 'weizentortilla',
  apfelschorle: 'fruchtsaftschorle apfel', orangenschorle: 'fruchtsaftschorle orange',
  eis: 'speiseeis', genovese: 'verde', semmel: 'weizenbrotchen', semmeln: 'weizenbrotchen', brotchen: 'weizenbrotchen', toast: 'toastbrot', ei: 'huhnerei', eier: 'huhnerei', schinken: 'kochschinken', quark: 'speisequark magerstufe', frischkase: 'frischkasezubereitung natur',
  raucherlachs: 'lachs gerauchert', bier: 'pilsner bier', pils: 'pilsner bier',
  pommes: 'pommes frites', fritten: 'pommes frites', ketchup: 'tomatenketchup', chips: 'kartoffelchips', erdnusse: 'erdnuss', mandeln: 'mandel', zero: 'sussungsmitteln',
};
// Wörter, die ein Lebensmittel zur Sonderform machen: zählen nur, wenn sie gesucht werden.
// (Schreibweise wie nach norm(): Umlaute ohne Punkte, ß als ss.)
const SPECIAL = new Set(['glutenfrei', 'laktosefrei', 'zuckerfrei', 'energiereduziert', 'kohlenhydratreduziert', 'alkoholfrei', 'mehl', 'kleie', 'starke', 'griess',
  'pulver', 'instantpulver', 'instant', 'konzentrat', 'getrocknet', 'konserve', 'gezuckert', 'diat', 'vegan', 'vegetarisch', 'sussungsmitteln', 'tiefgefroren',
  'angereichert', 'rohmasse', 'trockenprodukt', 'gebrannt', 'dragiert', 'kandiert']);
// Füllwörter, die das Lebensmittel nicht ändern („Skyr Natur“, „Griechischer Joghurt“): fallen weg, wenn noch etwas übrig bleibt.
const STOP = new Set(['natur', 'naturell', 'pur', 'bio', 'klassisch', 'original', 'griechischer', 'griechisch', 'griechische', 'normal', 'normaler', 'normale']);
const idx = new WeakMap();

function index(db) {
  if (!idx.has(db)) {
    const F = db.felder;
    idx.set(db, db.daten.map((r) => {
      const n = norm(r[1]), food = Object.fromEntries(F.map((f, i) => [f, r[i]]));
      // Wörter in Klammern („Kräuterquark (aus Magerquark)“) beschreiben Zutaten, nicht das Lebensmittel: zählen nur schwach
      return { food, dash: /^[a-z0-9]+-/.test(n), words: n.replace(/\([^)]*\)/g, ' ').split(/[^a-z0-9]+/).filter(Boolean), all: n.split(/[^a-z0-9]+/), joined: n.replace(/[^a-z0-9]/g, '') };
    }));
  }
  return idx.get(db);
}

// Mehrzahl und Fugen grob auf die Grundform: „erdbeeren“ → „erdbeere“, „tomaten“ → „tomate“, „nuesse“ → „nuss“.
const stems = (t) => {
  const out = [t];
  if (t.endsWith('nusse')) out.push(t.slice(0, -5) + 'nuss');
  if (t.length > 5 && /(en|ln|rn)$/.test(t)) out.push(t.slice(0, -1));
  if (t.length > 5 && t.endsWith('en')) out.push(t.slice(0, -2));
  if (t.length > 4 && /[^s]s$/.test(t)) out.push(t.slice(0, -1));
  return out;
};

// Wie gut ein Wort ein Lebensmittel trifft: 4 genau, 3 Wortanfang oder Ende eines zusammengesetzten Worts („Weizenbrötchen“ für
// „brötchen“), 1 nur in Klammern oder irgendwo im Namen; 0 = gar nicht.
function hit(e, t) {
  let best = 0;
  for (const [k, v] of stems(t).entries()) {
    const less = k ? 0.5 : 0;
    let s = 0;
    if (e.words.includes(v) || e.words[0] + (e.words[1] ?? '') === v) s = 4;
    else if (e.words.some((w) => w.startsWith(v)) || e.joined.startsWith(v)) s = 3;
    else if (v.length >= 4 && e.words.some((w) => w.endsWith(v))) s = 2.5;
    else if (e.all.some((w) => w.startsWith(v)) || (v.length >= 3 && e.joined.includes(v))) s = 1;
    if (s) best = Math.max(best, s - less);
  }
  return best;
}

function rank(db, toks) {
  const hits = [];
  for (const e of index(db)) {
    let s = 0;
    for (const t of toks) {
      const h = hit(e, t);
      if (!h) { s = -1; break; }
      s += h;
    }
    if (s < 0) continue;
    const head = e.words[0], t0 = stems(toks[0]);
    if (t0.includes(head) || t0.includes(head + (e.words[1] ?? ''))) s += 3;
    else if (t0.some((v) => head.startsWith(v))) s += 2;
    else if (t0.some((v) => v.length >= 4 && head.endsWith(v))) s += 0.5;
    // „Quark-Plunder“, „Paprika-Gurkengemüse“: das gesuchte Wort ist nur Bestimmungswort, gemeint ist etwas anderes.
    if (e.dash && t0.some((v) => head.startsWith(v))) s -= 3;
    // Sonderformen und Gerichte („… mit …“) nur, wenn danach gefragt ist.
    for (const w of e.words) if (SPECIAL.has(w) && !toks.includes(w)) s -= 5;
    if ((e.words.includes('mit') || e.words.includes('und')) && !toks.includes('mit')) s -= 2.5;
    // Obst und Gemüse ohne Angabe: roh.
    if (/^[FG]/.test(e.food.code) && e.words.includes('roh')) s += 0.5;
    hits.push([s - e.joined.length * 0.02, e.food]);
  }
  return hits.sort((a, b) => b[0] - a[0]);
}

/** Sucht nach Wörtern; jedes Wort muss passen (ganz, als Wortanfang, als Ende eines zusammengesetzten Worts oder in der Grundform).
 * Grundlebensmittel vor Sonderformen und Gerichten, kurze Namen zuerst. Passt nichts mit allen Wörtern, zählt das längste Wort
 * allein bzw. das Ende eines zusammengesetzten Worts („Tiefkühlpizza“ → Pizza), mit Abschlag. */
export function searchFoods(db, query, n = 8) {
  // Alltagswörter ersetzen: ein Wort immer („Brötchen“ → Weizenbrötchen), mehrere nur, wenn sie so nichts finden; ein voller
  // BLS-Name („Brötchen mit Fleischkäse“) bleibt also, wie er ist.
  const raw = norm(query).split(/[^a-z0-9]+/).filter(Boolean);
  const syn = raw.flatMap((t) => (SYN[t] || t).split(' '));
  const clean = (l) => (l.some((t) => !STOP.has(t)) ? l.filter((t) => !STOP.has(t)) : l);
  let toks = clean(raw.length === 1 ? syn : raw);
  if (!toks.length) return [];
  let hits = rank(db, toks), loose = false;
  if (!hits.length && raw.length > 1) { toks = clean(syn); hits = rank(db, toks); }
  if (!hits.length) {
    loose = true;
    // Ein Wort weglassen: von allen Möglichkeiten die mit dem besten Treffer.
    if (toks.length > 1) {
      for (const t of toks) {
        const h = rank(db, toks.filter((x) => x !== t));
        if (h.length && (!hits.length || h[0][0] > hits[0][0])) hits = h;
      }
    }
    // Sonst das Ende des längsten Worts („Tiefkühlpizza“ → „pizza“).
    const long = [...toks].sort((a, b) => b.length - a.length)[0];
    for (let i = 1; !hits.length && long.length - i >= 4; i++) hits = rank(db, [long.slice(i)]);
  }
  // `loose`: nur ein Teil der Wörter passt; die App sucht dann zuerst online (Open Food Facts) und nimmt das hier nur ersatzweise.
  return hits.slice(0, n).map((h) => (loose ? { ...h[1], loose: true } : h[1]));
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
