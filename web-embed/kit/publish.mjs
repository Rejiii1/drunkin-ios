// Publishes a kit to the app's public iCloud database, where every phone picks it up without an app
// update. Packs already there are left alone; the index goes last, so a phone never sees one whose
// packs aren't up yet.
// node publish.mjs <kit>
//   CLOUDKIT_CONTAINER      iCloud.<prefix>.drunkin
//   CLOUDKIT_KEY_ID         a server-to-server key (CloudKit Console, see docs/RELEASING.md)
//   CLOUDKIT_PRIVATE_KEY    its private key (PEM)
//   CLOUDKIT_ENV            production (default) or development
import crypto from 'node:crypto';
import { FORMAT, readKit } from './packs.mjs';

const TYPE = 'BottleFile';
const { CLOUDKIT_CONTAINER: container, CLOUDKIT_KEY_ID: keyID, CLOUDKIT_PRIVATE_KEY: pem, CLOUDKIT_ENV: env = 'production', CLOUDKIT_HOST: host = 'https://api.apple-cloudkit.com' } = process.env;
if (!container || !keyID || !pem) throw new Error('Set CLOUDKIT_CONTAINER, CLOUDKIT_KEY_ID and CLOUDKIT_PRIVATE_KEY.');
const key = crypto.createPrivateKey(pem);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Up to six tries: iCloud asks callers to slow down (429, 503) as a matter of course.
async function retrying(what, once) {
  for (let i = 0; ; i++) {
    let wait = 2 ** i;
    try {
      const res = await once();
      const text = await res.text();
      if (res.ok) return JSON.parse(text);
      const error = new Error(`${what}: HTTP ${res.status} ${text.slice(0, 500)}`);
      if (res.status !== 429 && res.status < 500) throw Object.assign(error, { final: true });
      wait = Math.max(wait, Number(res.headers.get('retry-after')) || 0);
      throw error;
    } catch (e) {
      if (e.final || i >= 5) throw e;
      await sleep(Math.min(wait, 60) * 1000);
    }
  }
}

function call(route, body) {
  const url = `/database/1/${container}/${env}/public/${route}`;
  const text = JSON.stringify(body);
  return retrying(route, () => {
    // Signed again for each try: a signature is good for ten minutes.
    const date = new Date().toISOString().replace(/\.\d+Z$/, 'Z');
    const digest = crypto.createHash('sha256').update(text).digest('base64');
    const signature = crypto.sign('sha256', Buffer.from(`${date}:${digest}:${url}`), key).toString('base64');
    return fetch(host + url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Apple-CloudKit-Request-KeyID': keyID, 'X-Apple-CloudKit-Request-ISO8601Date': date, 'X-Apple-CloudKit-Request-SignatureV1': signature },
      body: text,
    });
  });
}

function check(records, what) {
  const bad = records.filter((r) => r.serverErrorCode);
  if (bad.length) throw new Error(`${what}: ${bad.slice(0, 3).map((r) => `${r.recordName} ${r.serverErrorCode} ${r.reason || ''}`).join('; ')}`);
  return records;
}

// Uploads files and saves a record for each: [{ name, data, fields }].
async function save(items) {
  const { tokens } = await call('assets/upload', { tokens: items.map((i) => ({ recordType: TYPE, recordName: i.name, fieldName: 'data' })) });
  const operations = await Promise.all(
    items.map(async (item) => {
      const token = tokens.find((t) => t.recordName === item.name);
      if (!token) throw new Error(`${item.name}: no upload address`);
      const { singleFile } = await retrying(`uploading ${item.name}`, () => fetch(token.url, { method: 'POST', body: item.data }));
      const fields = Object.fromEntries(Object.entries({ ...item.fields, data: singleFile }).map(([k, value]) => [k, { value }]));
      return { operationType: 'forceReplace', record: { recordType: TYPE, recordName: item.name, fields } };
    })
  );
  check((await call('records/modify', { operations })).records, 'saving');
}

const batches = (list, n) => Array.from({ length: Math.ceil(list.length / n) }, (_, i) => list.slice(i * n, i * n + n));

const kit = readKit(process.argv[2]);
const current = `current-v${FORMAT}`;
const lookup = async (names) => (await call('records/lookup', { records: names.map((recordName) => ({ recordName })), desiredKeys: ['made', 'hash'] })).records;
const found = (r) => {
  if (r.serverErrorCode && r.serverErrorCode !== 'NOT_FOUND') check([r], 'looking up');
  return !r.serverErrorCode;
};

const live = (await lookup([current])).filter(found)[0]?.fields;
if (live?.hash?.value === kit.hash) {
  console.log('phones already have this kit');
} else if (live?.made?.value > kit.made) {
  throw new Error(`a newer kit is already published (${new Date(live.made.value * 1000).toISOString()})`);
} else {
  const ids = Object.keys(kit.packs);
  const there = new Set();
  for (const some of batches(ids, 100)) for (const r of await lookup(some.map((id) => `pack-${id}`))) if (found(r)) there.add(r.recordName);
  const missing = ids.filter((id) => !there.has(`pack-${id}`));
  let bytes = 0;
  for (const some of batches(missing, 10)) {
    const items = some.map((id) => ({ name: `pack-${id}`, data: kit.pack(id), fields: {} }));
    await save(items);
    bytes += items.reduce((n, i) => n + i.data.length, 0);
  }
  await save([{ name: current, data: kit.index, fields: { hash: kit.hash, made: kit.made } }]);
  console.log(`published: ${missing.length} of ${ids.length} packs were new (${(bytes / 1e6).toFixed(1)} MB), index ${(kit.index.length / 1e3).toFixed(0)} kB`);
}
