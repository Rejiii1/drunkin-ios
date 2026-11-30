// The whole Drunkin web app, run offline inside the iOS app. Its server code
// (server/app.js and friends) runs in this page over SQLite-in-wasm, and the
// page's fetches to /api are answered here instead of over the network. The
// app keeps the database file and photos, and syncs them through iCloud.
import { Buffer } from 'buffer';
import initSqlJs from 'sql.js/dist/sql-wasm.js';
import wasmUrl from 'sql.js/dist/sql-wasm.wasm?url';

const post = (msg) => {
  try {
    window.webkit?.messageHandlers?.drunkin?.postMessage(msg);
  } catch {
    /* not inside the app */
  }
};

// The browser `buffer` package predates base64url, which the server's tokens use.
const toStr = Buffer.prototype.toString;
Buffer.prototype.toString = function (enc, ...rest) {
  if (enc === 'base64url') return toStr.call(this, 'base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return toStr.call(this, enc, ...rest);
};
const from = Buffer.from;
Buffer.from = function (v, enc, ...rest) {
  if (enc === 'base64url' && typeof v === 'string') return from.call(Buffer, v.replace(/-/g, '+').replace(/_/g, '/'), 'base64');
  return from.call(Buffer, v, enc, ...rest);
};
globalThis.Buffer = Buffer;
globalThis.process = globalThis.process || {
  env: { DB_PATH: '/data/drunkin.sqlite', UPLOAD_PATH: '/data/uploads', COOKIE_SECURE: 'false', SESSION_SECRET: 'local', OWNER_NAME: 'Me' },
  on() {},
  exit() {},
};

const nativeFetch = window.fetch.bind(window);

async function start() {
  globalThis.__drunkinSQL = await initSqlJs({ locateFile: () => wasmUrl });
  try {
    const r = await nativeFetch('/__native/db.sqlite', { cache: 'no-store' });
    if (r.ok) {
      const b = new Uint8Array(await r.arrayBuffer());
      if (b.length) globalThis.__drunkinDBBytes = b;
    }
  } catch {
    /* first run */
  }
  try {
    globalThis.__drunkinPhotos = new Set(await (await nativeFetch('/__native/photos.json', { cache: 'no-store' })).json());
  } catch {
    globalThis.__drunkinPhotos = new Set();
  }

  const { seed } = await import('../../server/seed.js');
  seed();
  const { createApp } = await import('../../server/app.js');
  const app = createApp();

  // Save the database to the app shortly after each change.
  let timer = null;
  const saveNow = () => {
    clearTimeout(timer);
    timer = null;
    post({ type: 'saveDB', b64: Buffer.from(globalThis.__drunkinDB.export()).toString('base64') });
  };
  const save = () => {
    clearTimeout(timer);
    timer = setTimeout(saveNow, 600);
  };
  window.drunkinSaveNow = saveNow;
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden' && timer) saveNow();
  });

  window.fetch = async (input, init = {}) => {
    const url = new URL(typeof input === 'string' ? input : input.url, location.href);
    if (url.origin !== location.origin || !url.pathname.startsWith('/api/')) return nativeFetch(input, init);
    const method = (init.method || (typeof input !== 'string' && input.method) || 'GET').toUpperCase();
    let body = init.body;
    if (typeof body === 'string') {
      try {
        body = JSON.parse(body);
      } catch {
        /* leave as text */
      }
    } else if (body instanceof Blob) body = Buffer.from(await body.arrayBuffer());
    else if (body instanceof ArrayBuffer || ArrayBuffer.isView(body)) body = Buffer.from(body);
    const headers = {};
    new Headers(init.headers || {}).forEach((v, k) => (headers[k] = v));
    const req = { method, path: url.pathname, url: url.pathname + url.search, query: Object.fromEntries(url.searchParams), params: {}, headers, body: body ?? {}, ip: 'local', cookies: {} };
    const out = await app.handle(req);
    if (method !== 'GET' && method !== 'HEAD') save();
    const noBody = out.status === 204 || out.status === 304;
    const payload = noBody ? null : typeof out.body === 'string' ? out.body : new Uint8Array(out.body);
    return new Response(payload, { status: out.status, headers: out.headers });
  };

  post({ type: 'ready' });
  await import('../../src/main.jsx');
}

start().catch((e) => {
  post({ type: 'error', message: String((e && e.stack) || e) });
  const pre = document.createElement('pre');
  pre.style.cssText = 'color:#f4ede4;padding:24px;white-space:pre-wrap';
  pre.textContent = String((e && e.stack) || e);
  document.body.appendChild(pre);
});
