// The back bar's room, built by the web app's own code and handed to the
// native renderer. This page runs hidden in the app: it lays out the shelf
// (BackBar.jsx layout), builds the cabinet, showcases, nameplates and decor
// (Room.jsx, Showcase.jsx, Decor.jsx) into a three.js scene once, and
// serialises its meshes, materials, textures and lights. It never draws a
// frame; the app draws everything with RealityKit, bottles included.
import { Suspense, useEffect } from 'react';
import { createRoot, _roots, extend } from '@react-three/fiber';
import * as THREE from 'three';
import '../../src/index.css';
import { shelf, indexData, splitPours, arrange, showcases, stackShowcases } from '../../shared/derive.js';
import { SHAPE_DEFS, shapeOf } from '../../shared/shapes.js';
import FIT from '../../shared/shapes/fit.js';
import { useLabelFonts, labelFontsReady } from '../../src/lib/labelArt.js';
import Room from '../../src/three/Room.jsx';
import Decor from '../../src/three/Decor.jsx';
import { __layout as layout, __useDecorPlan as useDecorPlan, __K as K } from '../../src/three/BackBar.jsx';

extend(THREE);

const post = (msg) => {
  try {
    window.webkit?.messageHandlers?.drunkinScene?.postMessage(msg);
  } catch {
    /* outside the app */
  }
};

// --- Serialising ------------------------------------------------------------------

const b64 = (typed) => {
  const bytes = new Uint8Array(typed.buffer, typed.byteOffset, typed.byteLength);
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(s);
};

function geometryOut(g) {
  if (!g.getAttribute('normal')) g.computeVertexNormals();
  const a = (name, size) => {
    const at = g.getAttribute(name);
    if (!at) return null;
    const out = new Float32Array(at.count * size);
    // Normalised attributes (vertex colours stored as bytes) come back as 0-255 from
    // getComponent; scale them to 0-1 as the GPU would.
    const max = !at.normalized ? 1 : at.array instanceof Uint8Array || at.array instanceof Uint8ClampedArray ? 255 : at.array instanceof Uint16Array ? 65535 : at.array instanceof Int8Array ? 127 : at.array instanceof Int16Array ? 32767 : 1;
    for (let i = 0; i < at.count; i++) for (let k = 0; k < size; k++) out[i * size + k] = at.getComponent(i, k) / max;
    return b64(out);
  };
  const idx = g.getIndex();
  return {
    count: g.getAttribute('position').count,
    position: a('position', 3),
    normal: a('normal', 3),
    uv: a('uv', 2),
    color: g.getAttribute('color') ? a('color', g.getAttribute('color').itemSize) : null,
    colorSize: g.getAttribute('color')?.itemSize || 0,
    index: idx ? b64(Uint32Array.from(idx.array)) : null,
  };
}

function textureOut(t) {
  if (!t) return null;
  const img = t.image || t.source?.data;
  let url = null;
  try {
    if (img instanceof HTMLCanvasElement) url = img.toDataURL('image/png');
    else if (img && img.width) {
      const c = document.createElement('canvas');
      c.width = img.width;
      c.height = img.height;
      c.getContext('2d').drawImage(img, 0, 0);
      url = c.toDataURL('image/png');
    }
  } catch {
    url = null;
  }
  return url && { url, repeat: [t.repeat.x, t.repeat.y], offset: [t.offset.x, t.offset.y], wrap: t.wrapS === THREE.RepeatWrapping };
}

const hex = (c) => (c ? `#${c.getHexString()}` : null);

function materialOut(m, textures) {
  const tex = (t) => {
    if (!t) return null;
    if (!textures.has(t.uuid)) textures.set(t.uuid, textureOut(t));
    return textures.get(t.uuid) ? t.uuid : null;
  };
  return {
    type: m.type,
    color: hex(m.color),
    emissive: hex(m.emissive),
    emissiveIntensity: m.emissiveIntensity ?? 0,
    roughness: m.roughness ?? 1,
    metalness: m.metalness ?? 0,
    clearcoat: m.clearcoat ?? 0,
    opacity: m.opacity ?? 1,
    transparent: !!m.transparent,
    additive: m.blending === THREE.AdditiveBlending,
    doubleSided: m.side === THREE.DoubleSide,
    backSide: m.side === THREE.BackSide,
    vertexColors: !!m.vertexColors,
    alphaTest: m.alphaTest ?? 0,
    map: tex(m.map),
    normalMap: tex(m.normalMap),
  };
}

function sceneOut(scene) {
  scene.updateMatrixWorld(true);
  const geos = new Map();
  const textures = new Map();
  const meshes = [];
  const lights = [];
  scene.traverse((o) => {
    if (o.isMesh && o.visible !== false && o.material && !Array.isArray(o.material)) {
      if (o.material.visible === false) return;
      if (!geos.has(o.geometry.uuid)) geos.set(o.geometry.uuid, geometryOut(o.geometry));
      meshes.push({ geometry: o.geometry.uuid, matrix: o.matrixWorld.toArray(), material: materialOut(o.material, textures), renderOrder: o.renderOrder || 0 });
    } else if (o.isPointLight) {
      const p = new THREE.Vector3().setFromMatrixPosition(o.matrixWorld);
      lights.push({ kind: 'point', position: [p.x, p.y, p.z], color: hex(o.color), intensity: o.intensity, distance: o.distance, decay: o.decay });
    }
  });
  return { geometries: Object.fromEntries(geos), textures: Object.fromEntries([...textures].filter(([, v]) => v)), meshes, lights };
}

