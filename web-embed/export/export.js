// Runs the web app's own bottle code (shared/shapes.js, src/three/parts.js,
// src/lib/labelArt.js) in headless Chrome at build time and hands every
// bottle's meshes and label art to run.mjs, which writes them for the native
// renderer. Nothing here ships in the app; only its output does.
import { SHAPE_KEYS, shapeOf, totalH, maxR, fillHeight, tagKind } from '../../shared/shapes.js';
import { liquidColor } from '../../shared/flavor.js';
import { glassGeometry, innerGeometry, labelGeometry, bandGeometry, tagGeometry, capGeometry, labelAspect } from '../../src/three/parts.js';
import { labelCanvas, bandCanvas, tagCanvas, capCanvas, labelIsClear, bandIsClear, hasCapArt, primeLabels, labelSpecOf, labelFontsReady } from '../../src/lib/labelArt.js';
import { artIdle } from '../../src/lib/labelKit.js';
import { tagSpot } from '../../shared/shapes.js';
import catalog from '../../seed/catalog.json';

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
    height: totalH(def),
    maxR: maxR(def),
    fill: def.fill,
    fillHeights: Array.from({ length: 51 }, (_, i) => fillHeight(def, i / 50)),
    tint: def.tint || null,
    shelfLiquid: def.shelfLiquid || null,
    shelfLabel: def.shelfLabel || null,
    labelCenterBack: !!def.label2?.center,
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

const image = (canvas) => (canvas ? canvas.toDataURL('image/webp', 0.92).split(',')[1] : null);

const brands = new Map(catalog.brands.map((b) => [b.id, b]));
const exprs = catalog.expressions.map((e) => ({ ...e, brandId: e.brandId || e.brand }));

function expression(id) {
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
  };
}

async function ready() {
  primeLabels(exprs.map((e) => labelSpecOf(e, brands.get(e.brandId))));
  for (let i = 0; i < 600 && !labelFontsReady(); i++) await new Promise((r) => setTimeout(r, 100));
  // Paint everything once so every painter asks for its art, then wait for it.
  for (const e of exprs) {
    try {
      expression(e.id);
    } catch {
      /* painted again below */
    }
  }
  await artIdle();
  return { fonts: labelFontsReady(), shapes: SHAPE_KEYS.length, expressions: exprs.length };
}

window.drunkinExport = {
  ready,
  shapes: () => [...SHAPE_KEYS],
  expressions: () => exprs.map((e) => e.id),
  shape,
  expression,
};
