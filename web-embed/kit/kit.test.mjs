// node --test web-embed/kit/kit.test.mjs
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { after, test } from 'node:test';
import { promisify } from 'node:util';
import zlib from 'node:zlib';
import { readKit } from './packs.mjs';
import { fingerprinter, sha } from './sources.mjs';

const dirs = [];
const temp = () => dirs[dirs.push(fs.mkdtempSync(path.join(os.tmpdir(), 'kit-test-'))) - 1];
after(() => dirs.forEach((d) => fs.rmSync(d, { recursive: true, force: true })));

function write(dir, files) {
  for (const [name, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), text);
  }
  return dir;
}

function kit(labels, { made = 100 } = {}) {
  const dir = temp();
  const put = (kind, ext, text) => {
    const name = `${sha(text).slice(0, 32)}.${ext}`;
    write(dir, { [`${kind}/${name}`]: text });
    return name;
  };
  const manifest = {
    version: 1,
    shapes: { classic: { meshes: { glass: put('meshes', 'bin', 'glass'), label: put('meshes', 'bin', 'paper') } } },
    expressions: Object.fromEntries(Object.entries(labels).map(([id, text]) => [id, { id, label: put('art', 'webp', text), band: null }])),
  };
  return write(dir, {
    'manifest.json': JSON.stringify(manifest),
    'catalog.json': JSON.stringify({ expressions: Object.keys(labels) }),
    'kit.json': JSON.stringify({ format: 1, hash: sha(JSON.stringify(manifest)), made }),
  });
}

function unpack(data) {
  const raw = zlib.inflateRawSync(data);
  const out = {};
  for (let at = 0; at < raw.length; ) {
    const n = raw.readUInt32LE(at), size = raw.readUInt32LE(at + 4);
    const name = raw.subarray(at + 8, at + 8 + n).toString();
    out[name] = raw.subarray(at + 8 + n, at + 8 + n + size);
    at += 8 + n + size;
  }
  return out;
}

const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });

// iCloud's web service, as far as publishing uses it.
async function cloud(t) {
  const records = new Map();
  const uploads = new Map();
  const seen = { calls: 0, busy: 1 };
  const server = http.createServer(async (req, res) => {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const body = Buffer.concat(chunks);
    const send = (o, status = 200) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(o));
    if (req.url.startsWith('/upload/')) {
      uploads.set(req.url, body);
      return send({ singleFile: { receipt: req.url, size: body.length } });
    }
    seen.calls++;
    if (seen.busy-- > 0) return send({ serverErrorCode: 'THROTTLED' }, 429);
    const h = req.headers;
    const message = `${h['x-apple-cloudkit-request-iso8601date']}:${crypto.createHash('sha256').update(body).digest('base64')}:${req.url}`;
    if (h['x-apple-cloudkit-request-keyid'] !== 'KEY' || !crypto.verify('sha256', Buffer.from(message), publicKey, Buffer.from(h['x-apple-cloudkit-request-signaturev1'], 'base64'))) return send({ serverErrorCode: 'AUTHENTICATION_FAILED' }, 401);
    const route = req.url.replace('/database/1/iCloud.com.example.drunkin/production/public/', '');
    const { records: asked, tokens, operations } = JSON.parse(body);
    if (route === 'records/lookup') return send({ records: asked.map((r) => records.get(r.recordName) || { recordName: r.recordName, serverErrorCode: 'NOT_FOUND' }) });
    if (route === 'assets/upload') return send({ tokens: tokens.map((k) => ({ ...k, url: `http://127.0.0.1:${server.address().port}/upload/${k.recordName}/${crypto.randomUUID()}` })) });
    if (route === 'records/modify') {
      for (const o of operations) records.set(o.record.recordName, { ...o.record, data: uploads.get(o.record.fields.data.value.receipt) });
      return send({ records: operations.map((o) => o.record) });
    }
    send({}, 404);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => server.close());
  const publish = (dir, pem = privateKey.export({ type: 'pkcs8', format: 'pem' })) =>
    promisify(execFile)(process.execPath, [path.join(import.meta.dirname, 'publish.mjs'), dir], {
      env: { ...process.env, NO_PROXY: '*', CLOUDKIT_HOST: `http://127.0.0.1:${server.address().port}`, CLOUDKIT_CONTAINER: 'iCloud.com.example.drunkin', CLOUDKIT_KEY_ID: 'KEY', CLOUDKIT_PRIVATE_KEY: pem },
    });
  return { records, seen, publish };
}

