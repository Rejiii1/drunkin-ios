// Which bottles have to be drawn again? Each bottle's fingerprint covers everything it is drawn
// from: its catalog entries and shape, its brand's painter files (with their art), and the code
// every bottle shares. The nightly job adds a brand by touching the lists in shapes.js, labels/index.js
// and flavor.js, which changes no other bottle, so those lists don't count. Anything this file
// doesn't recognise counts for every bottle: at worst they are all drawn again.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

export const sha = (data) => crypto.createHash('sha256').update(data).digest('hex');

const IMPORT = /(?:^|\n)\s*(?:import|export)\s[^'"`]*?from\s*['"](\.[^'"]+)['"]|(?:^|\n)\s*import\s*['"](\.[^'"]+)['"]/g;

// Lines that only list brands.
const LISTS = {
  'shared/shapes.js': /^(import \w+ from '\.\/shapes\/|export const SHAPE_DEFS = \{ \.\.\.BASE_DEFS,)/,
  'shared/flavor.js': /^export const LABEL_STYLES = \[/,
};

export function fingerprinter(web, tool) {
  const text = new Map();
  const read = (rel) => {
    if (!text.has(rel)) {
      const list = LISTS[rel];
      const src = fs.readFileSync(path.join(web, rel), 'utf8');
      text.set(rel, list ? src.split('\n').filter((l) => !list.test(l)).join('\n') : src);
    }
    return text.get(rel);
  };
  // A file and everything it imports, as one hash. `skip`: files that count elsewhere.
  const tree = (roots, skip = () => false) => {
    const seen = new Set();
    const queue = [...roots];
    while (queue.length) {
      const rel = queue.pop();
      if (seen.has(rel) || skip(rel) || !/\.(js|jsx|mjs)$/.test(rel)) continue;
      seen.add(rel);
      for (const m of read(rel).matchAll(IMPORT)) queue.push(path.posix.join(path.posix.dirname(rel), m[1] || m[2]));
    }
    return sha([...seen].sort().map((rel) => `${rel}\n${sha(read(rel))}`).join('\n'));
  };
  const perBottle = (rel) => rel.startsWith('src/lib/labels/') || rel.startsWith('shared/shapes/');
  const shared = sha(
    [tool, tree(['src/lib/labelArt.js', 'src/three/parts.js', 'src/components/BottleSvg.jsx', 'shared/shapes.js', 'shared/flavor.js'], perBottle), sha(fs.readFileSync(path.join(web, 'package-lock.json')))].join('\n')
  );
  const painters = new Map();
  const painter = (file) => {
    // Its imports outside labels/ are shared code, counted above.
    if (!painters.has(file)) painters.set(file, tree([`src/lib/labels/${file}`], (rel) => !rel.startsWith('src/lib/labels/')));
    return painters.get(file);
  };
  return ({ data, styles }) => sha([shared, data, ...[...styles].sort().map(painter)].join('\n'));
}
