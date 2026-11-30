// node:path (posix) for the server code in the page.
const norm = (p) => {
  const abs = p.startsWith('/');
  const out = [];
  for (const s of p.split('/')) {
    if (!s || s === '.') continue;
    if (s === '..') out.pop();
    else out.push(s);
  }
  return (abs ? '/' : '') + out.join('/');
};
export const sep = '/';
export const join = (...a) => norm(a.filter(Boolean).join('/'));
export const resolve = (...a) => {
  let p = '';
  for (const x of a) p = x.startsWith('/') ? x : `${p}/${x}`;
  return norm(p.startsWith('/') ? p : `/${p}`);
};
export const dirname = (p) => norm(p).split('/').slice(0, -1).join('/') || '/';
export const basename = (p, ext) => {
  const b = norm(p).split('/').pop() || '';
  return ext && b.endsWith(ext) ? b.slice(0, -ext.length) : b;
};
export const extname = (p) => {
  const b = basename(p);
  const i = b.lastIndexOf('.');
  return i > 0 ? b.slice(i) : '';
};
export const relative = (from, to) => {
  const a = norm(from).split('/').filter(Boolean);
  const b = norm(to).split('/').filter(Boolean);
  let i = 0;
  while (i < a.length && a[i] === b[i]) i++;
  return [...a.slice(i).map(() => '..'), ...b.slice(i)].join('/');
};
export const isAbsolute = (p) => p.startsWith('/');
export default { sep, join, resolve, dirname, basename, extname, relative, isAbsolute };