// --- Building -------------------------------------------------------------------

const canvas = document.createElement('canvas');
canvas.width = canvas.height = 2;
const root = createRoot(canvas);
root.configure({ frameloop: 'never', gl: { antialias: false, powerPreference: 'low-power' }, size: { width: 2, height: 2, top: 0, left: 0 } });

function Room3({ secs, width, plan }) {
  // Nameplates and atlases paint with the label fonts.
  useLabelFonts();
  return (
    <>
      <Room width={width} secs={secs} tiers={K.TIERS} tierH={K.TIER_H} depth={K.DEPTH} gap={K.GAP} spacing={K.SPACING} />
      {plan.length > 0 && <Decor plan={plan} back={-K.DEPTH / 2 - 0.02} />}
    </>
  );
}

function PlanThen({ placed, secs, decor, company, stoppers, children }) {
  const plan = useDecorPlan(placed, secs, decor, company, stoppers);
  return children(plan);
}

// Mounts with everything beside it, so it says when nothing in the room is still loading.
function Settled({ done }) {
  useEffect(done, []);
  return null;
}

const pause = (ms) => new Promise((r) => setTimeout(r, ms));

function meshCount(scene) {
  let n = 0;
  scene.traverse((o) => { if (o.isMesh) n++; });
  return n;
}

let runs = 0;

// Bottles that reached the app after this page was built bring their own preset (export.js
// `layout`): stand it in for the one this build knows, or add it.
function learnShapes(shapes) {
  for (const [key, text] of Object.entries(shapes || {})) {
    const def = JSON.parse(text);
    if (!SHAPE_DEFS[key]) {
      SHAPE_DEFS[key] = def;
      // Already at its real size.
      FIT[key] = 1;
    }
    const known = shapeOf(key);
    for (const k of Object.keys(known)) delete known[k];
    Object.assign(known, def);
  }
}

async function compile({ data, arrange: by = 'company', decor = 'some', showcases: showcasesOn = true, shapes }) {
  learnShapes(shapes);
  for (let i = 0; i < 100 && !labelFontsReady(); i++) await new Promise((r) => setTimeout(r, 50));
  const d = splitPours(data);
  const derived = { ...shelf(d), ix: indexData(d) };
  const cases = showcasesOn ? showcases(data, derived.ix) : [];
  const sections = arrange(derived.entries, by, data.companies, cases);
  const bunker = derived.entries.filter((e) => e.backups.length);
  const company = by === 'company';
  // On the company shelves a held bottle can be moved among its company's bottles (web app: onReorder).
  const { placed, secs, width } = layout(stackShowcases(sections), bunker, derived.deadSoldiers, company);
  const letters = String(data.settings?.blantonsLetters || '');
  await new Promise((done, fail) => {
    const late = setTimeout(() => fail(new Error('the room never finished loading')), 15000);
    root.render(
      <Suspense key={++runs} fallback={null}>
        <PlanThen placed={placed} secs={secs} decor={decor} company={company} stoppers={letters}>
          {(plan) => <Room3 secs={secs} width={width} plan={plan} />}
        </PlanThen>
        <Settled done={() => { clearTimeout(late); done(); }} />
      </Suspense>
    );
  });
  const scene = _roots.get(canvas).store.getState().scene;
  // Pieces with loading of their own (nested Suspense, effects) land just after:
  // wait until the room stops growing.
  for (let i = 0, same = 0, n = -1; i < 60 && same < 3; i++) {
    await pause(40);
    const now = meshCount(scene);
    same = now === n ? same + 1 : 0;
    n = now;
  }
  const out = sceneOut(scene);
  return {
    ...out,
    width,
    consts: K,
    secs: secs.map((s) => ({ key: s.key, label: s.label, start: s.start, end: s.end })),
    placed: placed.map((p) => ({
      id: p.id,
      exprId: p.entry.expr.id,
      batch: p.entry.expr.batch || null,
      bottleId: p.bottle?.id ?? null,
      x: p.x,
      y: p.y,
      section: p.section,
      badge: p.badge ?? null,
      dead: !!p.dead,
      reorder: p.reorder ?? null,
    })),
  };
}

window.drunkinScene = {
  compile: async (args) => {
    try {
      const out = await compile(args);
      window.drunkinScene.last = out;
      post({ type: 'scene', json: JSON.stringify(out) });
      return 'ok';
    } catch (e) {
      post({ type: 'error', message: String((e && e.stack) || e) });
      return String(e);
    }
  },
};
post({ type: 'ready' });
