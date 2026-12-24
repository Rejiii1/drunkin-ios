// Runs the web app's own bottle code (shared/shapes.js, src/three/parts.js,
// src/lib/labelArt.js) in headless Chrome at build time and hands every
// bottle's meshes and label art to run.mjs, which writes them for the native
// renderer. Nothing here ships in the app; only its output does.
import { SHAPE_KEYS, shapeOf, totalH, maxR, fillHeight, tagKind } from '../../shared/shapes.js';
import { liquidColor } from '../../shared/flavor.js';
import { glassGeometry, innerGeometry, labelGeometry, bandGeometry, tagGeometry, capGeometry, labelAspect } from '../../src/three/parts.js';
import { labelCanvas, bandCanvas, tagCanvas, capCanvas, labelIsClear, bandIsClear, hasCapArt, labelSpecOf, labelFontsReady } from '../../src/lib/labelArt.js';
import { artIdle, artMisses } from '../../src/lib/labelKit.js';
import { tagSpot } from '../../shared/shapes.js';
import catalog from '../../seed/catalog.json';
import { createElement } from 'react';
import { createRoot } from 'react-dom/client';
import BottleSvg, { bottlePropsFromEntry } from '../../src/components/BottleSvg.jsx';

const b64 = (typed) => {
  const bytes = new Uint8Array(typed.buffer, typed.byteOffset, typed.byteLength);
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(s);
};

// position/normal/uv as float32, index as uint32 (null when not indexed).
function mesh(g) {
  if (!g) return null;
  if (!g.getAttribute('normal')) g.computeVertexNormals();
  const pos = g.getAttribute('position');
  const nor = g.getAttribute('normal');
  const uv = g.getAttribute('uv');
  const n = pos.count;
  const p = new Float32Array(n * 3);
  const q = new Float32Array(n * 3);
  const t = new Float32Array(n * 2);
  for (let i = 0; i < n; i++) {
    p.set([pos.getX(i), pos.getY(i), pos.getZ(i)], i * 3);
    q.set([nor.getX(i), nor.getY(i), nor.getZ(i)], i * 3);
    if (uv) t.set([uv.getX(i), uv.getY(i)], i * 2);
  }
  const idx = g.getIndex();
  return { count: n, position: b64(p), normal: b64(q), uv: b64(t), index: idx ? b64(Uint32Array.from(idx.array)) : null };
}

function shape(key) {
  const def = shapeOf(key);
  const cap = capGeometry(key);
  const tags = {};
  for (const kind of ['card', 'cask']) {
    try {
      tags[kind] = mesh(tagGeometry(key, kind));
    } catch {
      /* no tag spot */
    }
  }
  return {
    key,
    // The whole preset, for the room compiler: an app built before this shape existed lays out
    // the shelf with it (scene/scene.jsx). Opaque text to the app.
    layout: JSON.stringify(def),
    height: totalH(def),
    maxR: maxR(def),
    fill: def.fill,
    fillHeights: Array.from({ length: 51 }, (_, i) => fillHeight(def, i / 50)),
    tint: def.tint || null,
    shelfLiquid: def.shelfLiquid || null,
    shelfLabel: def.shelfLabel || null,
    labelCenterBack: !!def.label2?.center,
    labelDarkBack: !!def.label2?.dark,
    cap: { kind: def.cap.kind, glass: !!def.cap.glass, figureColor: def.cap.figure?.color || null },
    labelAspect: labelAspect(key),
    bandAspect: def.label2 ? labelAspect(key, 'label2') : null,
    meshes: {
      glass: mesh(glassGeometry(key)),
      inner: mesh(innerGeometry(key)),
      label: mesh(labelGeometry(key)),
      band: mesh(bandGeometry(key)),
      tagCard: tags.card || null,
      tagCask: tags.cask || null,
      cap: mesh(cap.main),
      cork: mesh(cap.cork),
      collar: mesh(cap.collar),
      figure: mesh(cap.figure),
    },
  };
}

