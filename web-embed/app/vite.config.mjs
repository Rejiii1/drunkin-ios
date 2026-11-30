// Builds the whole web app for the iOS app, with its server code running in
// the page. Run from the web app checkout root with web-embed copied in as
// ios-embed/ (see ../build.sh):
//   npx vite build --config ios-embed/app/vite.config.mjs
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import path from 'node:path';
import tailwind from 'tailwindcss';
import autoprefixer from 'autoprefixer';

const webRoot = process.cwd();
const here = path.join(webRoot, 'ios-embed', 'app');
const shim = (f) => path.join(here, 'shims', f);

function artFiles() {
  return {
    name: 'drunkin-art-files',
    apply: 'build',
    enforce: 'pre',
    transform(code, id) {
      const m = id.split(path.sep).join('/').match(/src\/lib\/labels\/([a-z0-9-]+)-art\.js$/);
      if (!m) return null;
      let n = 0;
      const out = code.replace(/(['"`])data:image\/(webp|png|jpeg);base64,([A-Za-z0-9+/=]+)\1/g, (_, _q, type, b64) => {
        n++;
        return `import.meta.ROLLUP_FILE_URL_${this.emitFile({ type: 'asset', name: `art-${m[1]}.${type === 'jpeg' ? 'jpg' : type}`, source: Buffer.from(b64, 'base64') })}`;
      });
      return n ? { code: out, map: null } : null;
    },
  };
}

// server/auth.js and server/backup.js are replaced whole: no PINs on the
// phone, no NAS.
function serverShims() {
  return {
    name: 'drunkin-server-shims',
    enforce: 'pre',
    resolveId(source, importer) {
      if (!importer || !importer.split(path.sep).join('/').includes('/server/')) return null;
      if (source === './auth.js') return shim('auth.js');
      if (source === './backup.js') return shim('backup.js');
      return null;
    },
  };
}

export default defineConfig({
  root: here,
  base: './',
  publicDir: path.join(webRoot, 'public'),
  plugins: [serverShims(), artFiles(), react()],
  define: { __APP_VERSION__: JSON.stringify('ios') },
  resolve: {
    alias: [
      { find: /^express$/, replacement: shim('express.js') },
      { find: /^better-sqlite3$/, replacement: shim('better-sqlite3.js') },
      { find: /^node:fs$/, replacement: shim('fs.js') },
      { find: /^node:path$/, replacement: shim('path.js') },
      { find: /^node:url$/, replacement: shim('url.js') },
      { find: /^node:zlib$/, replacement: shim('zlib.js') },
      { find: /^node:crypto$/, replacement: shim('crypto.js') },
      { find: /^sql\.js\//, replacement: path.join(here, '..', 'node_modules', 'sql.js') + '/' },
    ],
  },
  css: {
    postcss: { plugins: [tailwind({ config: path.join(webRoot, 'tailwind.config.js') }), autoprefixer()] },
  },
  build: {
    outDir: process.env.EMBED_OUT || path.join(webRoot, 'dist-ios-app'),
    emptyOutDir: true,
    assetsInlineLimit: 0,
    chunkSizeWarningLimit: 6000,
    target: 'safari16',
    modulePreload: { polyfill: false },
  },
});
