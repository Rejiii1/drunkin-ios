// Builds the back bar's room compiler page against a checkout of the web app
// (run from its root with web-embed copied in as ios-embed/; see ../build.sh).
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import path from 'node:path';
import tailwind from 'tailwindcss';
import autoprefixer from 'autoprefixer';

const webRoot = process.cwd();

// BackBar.jsx keeps its layout and decor planning to itself; the native back
// bar needs exactly those, so the build exports them (the web app is unchanged).
function exposeBackBar() {
  return {
    name: 'drunkin-expose-backbar',
    enforce: 'pre',
    transform(code, id) {
      if (!id.split(path.sep).join('/').endsWith('src/three/BackBar.jsx')) return null;
      return {
        code: `${code}
export const __layout = layout;
export const __useDecorPlan = useDecorPlan;
export const __K = { TIERS, TIER_H, SPACING, GAP, DEPTH, BOTTLE_SCALE, FLOOR, CEIL };
`,
        map: null,
      };
    },
  };
}

// Brand art as files, like the web app's own build.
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

export default defineConfig({
  root: path.join(webRoot, 'ios-embed', 'scene'),
  base: './',
  publicDir: false,
  plugins: [exposeBackBar(), artFiles(), react()],
  define: { __APP_VERSION__: JSON.stringify('ios-scene') },
  css: {
    postcss: { plugins: [tailwind({ config: path.join(webRoot, 'tailwind.config.js') }), autoprefixer()] },
  },
  build: {
    outDir: process.env.SCENE_OUT || path.join(webRoot, 'dist-scene'),
    emptyOutDir: true,
    assetsInlineLimit: 0,
    chunkSizeWarningLimit: 6000,
    target: 'safari16',
    modulePreload: { polyfill: false },
  },
});