// A brand display that stands one bottle of each batch (derive.js eachBottle) labels each with its
// batch: those bottles get their label and band painted for every batch they might carry. A batch
// in the catalog as its own expression (stagg-24a) already wears its own batch.
const BATCH_SHAPES = new Set(['stagg']);
const BATCH_EXPRESSIONS = new Set(['stagg']);
const BATCH_KEYS = [22, 23, 24, 25, 26, 27].flatMap((y) => [...'ABCDEF'].map((l) => `${y}${l}`));

// A dry run (dry = true) paints without encoding.
let dry = false;
const image = (canvas) => (!canvas ? null : dry ? '' : canvas.toDataURL('image/webp', 0.92).split(',')[1]);

const brands = new Map(catalog.brands.map((b) => [b.id, b]));
const exprs = catalog.expressions.map((e) => ({ ...e, brandId: e.brandId || e.brand }));

function paint(id) {
  const e = exprs.find((x) => x.id === id);
  const brand = brands.get(e.brandId);
  const key = e.shape || 'classic';
  const def = shapeOf(key);
  const spec = labelSpecOf(e, brand);
  const L = spec.label;
  const capColor = e.cap || brand?.cap || (def.cap.kind === 'foil' ? L.accent : null);
  const capArt = ['foil', 'screw', 'stopper'].includes(def.cap.kind) && hasCapArt(L);
  const tk = tagKind(e.name);
  let tag = null;
  if (L.tag) {
    const t = tagSpot(def, tk);
    tag = image(tagCanvas(spec, t.w / t.h, false).canvas);
  }
  return {
    id,
    shape: key,
    liquid: liquidColor(e),
    labelClear: labelIsClear(L),
    bandClear: bandIsClear(L),
    capColor: capColor || null,
    collarColor: L.collar || '#141210',
    tagKind: L.tag ? tk : null,
    label: image(labelCanvas(spec, labelAspect(key), false).canvas),
    band: def.label2 ? image(bandCanvas(spec, labelAspect(key, 'label2'), false).canvas) : null,
    tag,
    cap: capArt ? image(capCanvas(spec, false).canvas) : null,
    batches: BATCH_SHAPES.has(key) && BATCH_EXPRESSIONS.has(id)
      ? Object.fromEntries(
          BATCH_KEYS.map((batch) => {
            const s = { ...spec, batch };
            return [batch, { label: image(labelCanvas(s, labelAspect(key), false).canvas), band: def.label2 ? image(bandCanvas(s, labelAspect(key, 'label2'), false).canvas) : null }];
          })
        )
      : null,
  };
}

// Painters load their art the first time they ask for it: paint dry until none is missing, then for real.
async function expression(id) {
  for (let i = 0; i < 10; i++) {
    const before = artMisses();
    dry = true;
    try {
      paint(id);
    } finally {
      dry = false;
    }
    if (artMisses() === before) return paint(id);
    await artIdle();
  }
  throw new Error(`${id}: its art never finished loading`);
}

async function ready() {
  for (let i = 0; i < 600 && !labelFontsReady(); i++) await new Promise((r) => setTimeout(r, 100));
  return { fonts: labelFontsReady(), shapes: SHAPE_KEYS.length, expressions: exprs.length };
}

// --- 2D bottles (BottleSvg, the web app's list/grid/pour-sheet bottle) -----------
// Two renders per whiskey: no liquid, and full. The app shows any fill level by
// drawing the full one clipped at the level over the empty one.
const SVG_VARS = { '--glass-body': 'rgba(255,240,220,0.07)', '--glass-edge': 'rgba(255,255,255,0.3)', '--glass-tint': '#ffffff' };
const host = document.createElement('div');
host.style.cssText = 'position:fixed;left:0;top:0;width:200px;height:320px;';
document.body.appendChild(host);
const root2d = createRoot(host);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

