// The web app's catalog (seed/catalog.json) as Drunkin/Resources/Catalog.json.
// node web-embed/catalog.mjs <web-repo> <out.json>
// Keeps only the fields the app decodes (Bar/Model/Catalog.swift), and drops
// any value of the wrong type, because one bad value makes JSONDecoder reject
// the whole catalog. Exits non-zero if the result looks wrong, so a release
// never ships an empty or broken catalog.
import fs from 'node:fs';
import path from 'node:path';

const [web, out] = process.argv.slice(2);
const src = JSON.parse(fs.readFileSync(path.join(web, 'seed/catalog.json'), 'utf8'));

const S = (v) => typeof v === 'string';
const N = (v) => typeof v === 'number' && Number.isFinite(v);
const B = (v) => typeof v === 'boolean';
const SA = (v) => Array.isArray(v) && v.every(S);
const NA = (v) => Array.isArray(v) && v.every(N);
const LABEL = (v) => v && typeof v === 'object' && !Array.isArray(v) && Object.values(v).every((x) => S(x) || N(x) || B(x));
const COLOR_KEYS = ['bg', 'ink', 'accent', 'band', 'collar', 'nameInk', 'bandInk', 'glass'];

const FIELDS = {
  companies: { id: S, name: S, sort: N },
  brands: { id: S, company: S, name: S, cap: S, wax: B, label: LABEL },
  expressions: {
    id: S, brand: S, name: S, type: S, proof: N, age: N, mashBill: S, distillery: S, finish: S,
    msrp: N, marketValue: N, tags: SA, shape: S, liquid: S, nose: S, palate: S, finishNotes: S,
    blurb: S, flavor: NA, flavorSource: S, batch: S, needsCheck: SA, cap: S, label: LABEL, line: S,
  },
  collections: { id: S, name: S, blurb: S, showcase: B, company: S, items: SA },
};
const REQUIRED = { companies: ['id', 'name'], brands: ['id', 'company', 'name'], expressions: ['id', 'brand', 'name'], collections: ['id', 'name', 'items'] };

let dropped = 0;
function clean(kind, item) {
  const o = {};
  for (const [k, ok] of Object.entries(FIELDS[kind])) {
    if (item[k] === undefined || item[k] === null) continue;
    if (ok(item[k])) o[k] = item[k];
    else dropped++;
  }
  if (!REQUIRED[kind].every((k) => k in o)) return null;
  // The app's own fields, derived from the label like the web app's painters.
  if (o.label && kind !== 'collections') {
    const colors = Object.fromEntries(COLOR_KEYS.filter((k) => S(o.label[k])).map((k) => [k, o.label[k]]));
    if (Object.keys(colors).length) o.colors = colors;
    if (kind === 'expressions' && S(o.label.series)) o.series = o.label.series;
  }
  return o;
}

const file = { format: 'drunkin.catalog', version: 1 };
for (const kind of Object.keys(FIELDS)) {
  const list = Array.isArray(src[kind]) ? src[kind] : [];
  const seen = new Set();
  file[kind] = list.map((x) => clean(kind, x || {})).filter((x) => x && !seen.has(x.id) && seen.add(x.id));
}
if (file.expressions.length < 100 || file.brands.length < 20) {
  console.error(`catalog looks wrong: ${file.brands.length} brands, ${file.expressions.length} expressions`);
  process.exit(1);
}
fs.writeFileSync(out, JSON.stringify(file));
console.log(`catalog: ${file.brands.length} brands, ${file.expressions.length} expressions, ${file.collections.length} collections (${dropped} bad values dropped)`);
