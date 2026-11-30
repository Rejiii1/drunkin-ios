// The web app's 3D back bar and spinning bottle, run inside the iOS app.
// This file is copied into a checkout of the (private) web app as ios-embed/
// at build time, so its imports point at that repo's sources. The iOS app
// hands over its data with window.drunkin.set({ data }) and hears back through
// webkit.messageHandlers.drunkin.
import { Component, Suspense, lazy, useEffect, useMemo, useSyncExternalStore } from 'react';
import { createRoot } from 'react-dom/client';
import '../src/index.css';
import { shelf, indexData, splitPours, arrange, showcases, stackShowcases, matches, blantonsMask } from '../shared/derive.js';
import { primeLabels, labelSpecOf } from '../src/lib/labelArt.js';
import { detectQuality } from '../src/lib/util.js';

const BackBar = lazy(() => import('../src/three/BackBar.jsx'));
const DetailBottle = lazy(() => import('../src/three/DetailBottle.jsx'));

const post = (msg) => {
  try {
    window.webkit?.messageHandlers?.drunkin?.postMessage(msg);
  } catch {
    /* not inside the app */
  }
};

// Rows that didn't change keep their object, so 3D bottles keep their
// materials instead of rebuilding them on every update (same as the web app).
function keepUnchanged(prev, next) {
  if (!prev) return next;
  const out = { ...next };
  for (const [k, list] of Object.entries(next)) {
    const old = prev[k];
    if (!Array.isArray(list) || !Array.isArray(old)) continue;
    const byId = new Map(old.map((x) => [x?.id, x]));
    let same = list.length === old.length;
    out[k] = list.map((x, i) => {
      const o = x?.id != null ? byId.get(x.id) : undefined;
      const kept = o && JSON.stringify(o) === JSON.stringify(x) ? o : x;
      if (kept !== old[i]) same = false;
      return kept;
    });
    if (same) out[k] = old;
  }
  return out;
}

let state = { data: null, view: 'bar', arrange: 'company', query: '', detail: null, insetTop: 0, insetBottom: 0, focus: null, active: true };
const subs = new Set();
function set(patch) {
  const next = { ...state, ...patch };
  // The same jump sent again (with other changes) must not jump again.
  if (patch.focus && state.focus && patch.focus.t === state.focus.t) next.focus = state.focus;
  if (patch.data) {
    next.data = keepUnchanged(state.data, patch.data);
    const brands = new Map(next.data.brands.map((b) => [b.id, b]));
    const owned = new Set(next.data.bottles.map((b) => b.expressionId));
    primeLabels(next.data.expressions.filter((e) => owned.has(e.id)).map((e) => labelSpecOf(e, brands.get(e.brandId))));
  }
  state = next;
  subs.forEach((f) => f());
}
window.drunkin = {
  set,
  jump: (key) => set({ focus: { key, t: Date.now() } }),
};

const useState$ = () =>
  useSyncExternalStore(
    (f) => {
      subs.add(f);
      return () => subs.delete(f);
    },
    () => state
  );

class Crash extends Component {
  state = { error: null };
  static getDerivedStateFromError(error) {
    return { error };
  }
  componentDidCatch(error) {
    post({ type: 'error', message: String(error?.message || error) });
  }
  render() {
    return this.state.error ? null : this.props.children;
  }
}

const autoQuality = detectQuality();
// The app can pin a quality (Settings); 'auto' keeps the web app's own guess, but never
// below medium: an iPhone that reads as 'low' here still runs the 3D bar.
const qualityOf = (s) => (s.quality && s.quality !== 'auto' ? s.quality : autoQuality === 'low' ? 'medium' : autoQuality);

function Bar({ s }) {
  const { data } = s;
  const derived = useMemo(() => {
    const d = splitPours(data);
    return { ...shelf(d), ix: indexData(d) };
  }, [data]);
  const showcasesOn = s.showcases !== false;
  const cases = useMemo(() => (showcasesOn ? showcases(data, derived.ix) : []), [showcasesOn, data, derived.ix]);
  const sections = useMemo(() => arrange(derived.entries, s.arrange, data.companies, cases), [derived.entries, s.arrange, data.companies, cases]);
  const bunker = useMemo(() => derived.entries.filter((e) => e.backups.length), [derived.entries]);
  const q = s.query;
  const isMatch = useMemo(() => (e) => matches(e, q), [q]);
  // The app draws the bay chips (like the web app's chip row); the 3D bar
  // stacks a company's showcases into one bay, so one chip for it.
  useEffect(() => {
    const chips = stackShowcases(sections).map((x) => ({ key: x.key, label: x.label }));
    if (bunker.length) chips.push({ key: 'bunker', label: 'Bunker' });
    if (derived.deadSoldiers.length) chips.push({ key: 'dead', label: 'Dead' });
    post({ type: 'chips', chips });
  }, [sections, bunker.length, derived.deadSoldiers.length]);
  return (
    <BackBar
      sections={sections}
      bunker={bunker}
      dead={derived.deadSoldiers}
      isMatch={isMatch}
      query={q}
      quality={qualityOf(s)}
      decor={s.decor && s.decor !== 'auto' ? s.decor : qualityOf(s) === 'high' ? 'full' : 'some'}
      stoppers={blantonsMask(data.settings?.blantonsLetters)}
      arrange={s.arrange}
      focus={s.focus}
      seek={null}
      insetTop={s.insetTop}
      insetBottom={s.insetBottom}
      active={s.active}
      onSelect={(e) => post({ type: 'select', id: e.id })}
      onBay={(key) => post({ type: 'bay', key })}
      onLong={(e) => post({ type: 'pour', id: e.id })}
    />
  );
}

function Detail({ s }) {
  const { data, detail } = s;
  const entry = useMemo(() => {
    const d = splitPours(data);
    const found = shelf(d).entries.find((e) => e.id === detail.exprId);
    if (found) return found;
    const ix = indexData(d);
    const expr = ix.expressions.get(detail.exprId);
    if (!expr) return null;
    const brand = ix.brands.get(expr.brandId);
    return { id: expr.id, expr, brand, company: brand && ix.companies.get(brand.companyId), front: null, open: [], backups: [], bottles: [], stats: null };
  }, [data, detail.exprId]);
  if (!entry) return null;
  const bottle = data.bottles.find((b) => b.id === detail.bottleId) || entry.front || { status: 'sealed', fill: 1 };
  return <DetailBottle entry={entry} bottle={bottle} quality={qualityOf(s)} />;
}

function App() {
  const s = useState$();
  if (!s.data) return null;
  return (
    <Crash>
      <Suspense fallback={null}>{s.view === 'detail' && s.detail ? <Detail s={s} /> : <Bar s={s} />}</Suspense>
    </Crash>
  );
}

window.addEventListener('error', (e) => post({ type: 'error', message: String(e.message) }));
createRoot(document.getElementById('root')).render(<App />);
// Local previews (web-embed/preview) hand data over before the app does.
if (window.__DRUNKIN_PREVIEW__) set(window.__DRUNKIN_PREVIEW__);
post({ type: 'ready', quality: autoQuality });
