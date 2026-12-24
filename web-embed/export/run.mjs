// Drives the exporter page in headless Chrome (DevTools protocol, files
// served from disk, no web server) and writes the native renderer's assets:
//   <out>/manifest.json
//   <out>/meshes/<hash>.bin   u32 vertexCount, u32 indexCount,
//                             f32 positions[3n], f32 normals[3n], f32 uvs[2n], u32 indices[m]
//   <out>/art/<hash>.webp
//   <out>/fingerprints.json   what each bottle was drawn from (../kit/sources.mjs)
// Files are named by their content, so a bottle that hasn't changed keeps its files: the app, its
// updates (../kit) and its caches all go by the name.
// With PREV=<an earlier out>, only bottles whose fingerprint changed are drawn; the rest are copied.
// Several Chromes share the bottles, one per CPU core: painting is single-threaded in each.
// node run.mjs <exporter-page-dir> <out-dir> <web-app-checkout>
//   (CHROME=path to override the browser, CHROME_FLAGS=more switches, WORKERS=n how many)
import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fingerprinter, sha } from '../kit/sources.mjs';

const [pageDir, outDir, webDir] = process.argv.slice(2);
const chrome =
  process.env.CHROME ||
  ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', 'C:/Program Files/Google/Chrome/Application/chrome.exe', '/usr/bin/google-chrome'].find((p) => fs.existsSync(p));
if (!chrome) throw new Error('No Chrome found; set CHROME.');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const types = { html: 'text/html', js: 'text/javascript', css: 'text/css', json: 'application/json', webp: 'image/webp', png: 'image/png', jpg: 'image/jpeg', woff2: 'font/woff2', woff: 'font/woff', svg: 'image/svg+xml' };

fs.rmSync(outDir, { recursive: true, force: true });
fs.mkdirSync(path.join(outDir, 'meshes'), { recursive: true });
fs.mkdirSync(path.join(outDir, 'art'), { recursive: true });

// Stores a file under its content's name and hands that name back.
function put(kind, ext, data) {
  const name = `${sha(data).slice(0, 32)}.${ext}`;
  fs.writeFileSync(path.join(outDir, kind, name), data);
  return name;
}

function writeMesh(m) {
  const p = Buffer.from(m.position, 'base64');
  const n = Buffer.from(m.normal, 'base64');
  const t = Buffer.from(m.uv, 'base64');
  const i = m.index ? Buffer.from(m.index, 'base64') : Buffer.alloc(0);
  const head = Buffer.alloc(8);
  head.writeUInt32LE(m.count, 0);
  head.writeUInt32LE(i.length / 4, 4);
  return put('meshes', 'bin', Buffer.concat([head, p, n, t, i]));
}

// One headless Chrome with the exporter page open: { call(expression), close() }.
async function openExporter() {
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'drunkin-export-'));
  // No GPU: on a CI Mac, Chrome otherwise emulates one for every canvas, about three times slower.
  // Port 0: Chrome picks a free one and writes it to its profile.
  const proc = spawn(chrome, [...(process.env.CHROME_FLAGS || '').split(' ').filter(Boolean), '--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--disable-gpu', 'about:blank'], { stdio: 'ignore' });
  const close = async () => {
    proc.kill();
    await sleep(300);
    try {
      fs.rmSync(profile, { recursive: true, force: true });
    } catch {}
  };
  try {
    const portFile = path.join(profile, 'DevToolsActivePort');
    let port = 0;
    for (let i = 0; i < 300 && !port; i++) {
      await sleep(200);
      if (fs.existsSync(portFile)) port = Number(fs.readFileSync(portFile, 'utf8').split('\n')[0]);
    }
    if (!port) throw new Error('Chrome did not start.');
    let targets;
    for (let i = 0; i < 100; i++) {
      try {
        targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
        if (targets.some((t) => t.type === 'page')) break;
      } catch {}
      await sleep(200);
    }
    const ws = new WebSocket(targets.find((t) => t.type === 'page').webSocketDebuggerUrl);
    await new Promise((r) => (ws.onopen = r));
    let id = 0;
    const pending = new Map();
    ws.onmessage = (ev) => {
      const m = JSON.parse(ev.data);
      if (m.id && pending.has(m.id)) {
        pending.get(m.id)(m);
        pending.delete(m.id);
      } else if (m.method === 'Fetch.requestPaused') {
        const u = new URL(m.params.request.url);
        const file = path.join(pageDir, decodeURIComponent(u.pathname === '/' ? '/index.html' : u.pathname));
        const ok = fs.existsSync(file) && fs.statSync(file).isFile();
        send('Fetch.fulfillRequest', {
          requestId: m.params.requestId,
          responseCode: ok ? 200 : 404,
          responseHeaders: [{ name: 'Content-Type', value: types[path.extname(file).slice(1)] || 'application/octet-stream' }],
          body: ok ? fs.readFileSync(file).toString('base64') : '',
        });
      } else if (m.method === 'Runtime.exceptionThrown') {
        console.error('[page]', m.params.exceptionDetails.exception?.description || m.params.exceptionDetails.text);
      }
    };
    function send(method, params = {}) {
      return new Promise((resolve, reject) => {
        const i = ++id;
        if (ws.readyState !== WebSocket.OPEN) return reject(new Error('Chrome closed.'));
        pending.set(i, resolve);
        ws.send(JSON.stringify({ id: i, method, params }));
      });
    }
    const call = async (expr) => {
      let timer;
      const late = new Promise((_, no) => {
        timer = setTimeout(() => no(new Error(`${expr}: no answer from Chrome in 3 minutes`)), 180_000);
      });
      const r = await Promise.race([send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true }), late]).finally(() => clearTimeout(timer));
      if (r.result?.exceptionDetails) throw new Error(`${expr}: ${r.result.exceptionDetails.exception?.description || r.result.exceptionDetails.text}`);
      return r.result.result.value;
    };
    await send('Runtime.enable');
    await send('Fetch.enable', { patterns: [{ urlPattern: 'http://export.drunkin/*' }] });
    await send('Page.navigate', { url: 'http://export.drunkin/index.html' });
    for (let i = 0; i < 300 && !(await call('!!window.drunkinExport')); i++) await sleep(200);
    console.log('exporter ready:', JSON.stringify(await call('window.drunkinExport.ready()')));
    return { call, close };
  } catch (e) {
    await close();
    throw e;
  }
}

