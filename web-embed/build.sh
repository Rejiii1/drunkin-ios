#!/usr/bin/env bash
# Builds the bottle assets for the iOS app from a checkout of the web app.
#   web-embed/build.sh <web-app-checkout> <bar-scene-out> <bottle-kit-out>
# <bottle-kit-out>: every bottle's meshes and label art, exported by running the
#                   web app's own bottle code in headless Chrome (export/), for
#                   the native renderer.
# <bar-scene-out>:  the web app's 3D back bar (main.jsx), used until the native
#                   back bar replaces it.
# The web app's node_modules must be installed (npm ci) first.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
web=$(cd "$1" && pwd)
mkdir -p "$2" "$3"
out=$(cd "$2" && pwd)
kit=$(cd "$3" && pwd)
rm -rf "$web/ios-embed"
mkdir -p "$web/ios-embed"
cp "$here/index.html" "$here/main.jsx" "$here/vite.config.mjs" "$web/ios-embed/"
cp -r "$here/export" "$web/ios-embed/export"
cp -r "$here/scene" "$web/ios-embed/scene"
(cd "$web" && EMBED_OUT="$out" npx vite build --config ios-embed/vite.config.mjs)
cp "$web/public/logo.webp" "$out/" 2>/dev/null || true
(cd "$web" && SCENE_OUT="$out/scene" npx vite build --config ios-embed/scene/vite.config.mjs)
page=$(mktemp -d)
(cd "$web" && EXPORT_PAGE_OUT="$page" npx vite build --config ios-embed/export/vite.config.mjs)
node "$here/export/run.mjs" "$page" "$kit"
rm -rf "$page" "$web/ios-embed"
echo "3D bar: $(du -sh "$out" | cut -f1) · bottle kit: $(du -sh "$kit" | cut -f1)"
