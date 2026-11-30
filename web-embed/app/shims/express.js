// Just enough of Express for server/app.js: use/get/post/put/patch/delete
// with :params, middleware chains, error handlers, and req/res objects that
// collect a response instead of writing to a socket. `handle()` runs one
// request in the page and resolves with { status, headers, body }.
const compile = (path) => {
  if (path === '*') return { re: /^.*$/, keys: [] };
  const keys = [];
  const src = path.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\/:([A-Za-z0-9_]+)/g, (_, k) => (keys.push(k), '/([^/]+)'));
  return { re: new RegExp(`^${src}/?$`), keys };
};

function makeRes(resolve) {
  const res = {
    statusCode: 200,
    headers: {},
    headersSent: false,
    setHeader(k, v) {
      this.headers[k.toLowerCase()] = String(v);
      return this;
    },
    getHeader(k) {
      return this.headers[k.toLowerCase()];
    },
    status(c) {
      this.statusCode = c;
      return this;
    },
    type(t) {
      return this.setHeader('content-type', t.includes('/') ? t : t.replace(/^\./, '') === 'json' ? 'application/json' : `text/${t.replace(/^\./, '')}`);
    },
    json(body) {
      this.setHeader('content-type', 'application/json; charset=utf-8');
      return this.send(JSON.stringify(body));
    },
    send(body) {
      if (this.headersSent) return this;
      this.headersSent = true;
      resolve({ status: this.statusCode, headers: this.headers, body: body ?? '' });
      return this;
    },
    end(body) {
      return this.send(body ?? '');
    },
    sendFile(file, opts, cb) {
      const fs = globalThis.__drunkinFS;
      const data = fs?.readFileSync?.(file);
      if (data == null) {
        const err = Object.assign(new Error('not found'), { status: 404 });
        if (typeof opts === 'function') return opts(err);
        if (cb) return cb(err);
        return this.status(404).end();
      }
      return this.send(data);
    },
    cookie() {
      return this;
    },
    clearCookie() {
      return this;
    },
  };
  return res;
}

export default function express() {
  const stack = [];
  const add = (method, path, handlers) => {
    for (const h of handlers.flat()) stack.push({ method, path, h, ...(path ? compile(path) : {}) });
  };
  const app = {
    disable() {},
    set() {},
    use(a, ...rest) {
      if (typeof a === 'string') for (const h of rest.flat()) stack.push({ method: null, prefix: a, h });
      else for (const h of [a, ...rest].flat()) stack.push({ method: null, h });
      return app;
    },
    listen() {
      return { close() {} };
    },
    handle(req) {
      return new Promise((resolve) => {
        const res = makeRes(resolve);
        let i = 0;
        const next = (err) => {
          while (i < stack.length) {
            const l = stack[i++];
            if (l.method && l.method !== req.method && !(l.method === 'GET' && req.method === 'HEAD')) continue;
            if (l.prefix != null) {
              if (!(req.path === l.prefix || req.path.startsWith(l.prefix + '/'))) continue;
            } else if (l.path != null) {
              const m = l.re.exec(req.path);
              if (!m) continue;
              req.params = Object.fromEntries(l.keys.map((k, j) => [k, decodeURIComponent(m[j + 1])]));
            }
            const isErr = l.h.length === 4;
            if (err ? !isErr : isErr) continue;
            try {
              const out = err ? l.h(err, req, res, next) : l.h(req, res, next);
              if (out && typeof out.catch === 'function') out.catch(next);
            } catch (e) {
              next(e);
            }
            return;
          }
          if (!res.headersSent) res.status(err ? err.status || 500 : 404).json({ error: err ? err.message : 'Not found.' });
        };
        next();
      });
    },
  };
  for (const m of ['get', 'post', 'put', 'patch', 'delete']) app[m] = (path, ...h) => (add(m.toUpperCase(), path, h), app);
  return app;
}
express.json = () => (_req, _res, next) => next();
express.static = () => (_req, _res, next) => next();
express.raw = () => (_req, _res, next) => next();