// The last kit, if it can still be used.
const prevDir = process.env.PREV || null;
const load = (file) => (prevDir && fs.existsSync(path.join(prevDir, file)) ? JSON.parse(fs.readFileSync(path.join(prevDir, file), 'utf8')) : null);
const prev = { manifest: load('manifest.json'), prints: load('fingerprints.json')?.expressions || {} };
const artOf = (e) => [e.label, e.band, e.tag, e.cap, e.bottle2dEmpty, e.bottle2dFull, ...Object.values(e.batches || {}).flatMap((b) => [b.label, b.band])].filter(Boolean);

const workers = Math.max(1, Number(process.env.WORKERS) || Math.min(4, os.availableParallelism()));
const exporters = [];
try {
  const opened = await Promise.allSettled(Array.from({ length: workers }, openExporter));
  for (const o of opened) if (o.status === 'fulfilled') exporters.push(o.value);
  const failed = opened.find((o) => o.status === 'rejected');
  if (failed) throw failed.reason;

  const manifest = { version: 1, shapes: {}, expressions: {} };
  for (const key of await exporters[0].call('window.drunkinExport.shapes()')) {
    const s = await exporters[0].call(`window.drunkinExport.shape(${JSON.stringify(key)})`);
    const meshes = {};
    for (const [part, m] of Object.entries(s.meshes)) {
      if (!m) continue;
      meshes[part] = writeMesh(m);
    }
    manifest.shapes[key] = { ...s, meshes };
  }
  // Each Chrome takes the next few bottles off the list (neighbours share a brand's art, loaded once per
  // Chrome); the manifest keeps the catalog's order.
  const TAKE = 8;
  const all = await exporters[0].call('window.drunkinExport.expressions()');
  const done = new Map();
  // The same Chrome draws the same bytes; another one may not.
  const tool = [execFileSync(chrome, ['--version'], { encoding: 'utf8' }).trim(), sha(fs.readFileSync(path.join(import.meta.dirname, 'export.js'))), sha(fs.readFileSync(import.meta.filename))].join(' ');
  const print = fingerprinter(webDir, tool);
  const prints = Object.fromEntries(Object.entries(await exporters[0].call('window.drunkinExport.sources()')).map(([id, src]) => [id, print(src)]));
  for (const eid of all) {
    const old = prev.manifest?.expressions[eid];
    if (!old || prev.prints[eid] !== prints[eid]) continue;
    const files = artOf(old);
    if (!files.every((f) => fs.existsSync(path.join(prevDir, 'art', f)))) continue;
    for (const f of files) fs.copyFileSync(path.join(prevDir, 'art', f), path.join(outDir, 'art', f));
    done.set(eid, old);
  }
  const eids = all.filter((eid) => !done.has(eid));
  const kept = done.size;
  console.log(`${eids.length} bottles to draw, ${kept} unchanged${eids.length && eids.length <= 40 ? `: ${eids.join(', ')}` : ''}`);
  let next = 0;
  async function work({ call }) {
    while (next < eids.length) {
      const mine = eids.slice(next, next + TAKE);
      next += mine.length;
      for (const eid of mine) await exportBottle(call, eid);
    }
  }
  async function exportBottle(call, eid) {
    const e = await call(`window.drunkinExport.expression(${JSON.stringify(eid)})`);
    const out = { ...e };
    for (const part of ['label', 'band', 'tag', 'cap']) {
      if (!e[part]) {
        out[part] = null;
        continue;
      }
      out[part] = put('art', 'webp', Buffer.from(e[part], 'base64'));
    }
    if (e.batches) {
      out.batches = {};
      for (const [batch, art] of Object.entries(e.batches)) {
        const files = {};
        for (const part of ['label', 'band']) {
          if (!art[part]) continue;
          files[part] = put('art', 'webp', Buffer.from(art[part], 'base64'));
        }
        out.batches[batch] = files;
      }
    }
    const two = await call(`window.drunkinExport.bottle2d(${JSON.stringify(eid)})`);
    for (const k of ['empty', 'full']) {
      if (!two?.[k]) continue;
      out[`bottle2d${k === 'empty' ? 'Empty' : 'Full'}`] = put('art', 'webp', Buffer.from(two[k], 'base64'));
    }
    done.set(eid, out);
    if ((done.size - kept) % 50 === 0) console.log(`${done.size - kept} of ${eids.length} bottles, ${Math.round(performance.now() / 1000)} s`);
  }
  await Promise.all(exporters.map(work));
  for (const eid of all) manifest.expressions[eid] = done.get(eid);
  fs.writeFileSync(path.join(outDir, 'manifest.json'), JSON.stringify(manifest));
  fs.writeFileSync(path.join(outDir, 'fingerprints.json'), JSON.stringify({ expressions: prints }));
  console.log(`exported ${Object.keys(manifest.shapes).length} shapes, ${done.size} expressions (${eids.length} drawn) with ${exporters.length} Chromes`);
} finally {
  await Promise.all(exporters.map((x) => x.close()));
}