test('publishes a kit, then only what changed', async (t) => {
  const { records, publish } = await cloud(t);
  const first = kit({ a: 'label a', b: 'label b' });
  assert.match((await publish(first)).stdout, /3 of 3 packs were new/);
  assert.equal(records.size, 4);

  const index = JSON.parse(zlib.inflateRawSync(records.get('current-v1').data));
  assert.equal(index.made, 100);
  for (const [id, { files, bytes }] of Object.entries(index.packs)) {
    const got = unpack(records.get(`pack-${id}`).data);
    assert.deepEqual(Object.keys(got), files);
    assert.equal(Object.values(got).reduce((n, d) => n + d.length, 0), bytes);
    for (const [name, data] of Object.entries(got)) assert.equal(sha(data).slice(0, 32), name.split('.')[0]);
  }

  assert.match((await publish(first)).stdout, /already have/);
  assert.match((await publish(kit({ a: 'label a', b: 'new b', c: 'label c' }, { made: 200 }))).stdout, /2 of 4 packs were new/);
  assert.equal(records.get('current-v1').fields.made.value, 200);
  await assert.rejects(publish(first), /newer kit is already published/);
});

test('a refused key publishes nothing', async (t) => {
  const { records, publish } = await cloud(t);
  const other = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ type: 'pkcs8', format: 'pem' });
  await assert.rejects(publish(kit({ a: 'label a' }), other), /HTTP 401/);
  assert.equal(records.size, 0);
});

test('bottles that draw the same files share a pack', () => {
  assert.equal(Object.keys(readKit(kit({ a: 'same', b: 'same' })).packs).length, 2);
});

test('a bottle is drawn again only for what it is drawn from', () => {
  const web = write(temp(), {
    'package-lock.json': '{}',
    'src/lib/labelArt.js': "import { a } from './labels/index.js';\nimport { kit } from './labelKit.js';\n",
    'src/lib/labelKit.js': 'export const kit = 1;\n',
    'src/lib/labels/index.js': "import * as one from './one.js';\n",
    'src/lib/labels/one.js': "import * as A from './one-art.js';\nimport { kit } from '../labelKit.js';\n",
    'src/lib/labels/one-art.js': "export const ART = 'one';\n",
    'src/lib/labels/two.js': 'export const styles = {};\n',
    'src/three/parts.js': "import { shapeOf } from '../../shared/shapes.js';\n",
    'src/components/BottleSvg.jsx': "import { shapeOf } from '../../shared/shapes.js';\n",
    'shared/shapes.js': "import oneShapes from './shapes/one.js';\nexport const SHAPE_DEFS = { ...BASE_DEFS, ...oneShapes };\nexport const shapeOf = 1;\n",
    'shared/flavor.js': "export const LABEL_STYLES = ['one'];\n",
  });
  const prints = () => {
    const f = fingerprinter(web, 'chrome 1');
    return [f({ data: '1', styles: ['one.js'] }), f({ data: '2', styles: ['two.js'] })];
  };
  const edit = (file, text) => {
    const [one, two] = prints();
    write(web, { [file]: text });
    const [one2, two2] = prints();
    return [one !== one2, two !== two2];
  };
  // A new brand: the lists every file keeps.
  assert.deepEqual(edit('shared/shapes.js', "import oneShapes from './shapes/one.js';\nimport newShapes from './shapes/new.js';\nexport const SHAPE_DEFS = { ...BASE_DEFS, ...oneShapes, ...newShapes };\nexport const shapeOf = 1;\n"), [false, false]);
  assert.deepEqual(edit('src/lib/labels/index.js', "import * as neu from './new.js';\n"), [false, false]);
  assert.deepEqual(edit('shared/flavor.js', "export const LABEL_STYLES = ['one', 'new'];\n"), [false, false]);
  // One brand's art.
  assert.deepEqual(edit('src/lib/labels/one-art.js', "export const ART = 'redrawn';\n"), [true, false]);
  // Code every bottle shares.
  assert.deepEqual(edit('src/lib/labelKit.js', 'export const kit = 2;\n'), [true, true]);
  assert.deepEqual(edit('shared/shapes.js', "import oneShapes from './shapes/one.js';\nexport const SHAPE_DEFS = { ...BASE_DEFS, ...oneShapes };\nexport const shapeOf = 2;\n"), [true, true]);
});
