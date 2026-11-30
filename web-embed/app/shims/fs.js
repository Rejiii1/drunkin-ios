// node:fs for the server code in the page. Photos (UPLOAD_PATH) are handed to
// the app, which stores them and serves /photos/*; the seed catalog is bundled.
import { Buffer } from 'buffer';
import catalog from '../../../seed/catalog.json';

const files = new Map();
const post = (msg) => window.webkit?.messageHandlers?.drunkin?.postMessage(msg);
const isSeed = (p) => String(p).endsWith('seed/catalog.json');
const photoName = (p) => String(p).match(/\/uploads\/([^/]+)$/)?.[1];

export function existsSync(p) {
  return isSeed(p) || files.has(String(p)) || /\/uploads\/?$/.test(String(p)) || globalThis.__drunkinPhotos?.has(photoName(p));
}
export function readFileSync(p, enc) {
  if (isSeed(p)) return enc ? JSON.stringify(catalog) : Buffer.from(JSON.stringify(catalog));
  const b = files.get(String(p));
  if (b == null) {
    const e = new Error(`ENOENT: ${p}`);
    e.code = 'ENOENT';
    throw e;
  }
  return enc ? b.toString(enc === 'utf-8' ? 'utf8' : enc) : b;
}
export function writeFileSync(p, data) {
  const b = Buffer.isBuffer(data) ? data : Buffer.from(data);
  files.set(String(p), b);
  const name = photoName(p);
  if (name) {
    globalThis.__drunkinPhotos?.add(name);
    post({ type: 'photo', name, b64: b.toString('base64') });
  }
}
export function unlinkSync(p) {
  files.delete(String(p));
  const name = photoName(p);
  if (name) {
    globalThis.__drunkinPhotos?.delete(name);
    post({ type: 'photoDelete', name });
  }
}
export function readdirSync(dir) {
  if (/\/uploads\/?$/.test(String(dir))) return [...(globalThis.__drunkinPhotos || [])];
  const d = String(dir).replace(/\/$/, '') + '/';
  return [...new Set([...files.keys()].filter((k) => k.startsWith(d)).map((k) => k.slice(d.length).split('/')[0]))];
}
export const statSync = (p) => ({ size: files.get(String(p))?.length ?? 0, mtimeMs: Date.now(), isDirectory: () => false, isFile: () => true });
export const mkdirSync = () => {};
export const copyFileSync = (a, b) => files.has(String(a)) && files.set(String(b), files.get(String(a)));
export const renameSync = (a, b) => {
  copyFileSync(a, b);
  files.delete(String(a));
};
export const rmSync = (p) => files.delete(String(p));
export const promises = { readFile: async (p, e) => readFileSync(p, e), writeFile: async (p, d) => writeFileSync(p, d) };
const fs = { existsSync, readFileSync, writeFileSync, unlinkSync, readdirSync, statSync, mkdirSync, copyFileSync, renameSync, rmSync, promises };
globalThis.__drunkinFS = fs;
export default fs;
