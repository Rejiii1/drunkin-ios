#!/usr/bin/env bash
# Builds the 3D bar bundle for the iOS app from a checkout of the web app.
#   web-embed/build.sh <web-app-checkout> <out-dir>
# The web app's node_modules must be installed (npm ci) first.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
web=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
rm -rf "$web/ios-embed"
mkdir -p "$web/ios-embed"
cp "$here/index.html" "$here/main.jsx" "$here/vite.config.mjs" "$web/ios-embed/"
(cd "$web" && EMBED_OUT="$out" npx vite build --config ios-embed/vite.config.mjs)
cp "$web/public/logo.webp" "$out/" 2>/dev/null || true
echo "3D bar bundle: $(du -sh "$out" | cut -f1) in $out"
