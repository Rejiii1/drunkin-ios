// Builds the bottle exporter page against a checkout of the web app (run from
// its root with web-embed copied in as ios-embed/; see ../build.sh).
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import path from 'node:path';

const webRoot = process.cwd();

// Brand art stays inline here (the page only runs once, in headless Chrome).
export default defineConfig({
  root: path.join(webRoot, 'ios-embed', 'export'),
  base: './',
  publicDir: false,
  plugins: [react()],
  define: { __APP_VERSION__: JSON.stringify('export') },
  build: {
    outDir: process.env.EXPORT_PAGE_OUT || path.join(webRoot, 'dist-export'),
    emptyOutDir: true,
    target: 'chrome120',
    chunkSizeWarningLimit: 50000,
  },
});
