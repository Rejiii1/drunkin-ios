// Builds main.jsx against a checkout of the web app. Run from that checkout's
// root with this folder copied in as ios-embed/ (see build.sh):
//   npx vite build --config ios-embed/vite.config.mjs
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import path from 'node:path';
import tailwind from 'tailwindcss';
import autoprefixer from 'autoprefixer';

// Same as the web app's build: brand art kept as base64 in
// src/lib/labels/*-art.js becomes its own image file.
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

const webRoot = process.cwd();

export default defineConfig({
  root: path.join(webRoot, 'ios-embed'),
  base: './',
  publicDir: false,
  plugins: [artFiles(), react()],
  define: { __APP_VERSION__: JSON.stringify('ios') },
  css: {
    postcss: { plugins: [tailwind({ config: path.join(webRoot, 'tailwind.config.js') }), autoprefixer()] },
  },
  build: {
    outDir: process.env.EMBED_OUT || path.join(webRoot, 'dist-ios'),
    emptyOutDir: true,
    assetsInlineLimit: 0,
    chunkSizeWarningLimit: 4000,
    target: 'safari16',
    modulePreload: { polyfill: false },
  },
});
