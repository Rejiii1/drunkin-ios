// Drives the exporter page in headless Chrome (DevTools protocol, files
// served from disk, no web server) and writes the native renderer's assets:
//   <out>/manifest.json
//   <out>/meshes/<shape>-<part>.bin   u32 vertexCount, u32 indexCount,
//                                      f32 positions[3n], f32 normals[3n], f32 uvs[2n], u32 indices[m]
//   <out>/art/<expression>-<label|band|tag|cap>.webp
// Several Chromes share the bottles, one per CPU core: painting is single-threaded in each.
// node run.mjs <exporter-page-dir> <out-dir>   (CHROME=path to override the browser, WORKERS=n how many)
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const [pageDir, outDir] = process.argv.slice(2);
const chrome =
  process.env.CHROME ||
  ['/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', 'C:/Program Files/Google/Chrome/Application/chrome.exe', '/usr/bin/google-chrome'].find((p) => fs.existsSync(p));
if (!chrome) throw new Error('No Chrome found; set CHROME.');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const types = { html: 'text/html', js: 'text/javascript', css: 'text/css', json: 'application/json', webp: 'image/webp', png: 'image/png', jpg: 'image/jpeg', woff2: 'font/woff2', woff: 'font/woff', svg: 'image/svg+xml' };

fs.rmSync(outDir, { recursive: true, force: true });
fs.mkdirSync(path.join(outDir, 'meshes'), { recursive: true });
fs.mkdirSync(path.join(outDir, 'art', 'batch'), { recursive: true });

function writeMesh(file, m) {
  const p = Buffer.from(m.position, 'base64');
  const n = Buffer.from(m.normal, 'base64');
  const t = Buffer.from(m.uv, 'base64');
  const i = m.index ? Buffer.from(m.index, 'base64') : Buffer.alloc(0);
  const head = Buffer.alloc(8);
  head.writeUInt32LE(m.count, 0);
  head.writeUInt32LE(i.length / 4, 4);
  fs.writeFileSync(path.join(outDir, 'meshes', file), Buffer.concat([head, p, n, t, i]));
}

// One headless Chrome with the exporter page open: { call(expression), close() }.
async function openExporter() {
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'drunkin-export-'));
  // Port 0: Chrome picks a free one and writes it to its profile.
  const proc = spawn(chrome, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${profile}`, '--enable-unsafe-swiftshader', '--use-angle=swiftshader', ...(process.env.FLAGS || '').split(' ').filter(Boolean), 'about:blank'], { stdio: 'ignore' });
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
      const file = `${key}-${part}.bin`;
      writeMesh(file, m);
      meshes[part] = file;
    }
    manifest.shapes[key] = { ...s, meshes };
  }
  // Each Chrome takes the next few bottles off the list (neighbours share a brand's art, loaded once per
  // Chrome); the manifest keeps the catalog's order.
  const TAKE = 8;
  const eids = await exporters[0].call('window.drunkinExport.expressions()').then((l) => l.slice(0, Number(process.env.LIMIT) || undefined));
  const done = new Map();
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
      const file = `${eid}-${part}.webp`;
      fs.writeFileSync(path.join(outDir, 'art', file), Buffer.from(e[part], 'base64'));
      out[part] = file;
    }
    if (e.batches) {
      out.batches = {};
      for (const [batch, art] of Object.entries(e.batches)) {
        const files = {};
        for (const part of ['label', 'band']) {
          if (!art[part]) continue;
          // Its own folder: stagg-24A-label.webp would be stagg-24a-label.webp (the 24A batch's own
          // expression) on a case-insensitive disk, and one would overwrite the other.
          files[part] = `batch/${eid}-${batch}-${part}.webp`;
          fs.writeFileSync(path.join(outDir, 'art', files[part]), Buffer.from(art[part], 'base64'));
        }
        out.batches[batch] = files;
      }
    }
    const two = await call(`window.drunkinExport.bottle2d(${JSON.stringify(eid)})`);
    for (const k of ['empty', 'full']) {
      if (!two?.[k]) continue;
      const file = `${eid}-2d-${k}.webp`;
      fs.writeFileSync(path.join(outDir, 'art', file), Buffer.from(two[k], 'base64'));
      out[`bottle2d${k === 'empty' ? 'Empty' : 'Full'}`] = file;
    }
    done.set(eid, out);
    if (done.size % 50 === 0) console.log(`${done.size} of ${eids.length} bottles, ${Math.round(performance.now() / 1000)} s`);
  }
  await Promise.all(exporters.map(work));
  for (const eid of eids) manifest.expressions[eid] = done.get(eid);
  fs.writeFileSync(path.join(outDir, 'manifest.json'), JSON.stringify(manifest));
  console.log(`exported ${Object.keys(manifest.shapes).length} shapes, ${done.size} expressions with ${exporters.length} Chromes`);
} finally {
  await Promise.all(exporters.map((x) => x.close()));
}
