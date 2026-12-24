// A kit as the app downloads it: an index of everything, and one pack per bottle and per shape
// with that one's files. The app (Drunkin/Bar/Store/BottleLibrary.swift) reads the index, works out
// which files it hasn't got, and fetches only the packs that hold them.
// Raw deflate throughout (Apple's "zlib"). A pack, inflated: for each file, u32 name length, u32 data
// length (little endian), name, data. Files are named by their content, so the app can check them.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { sha } from './sources.mjs';

/** Raise when an older app couldn't use the kit (BottleLibrary.format). Each format has its own record. */
export const FORMAT = 1;

export const kindOf = (file) => (file.endsWith('.bin') ? 'meshes' : 'art');
const artOf = (e) => [e.label, e.band, e.tag, e.cap, e.bottle2dEmpty, e.bottle2dFull, ...Object.values(e.batches || {}).flatMap((b) => [b.label, b.band])];

export function readKit(dir) {
  const json = (file) => JSON.parse(fs.readFileSync(path.join(dir, file), 'utf8'));
  const { hash, made } = json('kit.json');
  const manifest = json('manifest.json');
  const packs = {};
  const add = (files) => {
    const names = [...new Set(files.filter(Boolean))].sort();
    if (names.length) packs[sha(names.join('\n')).slice(0, 32)] = names;
  };
  for (const s of Object.values(manifest.shapes)) add(Object.values(s.meshes));
  for (const e of Object.values(manifest.expressions)) add(artOf(e));
  const size = (names) => names.reduce((n, f) => n + fs.statSync(path.join(dir, kindOf(f), f)).size, 0);
  const index = {
    format: FORMAT,
    made,
    manifest,
    catalog: json('catalog.json'),
    packs: Object.fromEntries(Object.entries(packs).map(([id, files]) => [id, { files, bytes: size(files) }])),
  };
  return {
    hash,
    made,
    packs,
    index: zlib.deflateRawSync(JSON.stringify(index), { level: 9 }),
    pack(id) {
      const parts = packs[id].flatMap((f) => {
        const name = Buffer.from(f);
        const data = fs.readFileSync(path.join(dir, kindOf(f), f));
        const head = Buffer.alloc(8);
        head.writeUInt32LE(name.length, 0);
        head.writeUInt32LE(data.length, 4);
        return [head, name, data];
      });
      return zlib.deflateRawSync(Buffer.concat(parts));
    },
  };
}
