// better-sqlite3's synchronous API over sql.js (SQLite compiled to wasm), so
// the web app's server code runs unchanged inside the iOS app. The SQL module
// and the saved database bytes are prepared by boot.js before any server
// module is imported (sql.js only initialises asynchronously).
const norm = (v) => (v === undefined ? null : typeof v === 'boolean' ? (v ? 1 : 0) : v);
const args = (a) => (a.length === 1 && Array.isArray(a[0]) ? a[0] : a).map(norm);

let writes = 0;
export const writeCount = () => writes;

class Statement {
  constructor(db, sql) {
    this.db = db;
    this.sql = sql;
    this.reader = /^\s*(select|pragma|with|values|explain)\b/i.test(sql) || /\breturning\b/i.test(sql);
  }
  rows(a) {
    const st = this.db.raw.prepare(this.sql);
    try {
      st.bind(args(a));
      const out = [];
      while (st.step()) out.push(st.getAsObject());
      return out;
    } finally {
      st.free();
    }
  }
  run(...a) {
    const st = this.db.raw.prepare(this.sql);
    try {
      st.bind(args(a));
      while (st.step()) {
        /* drain */
      }
    } finally {
      st.free();
    }
    writes++;
    const changes = this.db.raw.getRowsModified();
    const id = this.db.raw.exec('SELECT last_insert_rowid() AS id')[0]?.values[0][0] ?? 0;
    return { changes, lastInsertRowid: id };
  }
  get(...a) {
    return this.rows(a)[0];
  }
  all(...a) {
    return this.rows(a);
  }
  iterate(...a) {
    return this.rows(a)[Symbol.iterator]();
  }
}

export default class Database {
  constructor(_path, opts = {}) {
    const SQL = globalThis.__drunkinSQL;
    if (!SQL) throw new Error('sql.js is not ready');
    this.readonly = !!opts.readonly;
    // One database per page: every `new Database()` (db.js, queue.js) shares it.
    if (!globalThis.__drunkinDB) {
      const bytes = globalThis.__drunkinDBBytes;
      globalThis.__drunkinDB = bytes ? new SQL.Database(bytes) : new SQL.Database();
    }
    this.raw = globalThis.__drunkinDB;
    this.depth = 0;
  }
  prepare(sql) {
    return new Statement(this, sql);
  }
  exec(sql) {
    this.raw.exec(sql);
    writes++;
    return this;
  }
  pragma(text, opts = {}) {
    // WAL and fsync settings mean nothing in memory.
    if (/^\s*(journal_mode|synchronous|wal_checkpoint)/i.test(text)) return opts.simple ? null : [];
    const res = this.raw.exec(`PRAGMA ${text}`);
    if (!res.length) return opts.simple ? undefined : [];
    const { columns, values } = res[0];
    if (opts.simple) return values[0]?.[0];
    return values.map((r) => Object.fromEntries(columns.map((c, i) => [c, r[i]])));
  }
  transaction(fn) {
    return (...a) => {
      const sp = `sp${this.depth}`;
      this.raw.exec(this.depth ? `SAVEPOINT ${sp}` : 'BEGIN');
      this.depth++;
      try {
        const out = fn(...a);
        this.depth--;
        this.raw.exec(this.depth ? `RELEASE ${sp}` : 'COMMIT');
        writes++;
        return out;
      } catch (e) {
        this.depth--;
        this.raw.exec(this.depth ? `ROLLBACK TO ${sp}; RELEASE ${sp}` : 'ROLLBACK');
        throw e;
      }
    };
  }
  close() {}
}
