// The web app's cocktail book (shared/cocktails.js) as Drunkin/Resources/Cocktails.json.
// node web-embed/cocktails.mjs <web-repo> <out.json>
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const [web, out] = process.argv.slice(2);
const c = await import(pathToFileURL(path.join(web, 'shared/cocktails.js')).href);
const rx = (r) => (r ? r.source : undefined);
const line = ([id, a, opt]) => ({ id, ...(typeof a === 'number' ? { oz: a } : { text: String(a) }), ...(opt && { opt: true }) });
const book = {
  groups: c.PANTRY_GROUPS,
  families: c.FAMILIES,
  staples: c.STAPLES,
  starterPantry: c.STARTER_PANTRY,
  ingredients: c.INGREDIENTS.map((i) => ({
    id: i.id,
    label: i.label,
    group: i.group,
    ...(i.one && { one: i.one }),
    ...(i.juice && { juice: true }),
    ...(i.shelf && { shelf: { types: i.shelf.types, ...(i.shelf.brands && { brands: i.shelf.brands }), ...(i.shelf.name && { name: rx(i.shelf.name) }), ...(i.shelf.not && { not: rx(i.shelf.not) }) } }),
  })),
  recipes: c.RECIPES.map((r) => ({
    id: r.id,
    name: r.name,
    family: c.familyOf(r),
    base: r.base,
    ...(r.kind && { kind: r.kind }),
    oz: r.oz,
    want: r.want || {},
    proof: r.proof,
    spec: r.spec.map(line),
    method: r.method,
    glass: r.glass || '',
    garnish: r.garnish || '',
    steps: r.steps || [],
    blurb: r.blurb || '',
    season: r.season || 'any',
  })),
};
fs.writeFileSync(out, JSON.stringify(book));
console.log(`${book.recipes.length} recipes, ${book.ingredients.length} ingredients`);