let render2d = 0;
async function bottle2d(id, full) {
  const e = exprs.find((x) => x.id === id);
  const brand = brands.get(e.brandId);
  const def = shapeOf(e.shape || 'classic');
  const entry = { expr: e, brand };
  const props = bottlePropsFromEntry(entry, { status: full ? 'sealed' : 'open', fill: full ? 1 : 0 });
  props.photo = null;
  // The class marks this render, so a slow machine can't hand back the bottle drawn before it.
  const mark = `r${++render2d}`;
  root2d.render(createElement(BottleSvg, { ...props, className: mark, style: { width: 200, height: 320 } }));
  const want = def.label2 && !def.label2.dark ? 2 : 1;
  // The label and the neck band are each one blob: URL, however many slices show it.
  let arts = 0;
  for (let i = 0; i < 1000 && arts < want; i++) {
    await sleep(10);
    const images = [...host.querySelectorAll(`svg.${mark} image`)];
    arts = new Set(images.map((el) => el.getAttribute('href')).filter((h) => h?.startsWith('blob:'))).size;
  }
  if (arts < want) throw new Error(`${id}: only ${arts} of ${want} pieces of art were painted`);
  await artIdle();
  await sleep(30);
  const svg = host.querySelector('svg');
  if (!svg) return null;
  let xml = new XMLSerializer().serializeToString(svg);
  for (const [k, v] of Object.entries(SVG_VARS)) xml = xml.split(`var(${k})`).join(v);
  // Label art comes as blob: URLs, which an SVG drawn as an image can't load: inline them.
  for (const url of new Set(xml.match(/blob:[^"']+/g) || [])) {
    // Downscaled first: the 2D bottle is small, and band art repeats in many slices.
    const im = new Image();
    im.src = url;
    await im.decode();
    const k = Math.min(1, 512 / Math.max(im.width, im.height));
    const cv = document.createElement('canvas');
    cv.width = Math.max(1, Math.round(im.width * k));
    cv.height = Math.max(1, Math.round(im.height * k));
    cv.getContext('2d').drawImage(im, 0, 0, cv.width, cv.height);
    xml = xml.split(url).join(cv.toDataURL('image/webp', 0.85));
  }
  xml = xml.replace('<svg ', '<svg width="300" height="480" ');
  const img = new Image();
  img.src = `data:image/svg+xml;base64,${btoa(unescape(encodeURIComponent(xml)))}`;
  await img.decode();
  const c = document.createElement('canvas');
  c.width = 300;
  c.height = 480;
  c.getContext('2d').drawImage(img, 0, 0, 300, 480);
  return c.toDataURL('image/webp', 0.9).split(',')[1];
}

// --- What each bottle is drawn from, so run.mjs can tell which ones have to be drawn again -----
const modules = import.meta.glob(['../../src/lib/labels/*.js', '!../../src/lib/labels/*-art.js', '!../../src/lib/labels/index.js'], { eager: true });
const styleFiles = {};
for (const [file, m] of Object.entries(modules)) {
  const keys = [m.styles, m.bands, m.caps, m.tags].flatMap((o) => Object.keys(o || {}));
  for (const k of new Set([...keys, ...(m.clear || []), ...(m.clearBands || []), ...(m.bigLabels || []), ...(m.bigBands || [])])) {
    (styleFiles[k] ||= []).push(file.split('/').pop());
  }
}

/** { id: { data, styles } }: the catalog entries a bottle is drawn from, and its brand's painter files. */
function sources() {
  return Object.fromEntries(
    exprs.map((e) => {
      const brand = brands.get(e.brandId);
      const shape = e.shape || 'classic';
      const spec = labelSpecOf(e, brand);
      return [e.id, { data: JSON.stringify([e, brand, shapeOf(shape)]), styles: styleFiles[spec.label?.style] || [] }];
    })
  );
}

window.drunkinExport = {
  sources,
  bottle2d: async (id) => ({ empty: await bottle2d(id, false), full: await bottle2d(id, true) }),
  ready,
  shapes: () => [...SHAPE_KEYS],
  expressions: () => exprs.map((e) => e.id),
  shape,
  expression,
};
