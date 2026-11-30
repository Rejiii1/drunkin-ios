#!/usr/bin/env bash
# Builds the web app bundles for the iOS app from a checkout of the web app.
#   web-embed/build.sh <web-app-checkout> <out-dir>
# <out-dir>/      the 3D bar and spinning bottle (main.jsx)
# <out-dir>/app/  the whole web app, its server running in the page (app/boot.js)
# The web app's node_modules must be installed (npm ci) first.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
web=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
(cd "$here" && npm ci --no-audit --no-fund --ignore-scripts)
rm -rf "$web/ios-embed"
cp -r "$here" "$web/ios-embed"
(cd "$web" && EMBED_OUT="$out" npx vite build --config ios-embed/vite.config.mjs)
cp "$web/public/logo.webp" "$out/" 2>/dev/null || true
(cd "$web" && EMBED_OUT="$out/app" npx vite build --config ios-embed/app/vite.config.mjs)
rm -rf "$web/ios-embed"
echo "Web bundles: $(du -sh "$out" | cut -f1) in $out"
