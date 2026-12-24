// Adds the catalog and the kit's own details to a freshly drawn kit, and says whether anything in
// it differs from the last one.
// node finish.mjs <kit> <web-app-checkout> [last-kit]
//   <kit>/catalog.json   the app's catalog (../catalog.mjs), from the same checkout as the art
//   <kit>/kit.json       { format, hash, made, web }: `made` (seconds) is the kit's age, which the
//                        app compares; it only moves when the contents do.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { FORMAT } from './packs.mjs';
import { sha } from './sources.mjs';

const [kit, web, last] = process.argv.slice(2);
const read = (dir, file) => fs.readFileSync(path.join(dir, file), 'utf8');
execFileSync(process.execPath, [path.join(import.meta.dirname, '..', 'catalog.mjs'), web, path.join(kit, 'catalog.json')], { stdio: 'inherit' });

const hash = sha([FORMAT, sha(read(kit, 'manifest.json')), sha(read(kit, 'catalog.json'))].join('\n'));
const old = last && fs.existsSync(path.join(last, 'kit.json')) ? JSON.parse(read(last, 'kit.json')) : null;
const changed = old?.hash !== hash;
const made = changed ? Math.max(Math.floor(Date.now() / 1000), (old?.made || 0) + 1) : old.made;
const commit = execFileSync('git', ['-C', web, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();
fs.writeFileSync(path.join(kit, 'kit.json'), JSON.stringify({ format: FORMAT, hash, made, web: commit }));
console.log(changed ? `new kit ${hash.slice(0, 12)}` : 'nothing changed since the last kit');
if (process.env.GITHUB_OUTPUT) fs.appendFileSync(process.env.GITHUB_OUTPUT, `changed=${changed}\nhash=${hash.slice(0, 16)}\n`);
